#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p build
xcodebuild -project apple/WellCraft.xcodeproj -scheme WellCraft -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  "ARCHS=$(uname -m)" -derivedDataPath build/DerivedData \
  build > build/iphone-build.log 2>&1 || { tail -n 40 build/iphone-build.log; exit 1; }
echo 'Build iPhone pronta in build/DerivedData/Build/Products/Debug-iphonesimulator/WellCraft.app'
