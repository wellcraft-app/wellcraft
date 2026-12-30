#!/bin/bash
# Prova il calcolo del sonno da solo, senza app né telefono: scripts/prova-sonno.sh
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
xcrun swiftc -parse-as-library -o "$out/prova-sonno" apple/App/SleepEstimate.swift apple/Checks/SleepCheck.swift
"$out/prova-sonno"
