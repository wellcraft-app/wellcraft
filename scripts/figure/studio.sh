#!/bin/bash
# Studio delle figure: calcola i disegni a linea degli esercizi. Serve solo a produrli, non entra nell'app.
# Uso: scripts/figure/studio.sh <gruppo> <uscita> [id,id,...] [--misure] [--bozza] [--film]
#   gruppo = file in studio/groups (senza .swift). --misure: solo i criteri. --bozza: strisce veloci.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; group="$1"; shift
bin="${TMPDIR:-/tmp}/wellcraft-studio-$group"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
xcrun swiftc -O -suppress-warnings -o "$bin" "$here"/studio/*.swift "$here/studio/groups/$group.swift"
"$bin" "$@"
