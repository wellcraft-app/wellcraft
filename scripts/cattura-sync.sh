#!/bin/bash
# Cattura le schermate di sincronizzazione (app iOS su Mac, archivi inventati in build/cat). Uso: scripts/cattura-sync.sh <db> <schermata> <chiaro|scuro> <file.png>
set -euo pipefail
cd "$(dirname "$0")/.."
app="${APP:-build/DerivedDataMacIOS/Build/Products/Debug/WellCraft.app/Contents/MacOS/WellCraft}"
s="$3"; [[ "$s" == chiaro ]] && s=light; [[ "$s" == scuro ]] && s=dark
out="$(cd "$(dirname "$4")" && pwd)/$(basename "$4")"
"$app" --screen "more/$2" --scheme "$s" --db "build/cat/$1.sqlite" --date 2026-12-04 --time 17:12 --snapshot "$out" --snapshot-delay 3 >/dev/null 2>&1 &
pid=$!; ( sleep 25; kill "$pid" 2>/dev/null ) & wait "$pid" || { echo "Cattura non riuscita ($2)" >&2; exit 1; }
