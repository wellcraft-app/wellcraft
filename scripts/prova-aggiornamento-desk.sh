#!/bin/bash
# Prova l'aggiornamento di Desk su questo Mac: da una 1.0.0 finta a una 1.0.1, da un server su 127.0.0.1, con dati inventati.
# Uso: scripts/prova-aggiornamento-desk.sh <app di «rilascio-desk.sh compila»> <cartella delle chiavi> [cartella di lavoro]
#   La cartella delle chiavi contiene buona.privata, buona.pubblica, altra.privata, altra.pubblica (base64). Vanno bene i vettori
#   pubblici della RFC 8032 §7.1 (TEST 1 e TEST 2). Mai la chiave vera, mai nel repository.
# Isolamento: come prova-desk.sh, ma la rete arriva solo al server finto. L'installatore di Sparkle gira fuori dall'isolamento
# (lo avvia launchd, da qui «allow job-creation»): per questo la copia di prova ha un altro identificativo, si rifiuta di aprirsi senza --db e non si riapre da sola.
# Firma di prova («-»): controlli di Gatekeeper, notarizzazione e identità Developer ID NON sono provati qui.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; chiavi="$(cd "$2" && pwd -P)"
w="${3:-$(mktemp -d)}"; mkdir -p "$w"; w="$(cd "$w" && pwd -P)"
id=it.wellcraft.desk.prova-aggiornamento; porta=$((20000 + RANDOM % 20000)); url="http://localhost:$porta"
bene=0; male=0; server=; accettate=()   # vuoto: condizioni d'uso ancora da accettare
ok() { bene=$((bene + 1)); echo "OK  $1"; }
no() { male=$((male + 1)); echo "NO  $1"; }
se() { if eval "$2"; then ok "$1"; else no "$1"; fi; }
trap '[[ -z "$server" ]] || kill "$server" 2>/dev/null || true' EXIT
versione() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist"; }

# Copia di prova: altra versione, altro identificativo, server e chiave finti. Cambia l'Info.plist, quindi si rifirma.
variante() { # <versione> <numero> <cartella>
  mkdir -p "$3"; local app="$3/WellCraft Desk.app" p
  ditto --clone "$base" "$app"; p="$app/Contents/Info.plist"
  for c in "Set :CFBundleShortVersionString $1" "Set :CFBundleVersion $2" "Set :CFBundleIdentifier $id" "Set :SUFeedURL $url/aggiornamenti.xml" \
    "Set :SUPublicEDKey $(cat "$chiavi/buona.pubblica")" "Add :WCProvaAggiornamento bool true" \
    "Add :NSAppTransportSecurity dict" "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true"; do /usr/libexec/PlistBuddy -c "$c" "$p"; done
  scripts/rilascio-desk.sh firma "$app" - 2>/dev/null
}
pubblica() { # <cartella> <chiave>
  mkdir -p "$1"; cp -c "$w/WellCraft-Desk-1.0.1.dmg" "$1/"
  scripts/rilascio-desk.sh elenco "$1" "$url/" --ed-key-file "$chiavi/$2.privata" > "$1.log" 2>&1
}
accendi() { : > "$w/richieste.log"; python3 scripts/server-prova-aggiornamento.py "$porta" "$1" "$w/richieste.log" & server=$!; sleep 1; }
spegni() { [[ -z "$server" ]] || { kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; }; server=; }

# apri <caso> <attesa in secondi> <testo che chiude l'attesa> [argomenti]: apre la copia del caso, isolata, e poi la chiude come farebbe ⌘Q.
apri() {
  local d="$w/$1" attesa="$2" testo="$3" pid i; shift 3
  mkdir -p "$d/casa" "$d/dati"
  cat > "$d/p.sb" <<SB
(version 1)
(allow default)
(allow job-creation)
(deny network-outbound (remote ip))
(allow network-outbound (remote ip "localhost:$porta"))
(deny network-inbound (local ip))
(deny lsopen)
(deny file-read* file-write* (subpath "$HOME/Library/Application Support/WellCraft") (subpath "$HOME/Library/Application Support/WellCraftMac"))
(deny file-write* (subpath "$HOME/Library/Keychains") (subpath "$HOME/Library/Preferences"))
(deny user-preference-write)
(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.SecurityServer") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system")
  (global-name "com.apple.usernotifications.usernotificationservice"))
