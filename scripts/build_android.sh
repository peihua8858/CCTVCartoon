#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_BIN="${FLUTTER_BIN:-flutter}"

export CCTV_KEYSTORE_PATH="${CCTV_KEYSTORE_PATH:-$ROOT/android/keystores/KeyStores}"
export CCTV_KEY_ALIAS="${CCTV_KEY_ALIAS:-testkey}"
export CCTV_KEYSTORE_PASSWORD="${CCTV_KEYSTORE_PASSWORD:-}"
export CCTV_KEY_PASSWORD="${CCTV_KEY_PASSWORD:-}"
if [[ -z "$CCTV_KEYSTORE_PASSWORD" ]]; then
  read -r -s -p "Keystore password: " CCTV_KEYSTORE_PASSWORD
  printf '\n'
  export CCTV_KEYSTORE_PASSWORD
fi
if [[ -z "$CCTV_KEY_PASSWORD" ]]; then
  read -r -s -p "Key password: " CCTV_KEY_PASSWORD
  printf '\n'
  export CCTV_KEY_PASSWORD
fi

cd "$ROOT"
"$FLUTTER_BIN" pub get
"$FLUTTER_BIN" build apk --release

APK="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
cp "$APK" "$ROOT/build/cctv-animation-release.apk"
printf '\nSigned APK: %s\n' "$ROOT/build/cctv-animation-release.apk"

APKSIGNER="${ANDROID_HOME:-$HOME/Library/Android/sdk}/build-tools/35.0.0/apksigner"
if [[ -x "$APKSIGNER" ]]; then
  "$APKSIGNER" verify --verbose --print-certs "$ROOT/build/cctv-animation-release.apk"
fi