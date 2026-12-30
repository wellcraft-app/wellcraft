#!/bin/bash
# Cattura la finestra vera dell'app Mac, in sviluppo con l'archivio demo.
# uso: scripts/mac-snap.sh <vista> <ruolo> <chiaro|scuro> <LxA> <file.png>
#   es. scripts/mac-snap.sh todayDay both light 1280x800 /tmp/oggi.png
# `screencapture` richiede il permesso di registrazione schermo: l'app disegna da sé la propria finestra (--mac-snap).
set -euo pipefail
cd "$(dirname "$0")/.."
app="${MAC_APP:-$HOME/Developer/wellcraft/.derived/mac-v2/Build/Products/Debug/WellCraft Desk.app/Contents/MacOS/WellCraftDesk}"
scheme="$3"; [[ "$scheme" == chiaro ]] && scheme=light; [[ "$scheme" == scuro ]] && scheme=dark
# A volte macOS non apre la finestra: si riprova. `timeout` chiude solo il programma avviato qui; gli altri aperti non si toccano.
# Le preferenze non si scrivono: l'identificativo è lo stesso della Desk installata.
gabbia='(version 1)(allow default)(deny user-preference-write)(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))'
for try in 1 2 3 4; do
  [[ $try == 1 ]] || sleep 2
  rm -f "$5"
  timeout 60 sandbox-exec -p "$gabbia" "$app" -ApplePersistenceIgnoreState YES --date 2026-12-04 --time 17:12 \
    --mac-view "$1" --mac-role "$2" --mac-scheme "$scheme" --mac-size "$4" --mac-snap "$5" ${MAC_EXTRA:-} --mac-snap-delay "${SNAP_DELAY:-3}" 2>/dev/null | grep MACSNAP && exit 0
done
echo "Nessuna finestra aperta dopo 4 tentativi" >&2; exit 1
