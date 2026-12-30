#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
./scripts/build-iphone.sh
# Un UUID esplicito ha precedenza; altrimenti il primo iPhone disponibile.
device="${1:-$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group if "iPhone" in d["name"]]; devices.sort(key=lambda d: d["state"] != "Booted"); print(devices[0]["udid"] if devices else "")')}"
if [[ -z "$device" ]]; then
  echo 'Manca un simulatore iPhone: installare il runtime iOS da Xcode > Settings > Components e creare un iPhone in Devices and Simulators.' >&2
  exit 1
fi
if ! xcrun simctl list devices booted | /usr/bin/grep -q "$device"; then
  xcrun simctl boot "$device"
fi
xcrun simctl bootstatus "$device" -b
open "$DEVELOPER_DIR/Applications/Simulator.app" 2>/dev/null || true
xcrun simctl install "$device" build/DerivedData/Build/Products/Debug-iphonesimulator/WellCraft.app
app=build/DerivedData/Build/Products/Debug-iphonesimulator/WellCraft.app
xcrun simctl launch --terminate-running-process "$device" "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")" "${@:2}"
