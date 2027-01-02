#!/bin/bash
# Rilascio di WellCraft Desk. Non pubblica nulla: lascia i file pronti in build/rilascio/<versione>/.
#   scripts/rilascio-desk.sh da-main [1.1.0]         main è aggiornato: numero, prove obbligatorie, etichetta, poi «tutto»
#   scripts/rilascio-desk.sh carica 1.0.0             mette online: prima l'immagine, poi l'elenco. Solo chi pubblica, che scrive la password
#   scripts/rilascio-desk.sh tutto 1.0.0             dall'etichetta desk-v1.0.0 all'elenco degli aggiornamenti (lo lancia chi pubblica)
#   scripts/rilascio-desk.sh prova 1.0.0 <cartella>     firma vera e visto di Apple su una copia di prova: niente etichetta, niente chiave
#   scripts/rilascio-desk.sh controlla <app>            cerca nell'app nomi, indirizzi e percorsi di chi compila
#   scripts/rilascio-desk.sh compila 1.0.0 <cartella>   solo l'app con Sparkle dentro, senza firma
#   scripts/rilascio-desk.sh firma <app> <identità>     firma dall'interno verso l'esterno («-» = firma di prova)
# Variabili: IDENTITA (certificato Developer ID Application; senza, si usa l'unico che c'è nel Portachiavi), PROFILO (profilo di notarytool, predefinito wellcraft-notarizza),
# DERIVATI (cartella di compilazione da riusare, per risparmiare spazio), CONTO (nome della chiave degli aggiornamenti nel Portachiavi, predefinito wellcraft-desk).
# REPO_PUBBLICO (per esempio nome/wellcraft: «carica» allega l'immagine anche lì; senza, solo il sito), SFTP (dove si carica il sito).
# Password e chiavi private restano nel Portachiavi: qui non passano e non si stampano.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SPARKLE=2.11.1
SPARKLE_SHA=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
SITO=https://wellcraft.eu/desk
errore() { echo "ERRORE: $1" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null; }

# Sparkle, dalla pagina ufficiale dei rilasci: si usa solo se l'impronta è quella scritta qui sopra.
sparkle() {
  local dir="$PWD/build/sparkle-$SPARKLE" tar="build/Sparkle-$SPARKLE.tar.xz"
  if [[ ! -d "$dir" ]]; then
    mkdir -p build
    curl -fsSL -o "$tar" "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE/Sparkle-$SPARKLE.tar.xz"
    [[ "$(shasum -a 256 "$tar" | cut -d' ' -f1)" == "$SPARKLE_SHA" ]] || errore "l'impronta di Sparkle non corrisponde: non lo uso."
    mkdir "$dir.parziale" && tar -xf "$tar" -C "$dir.parziale" && mv "$dir.parziale" "$dir"
  fi
  echo "$dir"
}

