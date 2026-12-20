#!/usr/bin/env bash
# Boots an iPhone Duo simulator, installs a Debug build of Phainein and takes screenshots
# of the main states, driven by the launch arguments in App/Debug/ScreenshotScript.swift.
# Usage: scripts/screenshots.sh path/to/Phainein.app [out-dir]
set -euo pipefail

app="$1"
out="${2:-shots}"
mkdir -p "$out"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")

# Use the iPhone Duo simulator the image ships with (it has a compatible runtime).
udid=$(xcrun simctl list devices available -j \
  | jq -r '[.devices | to_entries[] | .value[] | select(.name | test("Duo"))] | first | .udid // empty')
if [ -z "$udid" ]; then
  echo "No iPhone Duo simulator. Available:"; xcrun simctl list devices available; exit 1
fi
xcrun simctl list devices | grep "$udid"

# The software keyboard only shows when no hardware keyboard is "connected".
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularMode active --cellularBars 4
xcrun simctl install "$udid" "$app"

xcrun simctl io "$udid" enumerate > "$out/io-enumerate.txt" 2>&1 || true

# shot <name> <seconds to settle> [launch arguments…]
# The Duo has two screens; with more than one, simctl wants --display, so try each.
display="${display:-}"
shot() {
  local name="$1" wait="$2"; shift 2
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bundle" "$@" >/dev/null
  sleep "$wait"
  if [ -n "$display" ]; then
    xcrun simctl io "$udid" screenshot --display="$display" "$out/$name.png" >/dev/null 2>&1 \
      && echo "shot $name (display $display)" || echo "FAILED $name (display $display)"
  elif xcrun simctl io "$udid" screenshot "$out/$name.png" >/dev/null 2>&1; then
    echo "shot $name"
  else
    for d in 1 2 3; do
      xcrun simctl io "$udid" screenshot --display="$d" "$out/$name-d$d.png" >/dev/null 2>&1 \
        && echo "shot $name (display $d)"
    done
  fi
}

xcrun simctl ui "$udid" appearance light
shot 01-outer-page 20 -PhaineinOpen "https://news.ycombinator.com,https://www.apple.com,https://en.wikipedia.org/wiki/Web_browser"
shot 02-outer-address 6 -PhaineinShow address -PhaineinType "foldable phones"
shot 03-outer-tabs 6 -PhaineinShow tabs
xcrun simctl ui "$udid" appearance dark
shot 04-outer-page-dark 8
shot 05-outer-address-dark 6 -PhaineinShow address

# Unfolding: power one screen on and the others off, then shoot that screen. The Duo's
# screens show up in io-enumerate.txt; this tries each so the logs say which is which.
set +e
xcrun simctl ui "$udid" appearance light
for on in 1 2; do
  for d in 1 2; do
    if [ "$d" = "$on" ]; then state=on; else state=off; fi
    xcrun simctl io "$udid" screenConfig --display="$d" power "$state" 2>&1 | sed "s/^/display $d power $state: /"
  done
  sleep 4
  xcrun simctl io "$udid" enumerate > "$out/io-enumerate-only-$on.txt" 2>&1
  display="$on" shot "06-only-display-$on-page" 8
  display="$on" shot "07-only-display-$on-address" 6 -PhaineinShow address
done
if [ -n "${PHAINEIN_UNFOLD:-}" ]; then eval "$PHAINEIN_UNFOLD"; fi
exit 0
