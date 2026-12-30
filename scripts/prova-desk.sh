#!/bin/bash
# Collaudo della panoramica di Desk (Debug) con dati inventati. Uso: scripts/prova-desk.sh <WellCraft Desk.app> [cartella per le immagini]
# Il collaudo è mac/App/MacDeskCheck.swift. La finestra è trasparente; diventa attiva solo se il Mac è inattivo da 10 minuti.
# Solo «Collega la tua IA», in pochi secondi: scripts/prova-desk.sh <app> --desk-ia
# Tema scuro: SCHEMA=dark scripts/prova-desk.sh …
# Il processo è isolato: cartella utente finta (anche per le preferenze: l'app di prova si chiama come quella installata), niente rete, portachiavi, permessi, notifiche né apertura di altre app.
set -euo pipefail
app="$1"; shift
# Una alla volta: le preferenze sono le stesse per ogni app di prova aperta, e chi parte le ripulisce a chi sta già girando.
exec 9> "${TMPDIR:-/tmp}/wellcraft-prova-desk.lock"
/usr/bin/lockf -t 7200 9 || { echo "Un'altra prova di Desk è ancora aperta dopo due ore." >&2; exit 1; }
tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"
# Spazio e apostrofo di proposito: i percorsi copiati in «Collega la tua IA» devono reggerli.
dati="$tmp/L'archivio di prova"; mkdir "$dati"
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
TMPDIR="$dati/" CFFIXED_USER_HOME="$tmp" sandbox-exec -f "$tmp/p.sb" "$app/Contents/MacOS/WellCraftDesk" --demo --db "$tmp/prova.sqlite" --no-motion --date 2026-12-04 --time 17:12 --mac-scheme "${SCHEMA:-light}" -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO --desk-check "$@"