SB
  # «desk.welcome.done»: chi aggiorna ha già passato il primo avvio, che è un foglio aperto e quindi tiene fermo l'annuncio.
  : > "$d/uscita.log"
  TMPDIR="$d/casa/" CFFIXED_USER_HOME="$d/casa" sandbox-exec -f "$d/p.sb" "$d/app/WellCraft Desk.app/Contents/MacOS/WellCraftDesk" \
    --db "$d/dati/prova.sqlite" --no-motion -desk.welcome.done YES -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO ${accettate[@]+"${accettate[@]}"} "$@" > "$d/uscita.log" 2>&1 &
  pid=$!
  for ((i = 0; i < attesa * 2; i++)); do
    kill -0 "$pid" 2>/dev/null || break
    if grep -qE "$testo" "$d/uscita.log"; then break; fi
    sleep 0.5
  done
  sleep 2; kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
}
# L'installatore lavora dopo la chiusura: si aspetta la versione nuova per al massimo 40 secondi.
arriva() { local i; for ((i = 0; i < 80; i++)); do [[ "$(versione "$w/$1/app/WellCraft Desk.app" 2>/dev/null)" != 1.0.1 ]] || return 0; sleep 0.5; done; return 1; }
resta() { sleep 6; [[ "$(versione "$w/$1/app/WellCraft Desk.app")" == 1.0.0 ]] && codesign --verify --deep --strict "$w/$1/app/WellCraft Desk.app"; }
caso() { ditto --clone "$w/v0" "$w/$1/app"; }   # cloni APFS: undici copie dell'app non occupano spazio
conta() { sqlite3 "$w/$1/dati/prova.sqlite" "SELECT COUNT(*) FROM foods WHERE name = 'Pane inventato'"; }

echo "Lavoro in $w"
variante 1.0.0 10000 "$w/v0"; variante 1.0.1 10001 "$w/v1"
scripts/rilascio-desk.sh immagine "$w/v1/WellCraft Desk.app" "$w/WellCraft-Desk-1.0.1.dmg"
pubblica "$w/buono" buona; pubblica "$w/firma-sbagliata" altra
ditto --clone "$w/buono" "$w/immagine-alterata"
python3 - "$w/immagine-alterata/WellCraft-Desk-1.0.1.dmg" <<'P'
import sys
with open(sys.argv[1], "r+b") as f:
    f.seek(1_000_000); b = f.read(1); f.seek(1_000_000); f.write(bytes([b[0] ^ 1]))
P

echo "— La copia di prova senza archivio scelto a mano si chiude da sola"
"$w/v0/WellCraft Desk.app/Contents/MacOS/WellCraftDesk" > /dev/null 2>&1 && r=0 || r=$?
se "senza --db non si apre (uscita $r)" '[[ $r == 78 ]]'

echo "— Prima delle condizioni d'uso"
caso condizioni; accendi "$w/buono"; apri condizioni 12 "pronta|interrotto"
se "prima di accettarle non parte nessuna richiesta" 'grep -q "rimandato: condizioni" "$w/condizioni/uscita.log" && [[ ! -s "$w/richieste.log" ]]'
apri condizioni 20 "chiesto dalla persona" --controlla-ora
se "«Controlla aggiornamenti…» funziona anche prima" 'grep -q "^GET /aggiornamenti.xml" "$w/richieste.log"'
: > "$w/richieste.log"; apri condizioni 60 "annunciata 1.0.1" --accetta-condizioni
impronta="$(sed -n 's/^AGGIORNAMENTO condizioni accettate //p' "$w/condizioni/uscita.log")"
se "appena accettate parte una richiesta, una sola" '[[ -n "$impronta" && "$(grep -c "^GET /aggiornamenti.xml" "$w/richieste.log")" == 1 ]] && grep -q "pronta 1.0.1" "$w/condizioni/uscita.log"'
caso riaccettare; : > "$w/richieste.log"
vecchia='({version="1";fingerprint="02a20502d7dcecc4484d28038d4f59f896a0c2c269567c6c2a12e0e2562cf6f8";language="it";at="2026-12-28T00:00:00Z";})'
apri riaccettare 12 "pronta|interrotto" -desk.terms.accepted "$vecchia"
se "chi aveva accettato un testo diverso: nessuna richiesta prima di riaccettare" 'grep -q "rimandato: condizioni" "$w/riaccettare/uscita.log" && [[ ! -s "$w/richieste.log" ]]'
apri riaccettare 60 "annunciata 1.0.1" -desk.terms.accepted "$vecchia" --accetta-condizioni
se "appena riaccettate parte una richiesta, una sola" '[[ "$(grep -c "^GET /aggiornamenti.xml" "$w/richieste.log")" == 1 ]] && grep -q "pronta 1.0.1" "$w/riaccettare/uscita.log"'
spegni
accettate=(-desk.terms.accepted "({version=\"1\";fingerprint=\"$impronta\";language=\"it\";at=\"2026-12-30T00:00:00Z\";})")

