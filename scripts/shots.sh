#!/bin/sh
# Screenshots of the mock app in fixed states, for before/after design comparisons.
# Usage: scripts/shots.sh OUT_DIR   (build the Debug app first)
set -e
OUT=${1:?usage: scripts/shots.sh OUT_DIR}
APP="$(dirname "$0")/../build/Build/Products/Debug/Thinktank.app/Contents/MacOS/Thinktank"
mkdir -p "$OUT"
# Mock runs keep their own preferences, so your real settings are never touched.
defaults write thinktank-mock introSeen -bool true
defaults write thinktank-mock setupSeen -bool true

shot() {   # name, extra env
  home=$(mktemp -d)
  env THINKTANK_MOCK=1 THINKTANK_HOME="$home" THINKTANK_SEED="a chat composer for a team messaging app" $2 "$APP" -ApplePersistenceIgnoreState YES >/dev/null 2>&1 &
  pid=$!
  sleep 12
  wid=$(swift -e 'import CoreGraphics; let l = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String:Any]]; let mine = l.filter { ($0["kCGWindowOwnerPID"] as? Int) == Int(CommandLine.arguments[1])! && ($0["kCGWindowLayer"] as? Int) == 0 }; let area = { (w: [String:Any]) -> Double in let b = w["kCGWindowBounds"] as! [String: Double]; return b["Width"]! * b["Height"]! }; if let w = mine.max(by: { area($0) < area($1) }) { print(w["kCGWindowNumber"]!) }' "$pid" 2>/dev/null)
  screencapture -l"$wid" -o "$OUT/$1.png"
  kill "$pid"; wait "$pid" 2>/dev/null || true; rm -rf "$home"
}

shot overview ""
shot question "THINKTANK_DEMO_NEXT=1"
shot dependency "THINKTANK_DEMO_EXPAND=1"
shot review "THINKTANK_DEMO_FINISH=1"
shot complete "THINKTANK_DEMO_FINISH=1 THINKTANK_DEMO_ACCEPT=1"
shot version "THINKTANK_DEMO_FINISH=1 THINKTANK_DEMO_VERSION=1"
# Onboarding and thank-you screens.
defaults write thinktank-mock setupSeen -bool false
shot welcome "THINKTANK_DEMO_ONBOARD=welcome"
shot mind "THINKTANK_DEMO_ONBOARD=mind"
shot ready "THINKTANK_DEMO_ONBOARD=ready"
defaults write thinktank-mock setupSeen -bool true
shot support "THINKTANK_DEMO_SUPPORT=1"
echo "$OUT"
