#!/bin/bash
# Preme tutti i pulsanti dell'app iOS su Mac (Debug) con dati inventati. Uso: scripts/prova-pulsanti.sh <WellCraft.app> [area] [altri argomenti]
# L’app va compilata con: xcodebuild … SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG WC_APP_ID=it.wellcraft.collaudo (il progetto da solo non definisce DEBUG).
# Il processo è isolato: cartella utente finta, niente rete, portachiavi, permessi, notifiche né apertura di altre app.
set -euo pipefail
app="$1"; area="${2:-}"; shift; [ $# -gt 0 ] && shift
tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/p.sb" <<SB
(version 1)
(allow default)
(deny network-outbound (remote ip))
(deny network-inbound (local ip))
(deny lsopen)
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/WellCraft"))
(deny file-write* (subpath "$HOME/Library/Keychains") (subpath "$HOME/Library/Preferences"))
(deny user-preference-write)
(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system")
  (global-name "com.apple.usernotifications.usernotificationservice"))
SB
TMPDIR="$tmp/" CFFIXED_USER_HOME="$tmp" sandbox-exec -f "$tmp/p.sb" "$app/Contents/MacOS/WellCraft" --demo --db "$tmp/prova.sqlite" --no-motion --taps $area -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO "$@"
