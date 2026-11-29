#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_BIN="${FLUTTER_BIN:-flutter}"
GRADLE_BIN="${GRADLE_BIN:-gradle}"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-/d/Gradle}"
export ANDROID_HOME="${ANDROID_HOME:-/d/WorkSpace/android-sdk}"
export JAVA_HOME="${JAVA_HOME:-/c/Program Files/Java/jdk-17.0.8}"
export CCTV_KEYSTORE_PATH="$ROOT/android/keystores/KeyStores"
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
"$FLUTTER_BIN" pub get --offline
for platform in android-arm android-arm64 android-x64; do
  "$FLUTTER_BIN" assemble release_android_application \
    -dBuildMode=release \
    -dTargetPlatform="$platform" \
    -dTargetFile=lib/main.dart \
    -o "build/aot-release-$platform"
done

cd "$ROOT/android"
"$GRADLE_BIN" --offline --no-daemon --max-workers=2 \
  :app:assembleRelease -PflutterMode=release

APK="$ROOT/android/app/build/outputs/apk/release/app-release.apk"
APKSIGNER="${ANDROID_HOME}/build-tools/35.0.0/apksigner.bat"
"$APKSIGNER" verify --verbose --print-certs "$APK"
cp "$APK" "$ROOT/build/cctv-animation-release.apk"
printf '\nSigned APK: %s\n' "$ROOT/build/cctv-animation-release.apk"
