#!/bin/bash
# Archivio per l'App Store. Lo lancia chi pubblica, con la firma di Apple.
#   scripts/archivio-app-store.sh             → build/WellCraft-Store.xcarchive: app completa, con Salute, Psiche e Apple Salute
#   scripts/archivio-app-store.sh --ridotta   → la riserva, se Apple rifiuta: niente Salute, niente HealthKit
# Professionisti e inviti non ci sono in nessuna delle due. Le build di sviluppo e la Desk non passano da qui.
set -euo pipefail
cd "$(dirname "$0")/.."
ridotta=
case "${1:-}" in '') ;; --ridotta) ridotta=1 ;; *) echo "Uso: $0 [--ridotta]" >&2; exit 2 ;; esac
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# Senza questo, nel programma restano i percorsi del Mac di chi compila, con il nome utente.
export RUSTFLAGS="--remap-path-prefix=$HOME/.cargo=cargo --remap-path-prefix=$PWD=wellcraft"
export CFLAGS="-ffile-prefix-map=$HOME/.cargo=cargo"
unset WC_CONNECTOR_HOST   # l'indirizzo del server di chi compila non va nell'app pubblica
mkdir -p build
cargo_opt=(); xcode_opt=()
if [ -n "$ridotta" ]; then
  export WC_STORE=1   # letto da scripts/build-rust-apple.sh: testi dei consensi senza «Salute»
  cargo_opt=(--features store)
  xcode_opt=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) WC_STORE' CODE_SIGN_ENTITLEMENTS=WellCraftStore.entitlements WC_STORE=1)
else
  unset WC_STORE
fi
cargo test --release --manifest-path core/Cargo.toml ${cargo_opt[@]+"${cargo_opt[@]}"} -- --test-threads=4 > build/test-store.log 2>&1 \
  || { tail -n 40 build/test-store.log; echo 'ERRORE: i test del nucleo falliscono.' >&2; exit 1; }
xcodebuild -project apple/WellCraft.xcodeproj -scheme WellCraft -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/WellCraft-Store.xcarchive \
  WC_CONNECTOR_HOST= ${xcode_opt[@]+"${xcode_opt[@]}"} \
  archive > build/archivio-store.log 2>&1 || { tail -n 40 build/archivio-store.log; exit 1; }
app=build/WellCraft-Store.xcarchive/Products/Applications/WellCraft.app
errore() { echo "ERRORE: $1" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist" 2>/dev/null; }
firma=$(codesign -d --entitlements - "$app" 2>/dev/null || true)
echo "Identificativo: $(plist CFBundleIdentifier)"
[ -z "$(plist WCConnectorHost)" ] || errore 'nell’archivio c’è l’indirizzo di un server.'
scripts/rilascio-desk.sh controlla "$app"   # nomi, indirizzi e percorsi di chi compila
if [ -z "$ridotta" ]; then
  [ -n "$(plist NSHealthShareUsageDescription)" ] && [ -n "$(plist NSHealthUpdateUsageDescription)" ] || errore 'mancano le frasi che spiegano l’uso di Apple Salute.'
  case "$firma" in *healthkit*) ;; *) errore 'manca la capacità HealthKit: va accesa per eu.wellcraft.app nel portale di Apple.' ;; esac
  echo 'Archivio pronto: app completa. Ora: Xcode › Organizer › Distribuisci.'
  exit 0
fi
if plist NSHealthShareUsageDescription >/dev/null || plist NSHealthUpdateUsageDescription >/dev/null; then errore 'nell’archivio ci sono ancora le stringhe NSHealth*.'; fi
for f in "$app"/*.lproj/Localizable.strings; do
  [ -f "$f" ] || continue
  if plutil -p "$f" | /usr/bin/grep -qE '^ *"(area\.(health|mind)|context\.area\.health|health\.|mind\.)'; then errore "in $f restano testi di Salute o Psiche."; fi
done
python3 scripts/togli-chiavi-salute.py --controlla "$app" || errore 'nell’archivio restano testi italiani di Salute o Psiche (scripts/chiavi-solo-salute.txt).'
python3 scripts/controlla-senza-salute.py "$app" || errore 'nel programma sono rimasti riquadri di Salute.'
case "$firma" in *healthkit*) errore 'nell’archivio c’è ancora l’entitlement HealthKit.' ;; esac
echo 'Archivio pronto: nessun HealthKit, nessuna stringa Salute. Ora: Xcode › Organizer › Distribuisci.'
