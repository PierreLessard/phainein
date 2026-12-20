#!/usr/bin/env bash
# Boots an iPhone Duo simulator, installs a Debug build of Phainein and takes screenshots
# of the main states, driven by the launch arguments in App/Debug/ScreenshotScript.swift.
# Usage: scripts/screenshots.sh path/to/Phainein.app [out-dir]
set -euo pipefail

app="$1"
out="${2:-shots}"
mkdir -p "$out"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")

type=$(xcrun simctl list devicetypes -j | jq -r '.devicetypes[] | select(.name | test("Duo")) | .identifier' | head -n 1)
runtime=$(xcrun simctl list runtimes -j | jq -r '[.runtimes[] | select(.platform == "iOS" and .isAvailable)] | last | .identifier')
if [ -z "$type" ]; then
  echo "No iPhone Duo simulator type. Available:"; xcrun simctl list devicetypes; exit 1
fi
echo "device type: $type, runtime: $runtime"

# The software keyboard only shows when no hardware keyboard is "connected".
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
udid=$(xcrun simctl create phainein-shots "$type" "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularMode active --cellularBars 4
xcrun simctl install "$udid" "$app"

# shot <name> <seconds to settle> [launch arguments…]
shot() {
  local name="$1" wait="$2"; shift 2
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bundle" "$@" >/dev/null
  sleep "$wait"
  xcrun simctl io "$udid" screenshot "$out/$name.png" >/dev/null 2>&1
  echo "shot $name"
}

xcrun simctl ui "$udid" appearance light
shot 01-outer-page 20 -PhaineinOpen "https://news.ycombinator.com,https://www.apple.com,https://en.wikipedia.org/wiki/Web_browser"
shot 02-outer-address 6 -PhaineinShow address -PhaineinType "foldable phones"
shot 03-outer-tabs 6 -PhaineinShow tabs
xcrun simctl ui "$udid" appearance dark
shot 04-outer-page-dark 8
shot 05-outer-address-dark 6 -PhaineinShow address

# Unfolded (inner display), if this simulator can unfold from the command line.
if [ -n "${PHAINEIN_UNFOLD:-}" ]; then
  eval "$PHAINEIN_UNFOLD"
  sleep 3
  xcrun simctl ui "$udid" appearance light
  shot 06-inner-page 8
  shot 07-inner-address 6 -PhaineinShow address
fi
