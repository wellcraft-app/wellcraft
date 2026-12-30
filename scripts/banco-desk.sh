#!/bin/bash
# Banco di prova delle prestazioni di Desk (Debug), isolato come prova-desk.sh ma con il movimento acceso.
# Uso: scripts/banco-desk.sh <WellCraft Desk.app> [--archivio <copia da scripts/banco-storico.sh>] [--bench-rounds N] [--no-motion]
# Il processo è isolato: cartella utente finta, niente rete, portachiavi, permessi, notifiche né apertura di altre app.
set -euo pipefail
app="$1"; shift
demo="--demo"; if [[ "${1:-}" == "--archivio" ]]; then archive="$2"; shift 2; demo=""; fi
tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"
cat > "$tmp/p.sb" <<SB
(version 1)
(allow default)
(deny network-outbound (remote ip))
(deny network-inbound (local ip))
(deny lsopen)
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/WellCraft") (subpath "$HOME/Library/Application Support/WellCraftMac"))
(deny file-write* (subpath "$HOME/Library/Keychains") (subpath "$HOME/Library/Preferences"))
(deny user-preference-write)
(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system")
  (global-name "com.apple.usernotifications.usernotificationservice"))
SB
[[ -z "$demo" ]] && cp "$archive" "$tmp/prova.sqlite"
TMPDIR="$tmp/" CFFIXED_USER_HOME="$tmp" sandbox-exec -f "$tmp/p.sb" "$app/Contents/MacOS/WellCraftDesk" $demo --db "$tmp/prova.sqlite" --date 2026-12-04 --time 17:12 --mac-scheme light -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO --desk-check --desk-bench --perf-log "$@"
