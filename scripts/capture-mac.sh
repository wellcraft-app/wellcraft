#!/bin/bash
# Avvia l'app Mac su una schermata e un tema, e salva la finestra in PNG.
# Uso: scripts/capture-mac.sh training/seduta dark [out.png]
# Senza out.png lascia l'app aperta (per esempio per fotografarla con altri strumenti).
# Con out.png serve il permesso di registrazione schermo per il processo che lo lancia.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/solo-mio.sh
app="$(cd build/DerivedData/Build/Products/Debug && pwd -P)/WellCraft.app"; pid=build/capture-mac.pid
bin="$app/WellCraft"; [[ -d "$app/Contents" ]] && bin="$app/Contents/MacOS/WellCraft"
chiudi_mio "$pid" "$bin"
apri_mio "$pid" "$app" "$bin" --screen "$1" --scheme "$2"
sleep "${WAIT:-2.5}"
[[ $# -lt 3 ]] && exit 0
id=$(MIO="$(cat "$pid")" swift -e 'import Foundation
import CoreGraphics
let mine = Int(ProcessInfo.processInfo.environment["MIO"]!)!
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in l where (w["kCGWindowOwnerPID"] as? Int) == mine && (w["kCGWindowLayer"] as? Int) == 0 { print(w["kCGWindowNumber"]!); break }')
[[ -n "$id" ]] || { chiudi_mio "$pid" "$bin"; echo "Nessuna finestra da fotografare." >&2; exit 1; }
screencapture -x -o -l "$id" "$3"
chiudi_mio "$pid" "$bin"
