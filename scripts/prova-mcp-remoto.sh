#!/usr/bin/env bash
# Prova con curl dell'intero flusso del server MCP remoto, tutto su localhost e con un archivio inventato:
# scoperta, 401, registrazione, consenso con frase d'accesso, PKCE, token, chiamata, scritture rifiutate,
# rinnovo con rotazione, riuso rifiutato, Origin estraneo, revoca da riga di comando; poi registrazione chiusa,
# frase obbligatoria, --no-auth-local contro i proxy, file sempre espliciti.
# Non apre la rete, non tocca l'archivio vero. Uso: scripts/prova-mcp-remoto.sh [percorso del binario]
set -euo pipefail

BIN="${1:-${CARGO_TARGET_DIR:-core/target}/release/wellcraft-mcp}"
[ -x "$BIN" ] || { echo "Binario non trovato: $BIN (cargo build --release --bin wellcraft-mcp)"; exit 2; }
for t in curl sqlite3 xxd shasum; do command -v "$t" >/dev/null || { echo "Manca $t"; exit 2; }; done

DIR="$(mktemp -d)"
PORT="${PORTA:-$((20000 + RANDOM % 20000))}"
BASE="http://127.0.0.1:$PORT"
export WELLCRAFT_MCP_PASSPHRASE="frase-di-prova-$RANDOM$RANDOM"
SERVER_PID=""
cleanup() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true; rm -rf "$DIR"; }
trap cleanup EXIT
ok() { printf '  ok  %s\n' "$1"; }
no() { printf '  NO  %s\n' "$1"; exit 1; }
expect() { [ "$2" = "$3" ] && ok "$1" || no "$1 (atteso «$3», ottenuto «$2»)"; }
field() { sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p" | head -1; }
rpc() { # token, corpo JSON → corpo; il codice HTTP resta in $DIR/status
  curl -s -o "$DIR/body" -w '%{http_code}' -X POST "$BASE/mcp" -H 'Content-Type: application/json' \
    ${1:+-H "Authorization: Bearer $1"} -d "$2" >"$DIR/status"; cat "$DIR/body"; }

echo "== Archivio inventato"
DB="$DIR/prova.sqlite"; touch "$DB"
"$BIN" --db "$DB" </dev/null
for k in mcp.enabled mcp.allow.training mcp.allow.nutrition mcp.allow.health mcp.allow.training.write mcp.allow.nutrition.write; do
  sqlite3 "$DB" "INSERT OR REPLACE INTO settings(key,value) VALUES ('$k','true');"
done
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"seme"}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"nutrition_water_add","arguments":{"date":"2026-12-04","ml":750,"preview":false}}}' \
  | "$BIN" --db "$DB" | tail -1 | grep -q '"isError":false' && ok "acqua inventata scritta (750 ml, in locale)" || no "seme"

echo "== Avvio del server (solo loopback, registrazione aperta solo per questa prova)"
"$BIN" --db "$DB" --http "127.0.0.1:$PORT" --allow-register 2>"$DIR/server.log" &
SERVER_PID=$!
for _ in $(seq 1 50); do curl -s -o /dev/null "$BASE/.well-known/oauth-protected-resource" && break; sleep 0.1; done

echo "== Scoperta"
curl -s -D "$DIR/h" -o /dev/null -X POST "$BASE/mcp" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"ping"}'
grep -qi '^HTTP/1.1 401' "$DIR/h" && ok "senza token: 401" || no "senza token: 401"
grep -i '^www-authenticate' "$DIR/h" | grep -q "resource_metadata=\"$BASE/.well-known/oauth-protected-resource/mcp\"" && ok "WWW-Authenticate indica i metadati" || no "WWW-Authenticate"
curl -s "$BASE/.well-known/oauth-protected-resource/mcp" | grep -q "\"authorization_servers\":\[\"$BASE\"\]" && ok "metadati della risorsa" || no "metadati della risorsa"
META="$(curl -s "$BASE/.well-known/oauth-authorization-server")"
echo "$META" | grep -q '"code_challenge_methods_supported":\["S256"\]' && ok "metadati del server: PKCE S256" || no "metadati del server"

echo "== Registrazione del client"
REDIRECT="https://claude.ai/api/mcp/auth_callback"
REG="$(curl -s -X POST "$BASE/register" -H 'Content-Type: application/json' -d "{\"client_name\":\"Claude (prova)\",\"redirect_uris\":[\"$REDIRECT\"]}")"
CLIENT="$(echo "$REG" | field client_id)"; [ -n "$CLIENT" ] && ok "client $CLIENT" || no "registrazione"
BAD="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/register" -H 'Content-Type: application/json' -d '{"client_name":"x","redirect_uris":["https://evil.example/cb"]}')"
expect "indirizzo di ritorno estraneo rifiutato" "$BAD" 400

echo "== Autorizzazione con PKCE"
VERIFIER="$(head -c 48 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=\n' | cut -c1-64)"
CHALLENGE="$(printf %s "$VERIFIER" | shasum -a 256 | cut -d' ' -f1 | xxd -r -p | base64 | tr '+/' '-_' | tr -d '=\n')"
RES="$BASE/mcp"
ENC_REDIRECT="https%3A%2F%2Fclaude.ai%2Fapi%2Fmcp%2Fauth_callback"
Q="response_type=code&client_id=$CLIENT&redirect_uri=$ENC_REDIRECT&code_challenge=$CHALLENGE&code_challenge_method=S256&state=abc123&resource=$(printf %s "$RES" | sed 's|:|%3A|g; s|/|%2F|g')"
PAGE="$(curl -s -D "$DIR/hc" "$BASE/authorize?$Q")"
RID="$(echo "$PAGE" | sed -n 's/.*name="request_id" value="\([^"]*\)".*/\1/p')"
[ -n "$RID" ] && ok "pagina di consenso con richiesta in sospeso" || no "pagina di consenso"
grep -qi '^referrer-policy: same-origin' "$DIR/hc" && ok "pagina di consenso con Referrer-Policy same-origin (il browser manda l'Origin vero)" || no "Referrer-Policy della pagina di consenso"
echo "$PAGE" | grep -q 'solo se hai avviato tu' && ok "la pagina avvisa di scrivere la frase solo se si è avviato il collegamento" || no "avviso sulla frase"
echo "$PAGE" | grep -q 'Claude (prova)' && ok "la pagina mostra il nome del client" || no "nome del client"
WRONG="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/authorize" --data-urlencode "request_id=$RID" --data-urlencode "passphrase=sbagliata-sbagliata" -d action=approve)"
expect "frase errata rifiutata" "$WRONG" 403
curl -s -D "$DIR/h" -o /dev/null -X POST "$BASE/authorize" --data-urlencode "request_id=$RID" --data-urlencode "passphrase=$WELLCRAFT_MCP_PASSPHRASE" -d action=approve
LOCATION="$(grep -i '^location:' "$DIR/h" | tr -d '\r' | sed 's/^[Ll]ocation: //')"
case "$LOCATION" in "$REDIRECT"?*) ok "reindirizzamento all'indirizzo registrato";; *) no "reindirizzamento: $LOCATION";; esac
CODE="$(echo "$LOCATION" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p')"
echo "$LOCATION" | grep -q 'state=abc123' && echo "$LOCATION" | grep -q "iss=" && ok "state e iss restituiti" || no "state/iss"

echo "== Token"
BADV="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/token" -d grant_type=authorization_code -d "code=$CODE" -d "client_id=$CLIENT" --data-urlencode "redirect_uri=$REDIRECT" -d "code_verifier=$(printf 'x%.0s' $(seq 1 50))")"
expect "PKCE sbagliato rifiutato (e il codice si brucia)" "$BADV" 400
# Nuovo giro per il codice buono.
PAGE="$(curl -s "$BASE/authorize?$Q")"; RID="$(echo "$PAGE" | sed -n 's/.*name="request_id" value="\([^"]*\)".*/\1/p')"
curl -s -D "$DIR/h" -o /dev/null -X POST "$BASE/authorize" --data-urlencode "request_id=$RID" --data-urlencode "passphrase=$WELLCRAFT_MCP_PASSPHRASE" -d action=approve
CODE="$(grep -i '^location:' "$DIR/h" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p' | tr -d '\r')"
TOK="$(curl -s -X POST "$BASE/token" -d grant_type=authorization_code -d "code=$CODE" -d "client_id=$CLIENT" --data-urlencode "redirect_uri=$REDIRECT" -d "code_verifier=$VERIFIER" --data-urlencode "resource=$RES")"
ACCESS="$(echo "$TOK" | field access_token)"; REFRESH="$(echo "$TOK" | field refresh_token)"
[ -n "$ACCESS" ] && [ -n "$REFRESH" ] && ok "token d'accesso e di rinnovo emessi (scadenza $(echo "$TOK" | sed -n 's/.*"expires_in":\([0-9]*\).*/\1/p') s)" || no "token: $TOK"
REUSE="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/token" -d grant_type=authorization_code -d "code=$CODE" -d "client_id=$CLIENT" --data-urlencode "redirect_uri=$REDIRECT" -d "code_verifier=$VERIFIER")"
expect "codice riusato rifiutato" "$REUSE" 400
expect "…e il token nato da quel codice è revocato" "$(rpc "$ACCESS" '{"jsonrpc":"2.0","id":1,"method":"ping"}' >/dev/null; cat "$DIR/status")" 401

echo "== Nuovo giro completo per le prove sul server"
PAGE="$(curl -s "$BASE/authorize?$Q")"; RID="$(echo "$PAGE" | sed -n 's/.*name="request_id" value="\([^"]*\)".*/\1/p')"
curl -s -D "$DIR/h" -o /dev/null -X POST "$BASE/authorize" --data-urlencode "request_id=$RID" --data-urlencode "passphrase=$WELLCRAFT_MCP_PASSPHRASE" -d action=approve
CODE="$(grep -i '^location:' "$DIR/h" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p' | tr -d '\r')"
TOK="$(curl -s -X POST "$BASE/token" -d grant_type=authorization_code -d "code=$CODE" -d "client_id=$CLIENT" --data-urlencode "redirect_uri=$REDIRECT" -d "code_verifier=$VERIFIER")"
ACCESS="$(echo "$TOK" | field access_token)"; REFRESH="$(echo "$TOK" | field refresh_token)"
[ -n "$ACCESS" ] && ok "nuovi token" || no "nuovi token"

echo "== Chiamate MCP"
R="$(rpc "$ACCESS" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"prova"}}}')"
echo "$R" | grep -q '"name":"wellcraft"' && ok "initialize" || no "initialize"
R="$(rpc "$ACCESS" '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"nutrition_water_day","arguments":{"date":"2026-12-04"}}}')"
echo "$R" | grep -q '750' && echo "$R" | grep -q '"isError":false' && ok "lettura: 750 ml letti dall'archivio inventato" || no "lettura: $R"
R="$(rpc "$ACCESS" '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"nutrition_water_add","arguments":{"date":"2026-12-04","ml":100,"preview":false}}}')"
echo "$R" | grep -q '"isError":true' && echo "$R" | grep -q 'modalità remota' && ok "scrittura rifiutata (spente nella modalità remota, anche con il permesso di modificare acceso)" || no "scrittura: $R"
R="$(rpc "$ACCESS" '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"nutrition_water_day","arguments":{"date":"2026-12-04"}}}')"
echo "$R" | grep -q '750' && ok "l'archivio non è cambiato" || no "archivio cambiato"
expect "Origin estraneo → 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/mcp" -H 'Content-Type: application/json' -H 'Origin: https://evil.example' -H "Authorization: Bearer $ACCESS" -d '{"jsonrpc":"2.0","id":1,"method":"ping"}')" 403
expect "Host estraneo → 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/mcp" -H 'Host: evil.example' -H 'Content-Type: application/json' -H "Authorization: Bearer $ACCESS" -d '{"jsonrpc":"2.0","id":1,"method":"ping"}')" 403
expect "GET su /mcp → 405" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/mcp" -H "Authorization: Bearer $ACCESS")" 405

echo "== Rinnovo con rotazione"
T2="$(curl -s -X POST "$BASE/token" -d grant_type=refresh_token -d "refresh_token=$REFRESH" -d "client_id=$CLIENT")"
ACCESS2="$(echo "$T2" | field access_token)"; REFRESH2="$(echo "$T2" | field refresh_token)"
[ -n "$ACCESS2" ] && [ "$REFRESH2" != "$REFRESH" ] && ok "token nuovi, rinnovo ruotato" || no "rinnovo: $T2"
rpc "$ACCESS2" '{"jsonrpc":"2.0","id":1,"method":"ping"}' >/dev/null; expect "il token nuovo funziona" "$(cat "$DIR/status")" 200
expect "il vecchio rinnovo non vale più" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/token" -d grant_type=refresh_token -d "refresh_token=$REFRESH" -d "client_id=$CLIENT")" 400

echo "== Revoca da riga di comando"
"$BIN" tokens list --db "$DB"
GRANT="$("$BIN" tokens list --db "$DB" | grep -v revocato | sed -n 's/^\(g_[0-9a-f]*\) .*/\1/p' | tail -1)"
[ -n "$GRANT" ] || no "nessun accesso attivo da revocare"
"$BIN" tokens revoke "$GRANT" --db "$DB"
rpc "$ACCESS2" '{"jsonrpc":"2.0","id":1,"method":"ping"}' >/dev/null; expect "dopo la revoca il token è respinto" "$(cat "$DIR/status")" 401

echo "== Avvii rifiutati"
for addr in 0.0.0.0:1 '[::]:1'; do
  if "$BIN" --db "$DB" --http "$addr" 2>/dev/null; then no "ha accettato $addr"; else ok "rifiutato $addr"; fi
done
if env -u WELLCRAFT_MCP_PASSPHRASE "$BIN" --db "$DB" --http 100.64.0.1:1 2>/dev/null; then no "ha accettato un indirizzo non loopback senza OAuth"; else ok "indirizzo non loopback senza OAuth rifiutato"; fi

echo "== Registrazione chiusa, frase obbligatoria, proxy, file espliciti"
refuses() { "$@" >/dev/null 2>&1 & local p=$!; sleep 1.5; if kill -0 "$p" 2>/dev/null; then kill "$p" 2>/dev/null; return 1; fi; return 0; }
PORT2=$((PORT + 1))
"$BIN" --db "$DB" --http "127.0.0.1:$PORT2" 2>"$DIR/server2.log" &
S2=$!
for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT2/.well-known/oauth-protected-resource" && break; sleep 0.1; done
expect "registrazione chiusa se non si passa --allow-register" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT2/register" -H 'Content-Type: application/json' -d "{\"client_name\":\"x\",\"redirect_uris\":[\"$REDIRECT\"]}")" 403
kill "$S2" 2>/dev/null || true
if refuses env -u WELLCRAFT_MCP_PASSPHRASE "$BIN" --db "$DB" --http "127.0.0.1:$((PORT + 2))"; then ok "senza frase d'accesso il server non parte"; else no "è partito senza frase d'accesso"; fi
if refuses "$BIN" --http "127.0.0.1:$((PORT + 3))"; then ok "--http senza --db esplicito rifiutato"; else no "--http ha usato l'archivio predefinito"; fi
if refuses env HOME="$DIR" "$BIN" tokens revoke-all; then ok "tokens revoke-all senza --db né --oauth-store rifiutato"; else no "tokens revoke-all ha agito sul file predefinito"; fi
env -u WELLCRAFT_MCP_PASSPHRASE "$BIN" --db "$DB" --http "127.0.0.1:$((PORT + 4))" --no-auth-local 2>"$DIR/server3.log" &
S3=$!
P3="http://127.0.0.1:$((PORT + 4))"
for _ in $(seq 1 50); do curl -s -o /dev/null -X POST "$P3/mcp" -H 'Content-Type: application/json' -d '{}' && break; sleep 0.1; done
expect "--no-auth-local: chiamata locale diretta → 200" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$P3/mcp" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"ping"}')" 200
expect "--no-auth-local: con X-Forwarded-For (proxy/Funnel) → 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$P3/mcp" -H 'Content-Type: application/json' -H 'X-Forwarded-For: 203.0.113.9' -d '{"jsonrpc":"2.0","id":1,"method":"ping"}')" 403
expect "--no-auth-local: con Tailscale-User-Login → 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$P3/mcp" -H 'Content-Type: application/json' -H 'Tailscale-User-Login: x@esempio.it' -d '{"jsonrpc":"2.0","id":1,"method":"ping"}')" 403
kill "$S3" 2>/dev/null || true

echo "== Segreti nei log"
if grep -q "$ACCESS\|$REFRESH\|$WELLCRAFT_MCP_PASSPHRASE\|$CODE" "$DIR/server.log"; then no "segreto nel log"; else ok "nessun token, codice o frase nel log del server"; fi
echo; echo "TUTTO VERDE"
