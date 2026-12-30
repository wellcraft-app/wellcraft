#!/bin/bash
# Il controllo dei dati di chi compila (`rilascio-desk.sh controlla`) su app finte: l'eccezione per figure.bin vale solo per quel file.
# Le parole dell'elenco non si stampano. Uso: scripts/prova-controlla.sh
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f scripts/copia-pubblica.vietati ]] || { echo "manca scripts/copia-pubblica.vietati: qui non c'è nulla da provare"; exit 0; }
tmp="$(mktemp -d)"; trap 'rm -r "$tmp"' EXIT; male=0
finta() { mkdir -p "$tmp/$1.app/Contents/Resources"; echo '<plist version="1.0"><dict/></plist>' > "$tmp/$1.app/Contents/Info.plist"; cp apple/App/figure.bin "$tmp/$1.app/Contents/Resources/figure.bin"; }
prova() { # nome, atteso, testo, file che deve essere indicato
  local esito=passa; scripts/rilascio-desk.sh controlla "$tmp/$1.app" > "$tmp/$1.txt" 2>&1 || esito=fermata
  if [[ $esito == "$2" ]] && grep -qF -- "$4" "$tmp/$1.txt"; then echo "OK  $3: $esito"; else echo "NO  $3: $esito, atteso $2"; male=1; fi
}
finta giusta; prova giusta passa "figure.bin di oggi" "figure.bin: 2 coincidenze note ignorate"
finta cambiata; printf 'x' | dd of="$tmp/cambiata.app/Contents/Resources/figure.bin" bs=1 seek=100 conv=notrunc 2>/dev/null; prova cambiata fermata "figure.bin con un byte cambiato" "Resources/figure.bin:"
finta altrove; echo 'D-36' > "$tmp/altrove.app/Contents/Resources/altro.bin"; prova altrove fermata "lo stesso codice in un altro file" "Resources/altro.bin:"
finta nome; parola="$(grep -E '^[A-Za-z]{5,}$' scripts/copia-pubblica.vietati | head -1 || true)"
[[ -n "$parola" ]] || { echo "NO  nell'elenco non c'è una parola semplice da provare"; exit 1; }
printf '%s\n' "$parola" > "$tmp/nome.app/Contents/Resources/altro.txt"; prova nome fermata "una parola dell'elenco" "Resources/altro.txt:"
exit $male
