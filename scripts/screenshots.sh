#!/usr/bin/env bash
# Runs a Debug build of Phainein on the iPhone Duo simulator and screenshots the main
# states on both displays, driven by the launch arguments in App/Debug/ScreenshotScript.swift.
# Unfolding uses foldctl (set FOLDCTL to its path); without it only the outer display is shot.
# Usage: scripts/screenshots.sh path/to/Phainein.app [out-dir]
set -euo pipefail

app="$1"
out="${2:-shots}"
mkdir -p "$out"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
outer=1 # simctl's screen IDs on the iPhone Duo: 1 is the outer display, 3 the inner one
inner=3

udid=$(xcrun simctl list devices available -j \
  | jq -r '[.devices | to_entries[] | .value[] | select(.name | test("Duo"))] | first | .udid // empty')
if [ -z "$udid" ]; then
  echo "No iPhone Duo simulator. Available:"; xcrun simctl list devices available; exit 1
fi

# The software keyboard only shows when no hardware keyboard is "connected".
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularMode active --cellularBars 4
xcrun simctl install "$udid" "$app"

# shot <display> <name> <seconds to settle> [launch arguments…]
shot() {
  local display="$1" name="$2" wait="$3"; shift 3
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bundle" "$@" >/dev/null
  sleep "$wait"
  if xcrun simctl io "$udid" screenshot --display="$display" "$out/$name.png" >/dev/null 2>&1; then
    echo "shot $name"
  else
    echo "FAILED $name (display $display)"
  fi
}

pages="https://news.ycombinator.com,https://www.apple.com,https://en.wikipedia.org/wiki/Web_browser"

xcrun simctl ui "$udid" appearance light
shot $outer 01-outer-page 20 -PhaineinOpen "$pages"
shot $outer 02-outer-address 6 -PhaineinShow address -PhaineinType "foldable phones"
shot $outer 03-outer-tabs 6 -PhaineinShow tabs
xcrun simctl ui "$udid" appearance dark
shot $outer 04-outer-page-dark 8
shot $outer 05-outer-tabs-dark 6 -PhaineinShow tabs

if [ -z "${FOLDCTL:-}" ]; then exit 0; fi
"$FOLDCTL" "$udid" --hinge open
sleep 4
xcrun simctl ui "$udid" appearance light
shot $inner 06-inner-page 8
shot $inner 07-inner-address 6 -PhaineinShow address -PhaineinType "foldable phones"
shot $inner 08-inner-tabs 6 -PhaineinShow tabs
xcrun simctl ui "$udid" appearance dark
shot $inner 09-inner-page-dark 8
xcrun simctl ui "$udid" appearance light
"$FOLDCTL" "$udid" --hinge 100
sleep 4
shot $inner 10-half-open-address 6 -PhaineinShow address
"$FOLDCTL" "$udid" || true
