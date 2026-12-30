#!/bin/bash
# Fotografa l'app Mac su una schermata e un tema, con i dati di prova del 4-12-2026 alle 17:12.
# Uso: scripts/snap.sh <area>/<id> light|dark out.png [cartella DerivedData]
# Esempio: scripts/snap.sh training/seduta dark /tmp/seduta-scuro.png build/DerivedData-allenamento-a
set -euo pipefail
cd "$(dirname "$0")/.."
dd="${4:-build/DerivedData}"
app="$dd/Build/Products/Debug/WellCraft.app/Contents/MacOS/WellCraft"
out="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"
"$app" --screen "$1" --scheme "$2" --demo --date 2026-12-04 --time 17:12 --snapshot "$out" >/dev/null 2>&1 &
pid=$!
( sleep 20; kill "$pid" 2>/dev/null ) &
wait "$pid" || { echo "Cattura non riuscita ($1, $2)" >&2; exit 1; }
echo "$out"
