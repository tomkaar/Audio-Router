#!/bin/zsh
# Builds Arlo Audio Router (Release) and installs it as /Applications/ArloAudioRouter.app, then starts it.
#
# Why one installed copy: Xcode and xcodebuild leave several ArloAudioRouter.app builds around (DerivedData, build/),
# all with the same bundle ID. The login item (SMAppService) points at whichever copy registered it, and
# `open -b com.tommyk.ArloAudioRouter` picks any of them. Installing to /Applications gives both one fixed place.
#
# Permission (System Audio Recording) carries over: every build is signed with the same Apple Development identity,
# and macOS ties the grant to the bundle ID + signing team, not the file path.
#
# Usage: scripts/install.sh

set -euo pipefail

REPO="${0:A:h:h}"
PROJECT="$REPO/ArloAudioRouter/ArloAudioRouter.xcodeproj"
BUILD_DIR="$REPO/ArloAudioRouter/build"
BUILT_APP="$BUILD_DIR/Build/Products/Release/ArloAudioRouter.app"
INSTALLED_APP="/Applications/ArloAudioRouter.app"

step() { print -P "%F{cyan}==>%f $1"; }

step "Building Release"
xcodebuild -project "$PROJECT" -scheme ArloAudioRouter -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$BUILD_DIR" -quiet build
codesign --verify --strict "$BUILT_APP"

# The running app's process IDs. Not the browser extension's host processes: Chrome starts this same binary for
# them (see Main.swift), so they're named ArloAudioRouter too, but always with a chrome-extension:// argument.
app_pids() {
  local pid
  for pid in $(pgrep -x ArloAudioRouter); do
    ps -o args= -p "$pid" | grep -q 'chrome-extension://' || print "$pid"
  done
}
host_pids() {
  local pid
  for pid in $(pgrep -x ArloAudioRouter); do
    ps -o args= -p "$pid" | grep -q 'chrome-extension://' && print "$pid"
  done
}

# SIGTERM, not SIGKILL: Arlo Audio Router turns it into a normal quit (Shutdown.swift), which stops every route and
# removes the socket. Routed apps fall back to the default output until the new copy starts.
if [[ -n "$(app_pids)" ]]; then
  step "Quitting the running Arlo Audio Router"
  kill -TERM $(app_pids)
  for _ in {1..50}; do
    [[ -z "$(app_pids)" ]] && break
    sleep 0.1
  done
  if [[ -n "$(app_pids)" ]]; then
    print -u2 "Arlo Audio Router didn't quit within 5 s (paused in the Xcode debugger?). Quit it and run this again."
    exit 1
  fi
fi

# Browser hosts still run the old binary: stop them, so the extension's next connection starts the new one.
if [[ -n "$(host_pids)" ]]; then
  step "Stopping the browser extension's hosts (the extension reconnects to the new copy)"
  kill -TERM $(host_pids) 2>/dev/null || true
fi

step "Installing to $INSTALLED_APP"
rm -rf "$INSTALLED_APP"
ditto "$BUILT_APP" "$INSTALLED_APP"   # ditto keeps the code signature, extended attributes and symlinks intact

step "Starting Arlo Audio Router"
open "$INSTALLED_APP"

# The socket opens last in the startup sequence: once it answers, rules are applied.
SOCKET="$HOME/Library/Application Support/ArloAudioRouter/ctl.sock"
for _ in {1..50}; do
  if curl -s --max-time 1 --unix-socket "$SOCKET" http://localhost/v1/state >/dev/null 2>&1; then
    step "Done: Arlo Audio Router $(defaults read "$INSTALLED_APP/Contents/Info" CFBundleShortVersionString) is running from /Applications"
    print "    Turn on \"Launch at Login\" in its menu to start it automatically."
    exit 0
  fi
  sleep 0.1
done
print -u2 "Arlo Audio Router started but its API socket didn't answer within 5 s. Check the menu (permission?) and the log:"
print -u2 "    log stream --level info --predicate 'subsystem == \"com.tommyk.ArloAudioRouter\"'"
exit 1
