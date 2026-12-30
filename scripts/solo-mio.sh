# Da includere (source): aprire, ritrovare e chiudere solo il programma avviato da questo script, mai un altro con lo stesso nome.
# Un numero di processo vale solo se il suo eseguibile è ancora quello atteso: i numeri si riusano.
e_mio() { [[ "${1:-}" =~ ^[0-9]+$ ]] && [[ "$(ps -p "$1" -o comm= 2>/dev/null)" == "$2" ]]; }
# chiudi_mio <file col numero> <eseguibile>
chiudi_mio() {
  local n; n=$(cat "$1" 2>/dev/null || true)
  if e_mio "$n" "$2"; then
    kill "$n" 2>/dev/null || true
    for _ in {1..50}; do e_mio "$n" "$2" || break; sleep 0.1; done
    if e_mio "$n" "$2"; then echo "Il programma avviato prima (processo $n) non si chiude: chiudilo a mano." >&2; return 1; fi
  fi
  rm -f "$1"
}
# apri_mio <file col numero> <app> <eseguibile> [argomenti]: apre una copia nuova e ne scrive il numero
apri_mio() {
  local f="$1" app="$2" bin="$3" prima n; shift 3
  prima=" $(ps -axo pid=,comm= | awk -v b="$bin" '{p=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == b) printf "%s ", p}')"
  open -n "$app" --args "$@"
  for _ in {1..100}; do
    for n in $(ps -axo pid=,comm= | awk -v b="$bin" '{p=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == b) print p}'); do
      [[ "$prima" == *" $n "* ]] || { echo "$n" > "$f"; return 0; }
    done
    sleep 0.1
  done
  echo "Il programma non si è aperto." >&2; return 1
}
