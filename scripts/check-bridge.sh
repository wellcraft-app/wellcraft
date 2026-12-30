#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
mkdir -p build
cargo build --manifest-path core/Cargo.toml --release
xcrun swiftc -I apple/Bridge apple/Bridge/DemoSession.swift apple/Checks/main.swift \
  -L core/target/release -lwellcraft_core -o build/check-bridge
./build/check-bridge
