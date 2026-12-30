#!/bin/bash
# Prova la griglia dei widget da sola, senza app: scripts/prova-griglia.sh
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
xcrun swiftc -O -parse-as-library -o "$out/prova-griglia" apple/App/DeskGrid.swift apple/Checks/GridCheck.swift
"$out/prova-griglia"
