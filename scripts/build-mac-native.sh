#!/bin/bash
# App Mac nativa (progetto separato mac/WellCraftMac.xcodeproj).
# Dentro Xcode (fase «Build Rust core») compila la libreria del nucleo per macOS, con lo stesso script dell'app iOS.
# Da terminale compila tutta l'app: scripts/build-mac-native.sh [--derived <cartella>]
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${PLATFORM_NAME:-}" ]]; then
  exec scripts/build-rust-apple.sh
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
derived="build/DerivedDataMac"
[[ "${1:-}" != "--derived" ]] || derived="$2"
mkdir -p build
xcodebuild -project mac/WellCraftMac.xcodeproj -scheme WellCraftMac -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" \
  build > build/mac-build.log 2>&1 || { grep -E "error:" build/mac-build.log | sort -u | head -30; exit 1; }
echo "Build Mac pronta in $derived/Build/Products/Debug/WellCraft Desk.app"