# 1.2.3 → 10203. Sparkle confronta questo numero: deve solo crescere.
numero() {
  [[ "$1" =~ ^([0-9]+)\.([0-9]{1,2})\.([0-9]{1,2})$ ]] || errore "versione non valida: $1 (serve, per esempio, 1.0.0)"
  echo $((10#${BASH_REMATCH[1]} * 10000 + 10#${BASH_REMATCH[2]} * 100 + 10#${BASH_REMATCH[3]}))
}

# Le condizioni d'uso devono essere approvate: la bozza non esce, e l'app non esce senza. Anche il compilatore si ferma.
condizioni() {
  grep -q '^    static let draft = false$' mac/App/Terms.swift && ! grep -q '#error' mac/App/Terms.swift \
    || errore "le condizioni d'uso sono ancora una bozza (mac/App/Terms.swift): prima va approvato il testo."
}

compila() {
  local versione="$1" dest="$2" n s derivati app
  condizioni
  n="$(numero "$versione")"; s="$(sparkle)"; derivati="${DERIVATI:-$PWD/build/DerivedDataRilascio}"
  [[ "$(df -g . | awk 'NR==2 {print $4}')" -ge 4 ]] || errore "meno di 4 GB liberi."
  [[ ! -e "$dest/WellCraft Desk.app" ]] || errore "c'è già un'app in $dest."
  mkdir -p "$dest"
  # Senza questo, nel programma restano i percorsi del Mac di chi compila, con il nome utente.
  export RUSTFLAGS="--remap-path-prefix=$HOME/.cargo=cargo --remap-path-prefix=$PWD=wellcraft"
  export CFLAGS="-ffile-prefix-map=$HOME/.cargo=cargo"
  # Solo Mac con chip Apple. L'indirizzo del server di chi compila non va nell'app pubblica.
  xcodebuild -project mac/WellCraftMac.xcodeproj -scheme WellCraftMac -configuration Release -destination "platform=macOS,arch=arm64" \
    -derivedDataPath "$derivati" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO WC_CONNECTOR_HOST= \
    MARKETING_VERSION="$versione" CURRENT_PROJECT_VERSION="$n" DEPLOYMENT_POSTPROCESSING=YES STRIP_STYLE=non-global \
    FRAMEWORK_SEARCH_PATHS="\"$s\"" OTHER_LDFLAGS="-lwellcraft_core -framework Sparkle" LD_RUNPATH_SEARCH_PATHS="@executable_path/../Frameworks" \
    build > build/rilascio-desk.log 2>&1 || { grep -E "error:" build/rilascio-desk.log | sort -u | head -30; errore "compilazione non riuscita (build/rilascio-desk.log)."; }
  app="$dest/WellCraft Desk.app"
  ditto "$derivati/Build/Products/Release/WellCraft Desk.app" "$app"
  mkdir -p "$app/Contents/Frameworks"
  ditto "$s/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
  cp "$s/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
  [[ -x "$app/Contents/Helpers/wellcraft-mcp" ]] || errore "manca il server MCP dentro l'app."
  [[ "$(plist "$app" CFBundleVersion)" == "$n" ]] || errore "la versione dentro l'app non è $n."
}

# Ogni programma interno si firma prima di ciò che lo contiene. Niente --deep: Apple e Sparkle lo sconsigliano.
firma() {
  local app="$1" chi="$2" fw="$1/Contents/Frameworks/Sparkle.framework/Versions/B" id opz
  id="$(plist "$app" CFBundleIdentifier)"
  # Con la firma di prova niente runtime protetto: rifiuterebbe Sparkle, che non ha lo stesso team.
  if [[ "$chi" == "-" ]]; then opz=(--timestamp=none); else opz=(--options runtime --timestamp); fi
  f() { codesign --force "${opz[@]}" --sign "$chi" "$@"; }
  f "$fw/XPCServices/Installer.xpc"
  f --preserve-metadata=entitlements "$fw/XPCServices/Downloader.xpc"
  f "$fw/Autoupdate"
  f "$fw/Updater.app"
  f "$app/Contents/Frameworks/Sparkle.framework"
  f --identifier "$id.mcp" "$app/Contents/Helpers/wellcraft-mcp"
  # Il microfono per dettare: con il runtime protetto serve la voce negli entitlement.
  f --entitlements mac/WellCraftDesk.entitlements "$app"
  codesign --verify --deep --strict "$app"
}

# I testi compilati (.strings, .plist) possono essere in UTF-16, che «strings» non legge.
testi() {
  case "$1" in
    *.strings|*.plist) plutil -p "$1" 2>/dev/null || strings -a "$1" ;;
    *) strings -a "$1" ;;
  esac
}

