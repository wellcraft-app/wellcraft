#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Xcode non eredita sempre il PATH della shell interattiva.
export PATH="$HOME/.cargo/bin:$PATH"
arch="${ARCHS:?}"
if [[ "$arch" == *" "* ]]; then
  echo "La prova compila una sola architettura alla volta: $arch" >&2
  exit 1
fi
case "${PLATFORM_NAME:?}" in
  macosx) target="${arch}-apple-darwin" ;;
  iphonesimulator)
    case "$arch" in
      arm64) target=aarch64-apple-ios-sim ;;
      x86_64) target=x86_64-apple-ios ;;
      *) echo "Architettura simulatore non supportata: $arch" >&2; exit 1 ;;
    esac ;;
  iphoneos) target=aarch64-apple-ios ;;
  *) echo "Piattaforma non supportata: $PLATFORM_NAME" >&2; exit 1 ;;
esac
# Xcode chiama arm64 l'architettura che Rust chiama aarch64.
[[ "$target" != arm64-apple-darwin ]] || target=aarch64-apple-darwin
if ! rustup target list --installed | /usr/bin/grep -qx "$target"; then
  echo "Manca il target Rust: eseguire rustup target add $target" >&2
  exit 1
fi
# Con CARGO_TARGET_DIR condiviso tra i worktree, due build di rami diversi
# scriverebbero la stessa libreria: il blocco tiene insieme compilazione e copia.
target_dir="${CARGO_TARGET_DIR:-core/target}"
lock="$target_dir/.wellcraft-build-lock"
mkdir -p "$target_dir"
until mkdir "$lock" 2>/dev/null; do sleep 1; done
trap 'rmdir "$lock"' EXIT
# WC_STORE=1: archivio App Store (testi dei consensi senza Salute). Le altre build non lo passano e restano uguali.
cargo build --manifest-path core/Cargo.toml --release --lib --target "$target" ${WC_STORE:+--features store}
mkdir -p "$BUILT_PRODUCTS_DIR/rust"
cp "$target_dir/$target/release/libwellcraft_core.a" "$BUILT_PRODUCTS_DIR/rust/"
# Desk porta con sé il server MCP locale: chi la scarica collega la propria IA senza compilare nulla (docs/mcp.md).
if [[ "$PLATFORM_NAME" == macosx && -n "${CONTENTS_FOLDER_PATH:-}" ]]; then
  cargo build --manifest-path core/Cargo.toml --release --bin wellcraft-mcp --target "$target"
  helpers="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
  mkdir -p "$helpers"
  cp "$target_dir/$target/release/wellcraft-mcp" "$helpers/"
  # Il programma interno si firma prima dell'app, con la stessa identità. Per la notarizzazione servirà --timestamp al posto di --timestamp=none.
  if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp=none --identifier "$PRODUCT_BUNDLE_IDENTIFIER.mcp" --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$helpers/wellcraft-mcp"
  fi
fi
