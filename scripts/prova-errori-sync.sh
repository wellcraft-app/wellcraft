#!/bin/bash
# Errori di sincronizzazione visti dall'utente: casella spenta, codice sbagliato, token revocato, dispositivo scollegato.
# Archivi inventati, casella su localhost. Stampa i messaggi che l'app mostra.
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"
target="${CARGO_TARGET_DIR:-$HOME/Developer/wellcraft/.cargo-target-condiviso}"; export CARGO_TARGET_DIR="$target"
cargo build -q --manifest-path core/Cargo.toml --bin wellcraft-prova && cargo build -q --manifest-path relay/Cargo.toml || exit 1
prova="$target/debug/wellcraft-prova"; relay="$target/debug/wellcraft-relay"
work="$(mktemp -d)"; pid=""
cleanup() { [[ -n "$pid" ]] && kill "$pid" 2>/dev/null; rm -rf "$work"; }; trap cleanup EXIT
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"; url="http://127.0.0.1:$port"
j() { python3 -c "import sys,json; print(json.load(sys.stdin)$1)"; }
tok_mac="$("$relay" --dir "$work/c" init mac | tail -1)"; tok_ph="$("$relay" --dir "$work/c" token new iphone | tail -1)"
start() { "$relay" --dir "$work/c" --listen "127.0.0.1:$port" serve >"$work/r.log" 2>&1 & pid=$!; for _ in $(seq 50); do curl -sf "$url/v1/health" >/dev/null && return; sleep 0.1; done; }
start
A="$work/a.sqlite"; k="$("$prova" --db "$A" sync.make_key)"; key="$(echo "$k" | j "['key']")"; group="$(echo "$k" | j "['group']")"
"$prova" --db "$A" sync.link "{\"key\":\"$key\",\"group\":\"$group\",\"relay\":\"$url\",\"slot\":\"mac\"}" >/dev/null
run() { "$prova" --db "$A" sync.run "{\"key\":\"$key\",\"token\":\"$1\"}" 2>&1 | head -3; }
echo "== Funziona";            run "$tok_mac"
echo "== Token sbagliato";     run "0000"
echo "== Token revocato";      "$relay" --dir "$work/c" token remove mac >/dev/null 2>&1 || echo "(token remove: serve fermare la casella)"
kill "$pid"; wait "$pid" 2>/dev/null; pid=""
echo "== Casella spenta";      run "$tok_mac"
echo "== Codice sbagliato";    "$prova" --db "$A" sync.pairing.parse '{"code":"WCSYNC1.xxx"}' 2>&1 | head -2
"$prova" --db "$A" sync.pairing.parse '{"code":"ciao"}' 2>&1 | head -2
echo "== Dispositivo scollegato"; "$prova" --db "$A" sync.unlink >/dev/null; run "$tok_mac"
