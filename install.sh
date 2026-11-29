#!/bin/zsh
# Build and install VNC 한/영 sync.
#   ./install.sh local            this Mac: build both tools, run vnc-inputsync as a LaunchAgent
#   ./install.sh remote <alias>…  remote Macs: copy inputsource to ~/.local/bin over ssh
# Binaries go to ~/.local/bin, outside this folder, which a sync service (Dropbox, iCloud) may keep online-only.
set -euo pipefail

ROOT="${0:A:h}"
BUILD="$ROOT/build"
BIN="$HOME/.local/bin"
LABEL="com.sjk.vnc-inputsync"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$BUILD"

build() {
    # Universal + macOS 13 so the same file runs on Intel Macs and on older macOS.
    for arch in arm64 x86_64; do
        swiftc -O -target "$arch-apple-macos13.0" "$ROOT"/Sources/Shared/*.swift "$ROOT/Sources/$1/main.swift" -o "$BUILD/$1-$arch" 2>&1 \
            | grep -v "libswiftCompatibilityPacks.a" || true   # harmless x86_64 linker note from the Command Line Tools
    done
    lipo -create "$BUILD/$1-arm64" "$BUILD/$1-x86_64" -output "$BUILD/$1"
    rm "$BUILD/$1-arm64" "$BUILD/$1-x86_64"
}

case "${1:-}" in
local)
    build inputsource
    build vnc-inputsync
    mkdir -p "$BIN"
    # Copy then rename: overwriting a binary in place makes macOS kill later launches (stale code-signature cache).
    for tool in inputsource vnc-inputsync; do
        cp "$BUILD/$tool" "$BIN/.$tool.new" && mv -f "$BIN/.$tool.new" "$BIN/$tool"
    done
    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key><array><string>$BIN/vnc-inputsync</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/vnc-inputsync.log</string>
    <key>StandardOutPath</key><string>$HOME/Library/Logs/vnc-inputsync.log</string>
</dict>
</plist>
EOF
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$PLIST"
    echo "installed $BIN/vnc-inputsync, log ~/Library/Logs/vnc-inputsync.log"
    ;;
remote)
    shift
    [[ $# -gt 0 ]] || { echo "usage: $0 remote <ssh alias>…" >&2; exit 2; }
    [[ -x "$BUILD/inputsource" ]] || build inputsource
    for host in "$@"; do
        ssh -o BatchMode=yes "$host" 'mkdir -p ~/.local/bin'
        scp -q "$BUILD/inputsource" "$host:.local/bin/.inputsource.new"
        ssh -o BatchMode=yes "$host" 'mv -f ~/.local/bin/.inputsource.new ~/.local/bin/inputsource'
        echo "$host: $(ssh -o BatchMode=yes "$host" '~/.local/bin/inputsource get 2>&1 | tr "\n" " "')"
    done
    ;;
*)
    echo "usage: $0 local | remote <ssh alias>…" >&2; exit 2
    ;;
esac
