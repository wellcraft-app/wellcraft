#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p build
xcodebuild -project apple/WellCraft.xcodeproj -scheme WellCraft -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath build/DerivedData \
  build > build/mac-build.log 2>&1 || { tail -n 40 build/mac-build.log; exit 1; }
open build/DerivedData/Build/Products/Debug/WellCraft.app
