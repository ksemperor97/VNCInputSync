// vnc-inputsync: keep the 한/영 state of Macs I am watching through Screen Sharing (VNC) equal to this Mac's.
//
// Why: in a Screen Sharing window the 한/영 key goes to the remote Mac only (checked 2026-11-29 on the
// lab Mac Studio), so the remote switches and this Mac's menu bar keeps showing the other language.
//
// What it does (runs as a LaunchAgent in the GUI session):
//   - keeps `ssh <remote> inputsource watch` open to every Mac Screen Sharing is connected to, and while
//     Screen Sharing is frontmost, a 한/영 change on the remote is copied to this Mac (in this process, no spawn);
//   - while Screen Sharing is frontmost, a 한/영 change made on this Mac is pushed to the remotes;
//   - when Screen Sharing becomes frontmost or a window connects, the remotes are set to this Mac's state once.
// Remotes = the hosts Screen Sharing is connected to on port 5900 (read with lsof, no extra permission),
// mapped to ssh aliases through ~/.ssh/config (HostName = that IP). Remotes run ~/.local/bin/inputsource.
// States travel as absolute values ("ko"/"en"), never as toggles, so a missed or doubled key cannot
// leave the two Macs out of step.
import AppKit
import Carbon

let screenSharingID = "com.apple.ScreenSharing"
let remoteTool = "~/.local/bin/inputsource"

let stampFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    return f
}()

func log(_ message: String) {
    FileHandle.standardError.write("\(stampFormat.string(from: Date())) \(message)\n".data(using: .utf8)!)
}

func screenSharingFront() -> Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == screenSharingID }