# Ciò che non deve uscire: le stesse parole vietate nella copia pubblica del codice. Si fa prima di firmare.
# figure.bin sono i disegni, compressi: fra i suoi byte due sequenze casuali somigliano a codici interni. Si ignorano solo quelle due, scritte
# per intero, e solo finché il file è esattamente questo. Se cambia, il controllo torna intero e qualcuno deve riguardarlo.
FIGURE_SHA=0079969b897e6a1dcbc81b8f4dda5e7cd4ee91907dab6f2fff50de9961fb45d8

controlla() {
  local app="$1" f righe trovati note male=0 parole host
  [[ -d "$app" && "$app" == *.app ]] || errore "non è un'app: $app"
  # Nella copia pubblica del codice la lista non c'è: chi compila da lì non ha nulla da confrontare.
  [[ -f scripts/copia-pubblica.vietati ]] || { echo "Controllo dei dati di chi compila SALTATO: manca scripts/copia-pubblica.vietati." >&2; return 0; }
  parole="$(mktemp)"; grep -vE '^[[:space:]]*(#|$)' scripts/copia-pubblica.vietati > "$parole"
  while IFS= read -r -d '' f; do
    righe="$(testi "$f" | LC_ALL=C grep -oE -f "$parole" || true)"
    if [[ -n "$righe" && "${f##*/}" == figure.bin && "$(shasum -a 256 "$f" | cut -d' ' -f1)" == "$FIGURE_SHA" ]]; then
      note="$(grep -cxF -e 'D-36' -e 'P-65' <<< "$righe" || true)"; righe="$(grep -vxF -e 'D-36' -e 'P-65' <<< "$righe" || true)"
      echo "figure.bin: $note coincidenze note ignorate"
    fi
    trovati="$([[ -z "$righe" ]] || sort <<< "$righe" | uniq -c | tr -s ' ' | tr '\n' ';')"
    [[ -z "$trovati" ]] || { echo "  ${f#"$app"/}:$trovati" >&2; male=1; }
  done < <(find "$app" -type f -not -path '*/_CodeSignature/*' -print0)
  rm -f "$parole"
  # Su Mac il plist sta in Contents/, su iPhone nella radice.
  f="$app/Contents/Info.plist"; [[ -f "$f" ]] || f="$app/Info.plist"
  host="$(plutil -extract WCConnectorHost raw -o - "$f" 2>/dev/null)" || host=
  [[ -z "$host" ]] || { echo "  Info.plist: c'è l'indirizzo di un server" >&2; male=1; }
  ((male == 0)) || errore "l'app contiene dati di chi compila: non va distribuita."
  echo "Nessun dato di chi compila in $app."
}

# La lettura dei referti con l'IA esiste solo nella copia di prova: qui non deve esserci, nemmeno spenta.
senza_referti() {
  local app="$1" f
  while IFS= read -r -d '' f; do
    # Si contano le righe: con «-q» la catena si interrompe prima e sembrerebbe pulita.
    [[ "$(testi "$f" | LC_ALL=C grep -cE 'WC_REFERTI|labs\.read\.trial' || true)" == 0 ]] || errore "in ${f#"$app"/} c'è la lettura dei referti: non va distribuita."
  done < <(find "$app" -type f -not -path '*/_CodeSignature/*' -print0)
  echo "Nessuna lettura dei referti in $app."
}

# visto <file da inviare> <app o immagine a cui attaccare il visto> <nome dei resoconti>
visto() {
  local profilo="${PROFILO:-wellcraft-notarizza}" id stato
  xcrun notarytool submit "$1" --keychain-profile "$profilo" --wait --output-format json > "$3.json" || true
  id="$(plutil -extract id raw -o - "$3.json" 2>/dev/null)" || errore "invio ad Apple non riuscito ($3.json)."
  stato="$(plutil -extract status raw -o - "$3.json" 2>/dev/null || true)"
  # Il resoconto si legge anche quando va bene: può contenere avvisi.
  xcrun notarytool log "$id" --keychain-profile "$profilo" "$3-resoconto.json" > /dev/null || true
  [[ "$stato" == Accepted ]] || errore "Apple non ha dato il visto (stato: $stato). Motivi in $3-resoconto.json."
  xcrun stapler staple "$2"; xcrun stapler validate "$2"
}

