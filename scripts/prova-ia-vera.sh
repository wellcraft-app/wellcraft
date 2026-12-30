#!/bin/bash
# «La tua IA» con Claude Code e Codex veri, su un archivio inventato. Uso: scripts/prova-ia-vera.sh <WellCraft Desk.app> <cartella immagini> <claude|chatgpt|entrambi> [--breve] [--attesa]
# Consuma l'abbonamento di chi la lancia: pochi turni. L'archivio vero resta negato anche ai programmi avviati dall'app.
# A differenza di prova-desk.sh rete e portachiavi sono aperti: servono al programma per usare e rinnovare il suo accesso.
set -euo pipefail
app="$1"; img="$2"; chi="$3"; shift 3
tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"
dati="$tmp/L'archivio di prova"; mkdir "$dati"
vero() {
  case "$1" in
    claude) echo "${CLAUDE_BIN:-$HOME/.local/bin/claude}";;
    chatgpt) echo "${CODEX_BIN:-/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex}";;
  esac
}
case "$chi" in claude|chatgpt) chi="$chi";; entrambi) chi="claude chatgpt";; *) echo "claude, chatgpt o entrambi"; exit 2;; esac
mkdir -p "$img"; finti=()
# L'app ha una cartella utente finta, il programma no. Gli argomenti si annotano: servono a prova-codex-strumenti.py.
for c in $chi; do
  cat > "$tmp/programma-$c" <<SH
#!/bin/bash
unset CFFIXED_USER_HOME
/usr/bin/python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "\$@" >> "$img/argomenti-$c.jsonl"
exec "$(vero "$c")" "\$@"
SH
  chmod 700 "$tmp/programma-$c"; : > "$img/argomenti-$c.jsonl"; finti+=("--finta-$c" "$tmp/programma-$c")
done
cat > "$tmp/p.sb" <<SB
(version 1)
(allow default)
(deny lsopen)
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/WellCraft") (subpath "$HOME/Library/Application Support/WellCraftMac"))
(deny user-preference-write)
(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system") (global-name "com.apple.usernotifications.usernotificationservice"))
SB
TMPDIR="$dati/" CFFIXED_USER_HOME="$tmp" sandbox-exec -f "$tmp/p.sb" "$app/Contents/MacOS/WellCraftDesk" --demo --db "$tmp/prova.sqlite" --no-motion --date 2026-12-04 --time 17:12 --mac-scheme light -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO --desk-check "$img" --desk-ia-vera "${finti[@]}" "$@"
