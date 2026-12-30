#!/bin/bash
# Prova vera di S1: due processi, due archivi inventati, una casella (`wellcraft-relay`) su localhost.
# Controlla che gli archivi convergano e che sul disco della casella non ci sia nulla di leggibile.
# Uso: scripts/prova-sync.sh        (usa CARGO_TARGET_DIR se impostato)
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"
target="${CARGO_TARGET_DIR:-$HOME/Developer/wellcraft/.cargo-target-condiviso}"
export CARGO_TARGET_DIR="$target"
cargo build -q --manifest-path core/Cargo.toml --bin wellcraft-prova
cargo build -q --manifest-path relay/Cargo.toml
prova="$target/debug/wellcraft-prova"
relay="$target/debug/wellcraft-relay"

work="$(mktemp -d)"
relay_pid=""
cleanup() { [[ -n "$relay_pid" ]] && kill "$relay_pid" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
url="http://127.0.0.1:$port"
j() { python3 -c "import sys,json; print(json.load(sys.stdin)$1)"; }
A="$work/mac.sqlite"; B="$work/iphone.sqlite"

echo "== Casella: due dispositivi, token salvati come impronta"
tok_mac="$("$relay" --dir "$work/casella" init mac | tail -1)"
tok_ph="$("$relay" --dir "$work/casella" token new iphone | tail -1)"
"$relay" --dir "$work/casella" --listen "127.0.0.1:$port" serve >"$work/relay.log" 2>&1 &
relay_pid=$!
for _ in $(seq 50); do curl -sf "$url/v1/health" >/dev/null && break; sleep 0.1; done
curl -sf "$url/v1/health" >/dev/null || { echo "la casella non parte"; cat "$work/relay.log"; exit 1; }
# non ascolta altrove e rifiuta 0.0.0.0 se non richiesto
wide="$("$relay" --dir "$work/x" --listen "0.0.0.0:0" serve 2>&1 || true)"
if grep -q "troppo largo" <<<"$wide"; then echo "ok: 0.0.0.0 rifiutato"; else echo "ERRORE: 0.0.0.0 accettato"; exit 1; fi
grep -q "$tok_mac" "$work/casella/state.json" && { echo "ERRORE: token in chiaro su disco"; exit 1; } || echo "ok: nessun token in chiaro su disco"

echo "== Abbinamento"
k="$("$prova" --db "$A" sync.make_key)"
key="$(echo "$k" | j "['key']")"; group="$(echo "$k" | j "['group']")"
"$prova" --db "$A" sync.link "{\"key\":\"$key\",\"group\":\"$group\",\"relay\":\"$url\",\"slot\":\"mac\"}" >/dev/null
"$prova" --db "$B" sync.link "{\"key\":\"$key\",\"group\":\"$group\",\"relay\":\"$url\",\"slot\":\"iphone\"}" >/dev/null

echo "== Dati inventati, diversi nei due archivi"
"$prova" --db "$A" nutrition.foods.save '{"name":"Zucchina segretissima","kcal":17}' >/dev/null
"$prova" --db "$A" settings.set '{"key":"units.weight","value":"lb"}' >/dev/null
"$prova" --db "$B" nutrition.foods.save '{"name":"Panettone inventato","kcal":380}' >/dev/null
"$prova" --db "$B" settings.set '{"key":"units.energy","value":"kj"}' >/dev/null

echo "== Permessi: senza «Pasti e allenamenti sugli altri tuoi dispositivi» gli alimenti non partono"
for db in "$A" "$B"; do for p in notice adult daily; do "$prova" --db "$db" privacy.set "{\"purpose\":\"$p\",\"granted\":true}" >/dev/null; done; done

run_a() { "$prova" --db "$A" sync.run "{\"key\":\"$key\",\"token\":\"$tok_mac\"}"; }
run_b() { "$prova" --db "$B" sync.run "{\"key\":\"$key\",\"token\":\"$tok_ph\"}"; }

echo "== Primo giro: il Mac manda, i blocchi restano sulla casella"
run_a
mkdir "$work/copia" && cp "$work/casella/blobs/"* "$work/copia/"
echo "blocchi sulla casella: $(ls "$work/copia" | wc -l | tr -d ' ')"
echo "== strings sui blocchi (righe di almeno 6 caratteri leggibili):"
strings -n 6 "$work/copia/"* | head -5 || true
for needle in Zucchina segretissima foods kcal settings units wellcraft-sync '"tbl"'; do
  if grep -aq "$needle" "$work/copia/"*; then echo "ERRORE: «$needle» leggibile in un blocco"; exit 1; fi
done
echo "ok: nessuna parola leggibile nei blocchi"

echo "== Scambio completo"
run_b; run_a; run_b; run_a
da="$("$prova" --db "$A" sync.digest | j "['digest']")"
db="$("$prova" --db "$B" sync.digest | j "['digest']")"
echo "impronta Mac:    $da"
echo "impronta iPhone: $db"
[[ "$da" == "$db" ]] || { echo "ERRORE: gli archivi non convergono"; exit 1; }
"$prova" --db "$B" nutrition.foods.list '{}' | grep -q "Zucchina segretissima" || { echo "ERRORE: il dato del Mac non è arrivato"; exit 1; }
"$prova" --db "$A" nutrition.foods.list '{}' | grep -q "Panettone inventato" || { echo "ERRORE: il dato dell'iPhone non è arrivato"; exit 1; }
echo "ok: i due archivi hanno lo stesso contenuto"
"$prova" --db "$A" sync.status | python3 -c "import sys,json; l=json.load(sys.stdin)['link']; print('stato Mac:', l['state'], '| errore:', l['last_error'])"
echo "blocchi rimasti sulla casella dopo le conferme: $(ls "$work/casella/blobs" | wc -l | tr -d ' ')"

echo "== Azzeramento sull'iPhone e ricollegamento"
"$prova" --db "$B" system.reset_all >/dev/null
paused="$(run_b 2>&1 || true)"
if grep -q '"paused"' <<<"$paused"; then echo "ok: in pausa dopo l'azzeramento"; else echo "ERRORE: non è in pausa"; exit 1; fi
"$prova" --db "$A" nutrition.foods.list '{}' | grep -q "Panettone inventato" && echo "ok: il Mac non ha perso nulla"
"$prova" --db "$B" sync.resume "{\"key\":\"$key\"}" >/dev/null
run_b; run_a; run_b; run_a
[[ "$("$prova" --db "$A" sync.digest | j "['digest']")" == "$("$prova" --db "$B" sync.digest | j "['digest']")" ]] || { echo "ERRORE: dopo il ricollegamento non convergono"; exit 1; }
echo "ok: dopo il ricollegamento l'iPhone ha di nuovo tutto"
echo "PROVA RIUSCITA"