# Come un rilascio, fino al visto sull'app, ma per provare: non si distribuisce.
prova() {
  local out="$2" app="$2/WellCraft Desk.app"
  identita
  xcrun notarytool history --keychain-profile "${PROFILO:-wellcraft-notarizza}" > /dev/null 2>&1 || errore "manca l'accesso per la notarizzazione."
  compila "$1" "$out"
  controlla "$app"; senza_referti "$app"
  firma "$app" "$IDENTITA"
  ditto -c -k --keepParent "$app" "$out/app.zip"
  visto "$out/app.zip" "$app" "$out/apple"
  spctl --assess --type execute --verbose "$app"
}

# Se nel Portachiavi c'è un solo certificato adatto, è quello. Con zero o più di uno si chiede di scriverlo.
identita() {
  local trovate
  if [[ -z "${IDENTITA:-}" ]]; then
    trovate="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)"
    [[ -n "$trovate" && "$trovate" != *$'\n'* ]] || errore "manca IDENTITA: il nome del certificato «Developer ID Application: …»."
    IDENTITA="$trovate"
  fi
  [[ "$IDENTITA" == "Developer ID Application:"* ]] || errore "serve un certificato Developer ID Application."
}

# Ciò che manca si scopre subito, non dopo mezz'ora di prove.
pronto() {
  condizioni
  identita
  [[ -z "$(git status --porcelain)" ]] || errore "ci sono modifiche non salvate in git."
  [[ -n "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' mac/Info.plist)" ]] || errore "manca la chiave pubblica degli aggiornamenti in mac/Info.plist."
  xcrun notarytool history --keychain-profile "${PROFILO:-wellcraft-notarizza}" > /dev/null 2>&1 || errore "manca l'accesso per la notarizzazione."
}