echo "— Da 1.0.0 a 1.0.1 alla chiusura"
caso normale; accendi "$w/buono"; apri normale 60 "annunciata 1.0.1|interrotto"
cp "$w/richieste.log" "$w/richieste-normali.log"
se "scaricata e controllata in silenzio" 'grep -q "pronta 1.0.1" "$w/normale/uscita.log"'
se "la versione nuova viene annunciata" 'grep -q "annunciata 1.0.1" "$w/normale/uscita.log"'
se "installata dopo la chiusura" 'arriva normale'
se "la firma dell'app installata è intera" 'codesign --verify --deep --strict "$w/normale/app/WellCraft Desk.app"'
se "nella richiesta non ci sono parametri" '! grep -q "?" <(grep "^GET" "$w/richieste-normali.log")'
sqlite3 "$w/normale/dati/prova.sqlite" "INSERT INTO foods (name, kcal, protein, carbs, fat) VALUES ('Pane inventato', 250, 8, 50, 2)"
prima="$(ls "$w/normale/dati/Copie" | wc -l | tr -d ' ')"
apri normale 30 "controllo finito"
se "aprendo la versione nuova c'è una copia in più dell'archivio" '[[ "$(ls "$w/normale/dati/Copie" | wc -l | tr -d " ")" == $((prima + 1)) ]]'
copia="$(ls -t "$w/normale/dati/Copie/"*.sqlite | head -1)"
se "la copia è intera e contiene i dati" '[[ "$(sqlite3 "$copia" "PRAGMA quick_check; SELECT COUNT(*) FROM foods WHERE name = '"'Pane inventato'"'" | tr "\n" " ")" == "ok 1 " ]]'
se "i dati ci sono ancora" '[[ "$(conta normale)" == 1 ]]'
se "la copia la legge solo la persona" '[[ "$(stat -f %Lp "$copia")" == 600 ]]'
apri normale 30 "controllo finito"
se "riaprendo la stessa versione non si copia di nuovo" '[[ "$(ls "$w/normale/dati/Copie" | wc -l | tr -d " ")" == $((prima + 1)) ]]'

echo "— «Aggiorna e riapri»"
caso subito; apri subito 60 "interrotto|fermo" --aggiorna-subito
se "installata subito, senza aspettare la chiusura" 'arriva subito'

echo "— Allenamento in corso"
caso seduta; apri seduta 30 "pronta|interrotto" -SUEnableAutomaticChecks NO
sqlite3 "$w/seduta/dati/prova.sqlite" "INSERT INTO workouts (name, started_at) VALUES ('Seduta inventata', strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime'))"
: > "$w/richieste.log"; apri seduta 20 "pronta"
se "durante un allenamento non cerca e non installa" 'grep -q "rimandato" "$w/seduta/uscita.log" && [[ ! -s "$w/richieste.log" ]] && resta seduta'

echo "— Controllo spento"
caso spento; : > "$w/richieste.log"; apri spento 15 "pronta" -SUEnableAutomaticChecks NO
se "con il controllo spento non parte nessuna richiesta" '[[ ! -s "$w/richieste.log" ]]'
spegni

echo "— Firma sbagliata"
caso elenco-falso; accendi "$w/firma-sbagliata"; apri elenco-falso 45 "pronta|interrotto"; spegni
se "elenco firmato con un'altra chiave: rifiutato" '! grep -q "pronta" "$w/elenco-falso/uscita.log" && resta elenco-falso'
caso immagine-falsa; accendi "$w/immagine-alterata"; apri immagine-falsa 45 "pronta|interrotto"; spegni
se "immagine cambiata di un bit: rifiutata" 'grep -q "interrotto" "$w/immagine-falsa/uscita.log" && ! grep -q "pronta" "$w/immagine-falsa/uscita.log" && resta immagine-falsa'

echo "— Senza rete e a metà"
caso senza-rete; apri senza-rete 30 "pronta|interrotto"
se "senza rete l'app si apre e resta com'è" 'grep -q "interrotto" "$w/senza-rete/uscita.log" && [[ -s "$w/senza-rete/dati/prova.sqlite" ]] && resta senza-rete'
caso interrotto; touch "$w/buono/interrompi"; accendi "$w/buono"; apri interrotto 45 "pronta|interrotto"
se "scaricamento interrotto: niente di installato" '! grep -q "pronta" "$w/interrotto/uscita.log" && resta interrotto'
mv "$w/buono/interrompi" "$w/interrompi-tolto"; apri interrotto 60 "pronta|interrotto"; spegni
se "alla riapertura riparte e si installa" 'arriva interrotto'

echo "FINE: $bene riusciti, $male no. Registro delle richieste: $w/richieste-normali.log"
[[ $male == 0 ]]