func run(_ path: String, _ args: [String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

func sshArgs(_ alias: String, _ command: String) -> [String] {
    ["-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2",
     "-o", "ControlMaster=auto", "-o", "ControlPath=\(NSHomeDirectory())/.ssh/cm-inputsync-%C", "-o", "ControlPersist=30m",
     alias, command]
}

/// IP -> first ssh alias whose HostName is that IP. Re-read when an IP is missing so new hosts work without a restart.
var aliases: [String: String] = [:]
func loadAliases() {
    guard let text = try? String(contentsOfFile: NSHomeDirectory() + "/.ssh/config", encoding: .utf8) else { return }
    var map: [String: String] = [:]
    var current: [String] = []
    for raw in text.split(separator: "\n") {
        let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let key = parts.first?.lowercased(), parts.count > 1 else { continue }
        if key == "host" { current = Array(parts.dropFirst()).filter { !$0.contains("*") } }
        if key == "hostname", let alias = current.first, map[parts[1]] == nil { map[parts[1]] = alias }
    }
    aliases = map
}

/// ssh aliases of the hosts Screen Sharing is connected to right now (remote side of TCP connections to :5900).
var unknownHostsLogged: Set<String> = []
func connectedAliases() -> [String] {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: screenSharingID).first else { return [] }
    let out = run("/usr/sbin/lsof", ["-nP", "-a", "-p", "\(app.processIdentifier)", "-iTCP", "-sTCP:ESTABLISHED", "-Fn"])
    var result: [String] = []
    for line in out.split(separator: "\n") where line.hasPrefix("n") && line.hasSuffix(":5900") {
        guard let arrow = line.range(of: "->") else { continue }
        let host = String(line[arrow.upperBound...].dropLast(":5900".count)).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if aliases[host] == nil { loadAliases() }
        guard let alias = aliases[host] else {
            if unknownHostsLogged.insert(host).inserted { log("no ssh alias for \(host) in ~/.ssh/config") }
            continue
        }
        if !result.contains(alias) { result.append(alias) }
    }
    return result
}

final class Remote {
    let alias: String
    /// Last state this remote reported or accepted (main queue). A local change equal to it is our own follow.
    var lastState: String?
    private var wanted: String?
    private var busy = false
    private let queue: DispatchQueue
    private var watcher: Process?
    private var watcherInput: Pipe?
    private var buffer = ""
    private var sawFirstLine = false

    init(alias: String) { self.alias = alias; queue = DispatchQueue(label: "remote.\(alias)") }

    /// Only the newest wanted state is sent, one ssh at a time.
    func push(_ state: String) {
        lastState = state
        queue.async {
            self.wanted = state
            guard !self.busy else { return }
            self.busy = true
            self.drain()
        }
    }

    private func drain() {
        guard let state = wanted else { busy = false; return }
        wanted = nil
        let started = Date()
        let result = run("/usr/bin/ssh", sshArgs(alias, "\(remoteTool) set \(state)")).trimmingCharacters(in: .whitespacesAndNewlines)
        log("this Mac \(state) -> \(alias) \(result.isEmpty ? "failed" : result) (\(Int(Date().timeIntervalSince(started) * 1000)) ms)")
        drain()
    }

    var watching: Bool { watcher?.isRunning == true }

    func startWatching() {
        guard !watching else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = sshArgs(alias, "\(remoteTool) watch 30")
        let input = Pipe(), output = Pipe()
        process.standardInput = input // kept open: the remote watch exits when this closes
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        buffer = ""
        sawFirstLine = false
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { handle.readabilityHandler = nil; return }
            let arrived = epochMillis()
            DispatchQueue.main.async { self.received(String(decoding: data, as: UTF8.self), arrived: arrived) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { if let self { log("\(self.alias): watch ended") } }
        }
        do { try process.run() } catch { log("\(alias): watch failed to start"); return }
        watcher = process
        watcherInput = input
        log("\(alias): watching")
    }

    func stopWatching() {
        watcher?.terminate()
        watcher = nil
        watcherInput = nil
    }

    private func received(_ text: String, arrived: Int64) {
        buffer += text
        while let newline = buffer.firstIndex(of: "\n") {
            let parts = buffer[..<newline].split(separator: " ").map(String.init)
            buffer.removeSubrange(...newline)
            guard let line = parts.first, line == "ko" || line == "en" else { continue }
            lastState = line
            // The first line is the state at connect time, not a key press; on focus this Mac's state wins.
            guard sawFirstLine else { sawFirstLine = true; continue }
            guard screenSharingFront(), currentState() != line else { continue }
            let ok = selectState(line)
            // Remote clock may be off by a second or more (seen on the lab Mac Studio), so "remote→here" is a rough figure.
            let remoteStamp = parts.count > 1 ? Int64(parts[1]) : nil
            let transit = remoteStamp.map { " remote→here ~\(arrived - $0) ms," } ?? ""
            log("\(alias) switched to \(line) -> this Mac \(ok ? line : "failed") (\(transit) here \(epochMillis() - arrived) ms)")
        }
    }
}

var remotes: [String: Remote] = [:]

func remote(_ alias: String) -> Remote {
    if let r = remotes[alias] { return r }
    let r = Remote(alias: alias)
    remotes[alias] = r
    return r
}

/// Watch exactly the Macs Screen Sharing is connected to.
func refreshWatchers() {
    let connected = Set(connectedAliases())
    for alias in connected where !remote(alias).watching {
        remote(alias).startWatching()
        // A window that just connected may have missed the focus-time sync (lsof sees the connection late).
        if screenSharingFront() { remote(alias).push(currentState()) }
    }
    for (alias, r) in remotes where !connected.contains(alias) && r.watching { r.stopWatching(); log("\(alias): disconnected") }
}

/// Push this Mac's state to remotes that differ. Skipping remotes already in that state also drops the
/// notification of a switch we made ourselves to follow a remote, so nothing echoes back.
func pushLocal() {
    guard screenSharingFront() else { return }
    let state = currentState()
    for alias in connectedAliases() where remote(alias).lastState != state { remote(alias).push(state) }
}

loadAliases()
log("started; this Mac \(currentState()); ssh aliases \(aliases.values.sorted().joined(separator: ", "))")
refreshWatchers()
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in refreshWatchers() }

DistributedNotificationCenter.default().addObserver(
    forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
) { _ in pushLocal() }

NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { note in
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    guard app?.bundleIdentifier == screenSharingID else { return }
    refreshWatchers()
    // On focus, force the sync even if lastState looks equal: the remote may have been changed by hand meanwhile.
    let state = currentState()
    for alias in connectedAliases() { remote(alias).push(state) }
}

RunLoop.main.run()