# Ultima versione etichettata, o niente.
ultima() { git tag --list 'desk-v*' | sed 's/^desk-v//' | grep -E '^[0-9]+\.[0-9]{1,2}\.[0-9]{1,2}$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true; }

# prossima <ultima> [scelta]: la scelta deve essere più alta; senza scelta cresce l'ultimo numero. La prima è 1.0.0.
prossima() {
  local u="$1" v="${2:-}"
  if [[ -z "$v" ]]; then
    if [[ -z "$u" ]]; then v=1.0.0; else v="${u%.*}.$((10#${u##*.} + 1))"; fi
  fi
  numero "$v" > /dev/null
  [[ -z "$u" || "$(numero "$v")" -gt "$(numero "$u")" ]] || errore "la versione $v non è più alta dell'ultima, $u."
  echo "$v"
}

# Nucleo, server MCP, casella e finestra vera. Al primo errore ci si ferma: niente etichetta, niente rilascio.
prove() {
  local d="${DERIVATI_PROVE:-$PWD/build/DerivedDataProve}"
  echo "Prove del nucleo e del server MCP…";  cargo test --release --locked --manifest-path core/Cargo.toml -- --skip search_stays_under_20_ms || errore "prove del nucleo non superate: niente rilascio."
  # Misura un tempo: insieme alle altre 500 prove misurerebbe loro. Da sola, con lo stesso limite.
  echo "Velocità della ricerca…";             cargo test --release --locked --manifest-path core/Cargo.toml --lib search_stays_under_20_ms || errore "ricerca degli alimenti troppo lenta: niente rilascio."
  echo "Prove della casella…";                cargo test --release --locked --manifest-path relay/Cargo.toml || errore "prove della casella non superate: niente rilascio."
  echo "Collaudo della Desk…";                scripts/build-mac-native.sh --derived "$d" || errore "la Desk non compila: niente rilascio."
  scripts/prova-desk.sh "$d/Build/Products/Debug/WellCraft Desk.app" || errore "collaudo della Desk non superato: niente rilascio."
}

da_main() {
  local v out
  git fetch --quiet --tags origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || errore "questa cartella non è sul main aggiornato: git switch --detach origin/main."
  pronto
  # Un rilascio interrotto si riprende con lo stesso numero, se il codice è lo stesso.
  v="$(git tag --points-at HEAD --list 'desk-v*' | sed 's/^desk-v//' | tail -1)"
  if [[ -n "$v" ]]; then
    [[ -z "${1:-}" || "$1" == "$v" ]] || errore "questo codice è già la versione $v."
    out="build/rilascio/$v"
    [[ ! -e "$out/pubblica/aggiornamenti.xml" ]] || errore "la versione $v di questo codice è già pronta in $out/pubblica."
    [[ ! -e "$out" ]] || mv "$out" "$out.interrotta-$(date +%Y%m%d-%H%M%S)"
  else
    v="$(prossima "$(ultima)" "${1:-}")"
  fi
  echo "Versione $v"
  prove
  # Le prove non devono aver cambiato il codice che si pubblica.
  [[ -z "$(git status --porcelain)" ]] || errore "le prove hanno cambiato dei file: niente rilascio."
  git rev-parse -q --verify "refs/tags/desk-v$v" > /dev/null || git tag "desk-v$v"
  tutto "$v"
}

# L'elenco annuncia la versione a tutte le app: va online solo quando l'immagine c'è davvero, intera.
carica() {
  local v="$1" dir="build/rilascio/$1/pubblica" dmg="WellCraft-Desk-$1.dmg" dove="${SFTP:-}" giu
  [[ -n "$dove" ]] || errore "manca SFTP: utente e server del sito."
  [[ -f "$dir/$dmg" && -f "$dir/aggiornamenti.xml" ]] || errore "manca la versione $v in $dir."
  xcrun stapler validate "$dir/$dmg" > /dev/null || errore "l'immagine non ha il visto di Apple."
  grep -q "$SITO/$dmg" "$dir/aggiornamenti.xml" || errore "l'elenco non parla di $dmg."
  sftp -o BatchMode=no -o StrictHostKeyChecking=accept-new -b - "$dove" <<S
cd www
-mkdir desk
cd desk
put "$dir/$dmg"
S
  giu="$(mktemp -d)/$dmg"
  curl -fsSL -o "$giu" "$SITO/$dmg" || errore "l'immagine non si scarica da $SITO/$dmg: elenco non caricato."
  cmp -s "$giu" "$dir/$dmg" || errore "l'immagine online è diversa da quella firmata: elenco non caricato."
  if [[ -n "${REPO_PUBBLICO:-}" ]]; then
    gh release view "desk-v$v" --repo "$REPO_PUBBLICO" > /dev/null 2>&1 || gh release create "desk-v$v" "$dir/$dmg" --repo "$REPO_PUBBLICO" --title "WellCraft Desk $v" --notes "Mac con chip Apple. SHA-256: $(shasum -a 256 "$dir/$dmg" | cut -d' ' -f1)" || errore "rilascio su GitHub non riuscito: elenco non caricato."
  fi
  sftp -o BatchMode=no -b - "$dove" <<S
cd www/desk
put "$dir/aggiornamenti.xml" aggiornamenti.nuovo.xml
-rm aggiornamenti.xml
rename aggiornamenti.nuovo.xml aggiornamenti.xml
S
  curl -fsSL "$SITO/aggiornamenti.xml" | cmp -s - "$dir/aggiornamenti.xml" || errore "l'elenco online è diverso da quello firmato: ricaricarlo."
  echo "La versione $v è online. Le app la trovano alla prossima apertura."
}

# Immagine con l'app e il collegamento ad Applicazioni. Il nome di un collegamento non segue la lingua del Mac: si usa quello
# inglese, il solito di queste immagini.
immagine() {
  local app="$1" dmg="$2" tmp
  tmp="$(mktemp -d)"
  ditto "$app" "$tmp/WellCraft Desk.app"; ln -s /Applications "$tmp/Applications"
  hdiutil create -quiet -fs APFS -format ULFO -volname "WellCraft Desk" -srcfolder "$tmp" "$dmg"
}

tutto() {
  local v="$1" out app dmg s id
  numero "$v" > /dev/null
  pronto
  [[ "$(git rev-parse -q --verify "refs/tags/desk-v$v^{commit}" || true)" == "$(git rev-parse HEAD)" ]] || errore "l'etichetta desk-v$v non c'è, o non è su questo commit."
  out="build/rilascio/$v"; [[ ! -e "$out" ]] || errore "$out esiste già."
  s="$(sparkle)"
  compila "$v" "$out/app"; app="$out/app/WellCraft Desk.app"
  id="$(plist "$app" CFBundleIdentifier)"; [[ "$id" != *.dev ]] || errore "l'identificativo è ancora $id: va deciso prima del primo rilascio."
  controlla "$app"; senza_referti "$app"
  firma "$app" "$IDENTITA"
  mkdir "$out/pubblica"; dmg="$out/pubblica/WellCraft-Desk-$v.dmg"
  # Due invii: così il visto di Apple è sia nell'app sia nell'immagine, e il primo avvio funziona anche senza rete.
  ditto -c -k --keepParent "$app" "$out/app.zip"
  visto "$out/app.zip" "$app" "$out/apple-app"
  immagine "$app" "$dmg"
  codesign --sign "$IDENTITA" --timestamp "$dmg"
  visto "$dmg" "$dmg" "$out/apple-immagine"
  spctl --assess --type execute --verbose "$app"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
  elenco "$out/pubblica" "$SITO/" --account "${CONTO:-wellcraft-desk}"
  (cd "$out/pubblica" && shasum -a 256 ./*.dmg)
  echo "Pronto in $out/pubblica. Si mette online con: scripts/rilascio-desk.sh carica $v"
}

# elenco <cartella> <indirizzo> <opzioni della chiave>: firma immagine ed elenco. Le note, se ci sono, stanno in docs/novita-desk/<versione>.md.
elenco() {
  local dir="$1" url="$2" d v; shift 2
  for d in "$dir"/*.dmg; do
    v="${d##*WellCraft-Desk-}"; v="${v%.dmg}"
    [[ ! -f "docs/novita-desk/$v.md" ]] || cp "docs/novita-desk/$v.md" "${d%.dmg}.md"
  done
  "$(sparkle)/bin/generate_appcast" "$@" --download-url-prefix "$url" --link https://wellcraft.eu --embed-release-notes --maximum-deltas 0 -o "$dir/aggiornamenti.xml" "$dir"
}

case "${1:-}" in
  da-main) [[ $# -le 2 ]] || errore "uso: $0 da-main [versione]"; da_main "${2:-}" ;;
  carica) [[ $# == 2 ]] || errore "uso: $0 carica <versione>"; carica "$2" ;;
  prossima) shift; prossima "$@" ;;
  tutto) [[ $# == 2 ]] || errore "uso: $0 tutto <versione>"; tutto "$2" ;;
  prova) [[ $# == 3 ]] || errore "uso: $0 prova <versione> <cartella>"; prova "$2" "$3" ;;
  controlla) [[ $# == 2 ]] || errore "uso: $0 controlla <app>"; controlla "$2"; senza_referti "$2" ;;
  compila) [[ $# == 3 ]] || errore "uso: $0 compila <versione> <cartella>"; compila "$2" "$3" ;;
  firma) [[ $# == 3 ]] || errore "uso: $0 firma <app> <identità>"; firma "$2" "$3" ;;
  immagine) immagine "$2" "$3" ;;
  elenco) shift; elenco "$@" ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac
