#!/bin/bash
# Compila e apre WellCraft Desk (l'app Mac nativa, progetto mac/WellCraftMac.xcodeproj).
# L'app iOS sul Mac resta con scripts/run-mac.sh.
# In sviluppo apre l'archivio demo temporaneo; per quello vero: scripts/run-desk.sh --archivio
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/solo-mio.sh
derived="${DESK_DERIVED:-build/DerivedDataMac}"
scripts/build-mac-native.sh --derived "$derived"
# Chiude solo la copia aperta da questo script: la Desk installata e le altre restano aperte.
app="$(cd "$derived/Build/Products/Debug" && pwd -P)/WellCraft Desk.app"; bin="$app/Contents/MacOS/WellCraftDesk"
chiudi_mio "$derived/run-desk.pid" "$bin"
apri_mio "$derived/run-desk.pid" "$app" "$bin" "$@"
