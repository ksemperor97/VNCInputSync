// inputsource: read or set the 한/영 state of this Mac.
//   inputsource get           -> "ko" or "en" (and the source ID on stderr)
//   inputsource set ko|en     -> switch to the first enabled Korean input mode / ASCII keyboard layout
//   inputsource list          -> enabled, selectable keyboard sources
//   inputsource watch [ms]    -> "<state> <epoch ms>" now and on every change (default check every 30 ms)
import Carbon
import Foundation

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "get":
    let c = currentSource()
    print(state(c))
    FileHandle.standardError.write((sourceID(c) + "\n").data(using: .utf8)!)
case "list":
    for s in selectableSources() { print(state(s), sourceID(s)) }
case "set":
    guard args.count > 1, args[1] == "ko" || args[1] == "en" else { fail("usage: inputsource set ko|en", 2) }
    let want = args[1]
    guard selectState(want) else { fail("no enabled \(want) input source", 1) }
    // TIS applies asynchronously; wait briefly so the printed value is the real one.
    for _ in 0..<40 where currentState() != want { usleep(10_000) }
    print(currentState())
    exit(currentState() == want ? 0 : 1)
case "watch":
    // Used by vnc-inputsync: the 한/영 key typed in a Screen Sharing window reaches only the remote Mac, so the
    // watching Mac learns the new state from here. A short timer as well as the notification, because a process
    // started from ssh may not get the GUI session's notification; one TIS read every 30 ms is negligible.
    setvbuf(stdout, nil, _IOLBF, 0)
    signal(SIGPIPE, SIG_DFL) // ssh gone -> print fails -> exit
    let interval = max(Double(args.count > 1 ? Int(args[1]) ?? 30 : 30), 10) / 1000
    var last = currentState()
    print(last, epochMillis())
    let check = {
        let now = currentState()
        if now != last { last = now; print(now, epochMillis()) }
    }
    DistributedNotificationCenter.default().addObserver(
        forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { _ in check() }
    Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in check() }
    // The watching Mac keeps our stdin open; EOF means its ssh is gone, so do not linger on the remote.
    DispatchQueue.global().async {
        while !FileHandle.standardInput.availableData.isEmpty {}
        exit(0)
    }
    RunLoop.main.run()
default:
    fail("usage: inputsource get | set ko|en | list | watch [ms]", 2)
}
