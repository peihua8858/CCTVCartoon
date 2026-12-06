#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# flutter build hap rewrites android/local.properties to the OHOS SDK; restore it so Android builds keep working.
LOCAL_PROPS="$ROOT/android/local.properties"
LOCAL_PROPS_BACKUP=""
if [[ -f "$LOCAL_PROPS" ]]; then
  LOCAL_PROPS_BACKUP="$(mktemp)"
  cp "$LOCAL_PROPS" "$LOCAL_PROPS_BACKUP"
  trap 'cp "$LOCAL_PROPS_BACKUP" "$LOCAL_PROPS" && rm -f "$LOCAL_PROPS_BACKUP"' EXIT
fi
MODE="${1:-debug}"
ARCH="${2:-arm64}"
if [[ "$MODE" != "debug" && "$MODE" != "release" ]]; then
  printf 'Usage: %s [debug|release] [arm64|x64|all]\n' "$0" >&2
  exit 2
fi
case "$ARCH" in
  arm64)
    TARGET_PLATFORM="ohos-arm64"
    ARTIFACT_SUFFIX=""
    ;;
  x64)
    TARGET_PLATFORM="ohos-x64"
    ARTIFACT_SUFFIX="-x64"
    ;;
  all)
    TARGET_PLATFORM="ohos-arm64,ohos-x64"
    ARTIFACT_SUFFIX="-multi"
    ;;
  *)
    printf 'Usage: %s [debug|release] [arm64|x64|all]\n' "$0" >&2
    exit 2
    ;;
esac
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter-OHOS SDK root}"
FLUTTER_ROOT="${FLUTTER_ROOT#\"}"
FLUTTER_ROOT="${FLUTTER_ROOT%\"}"
if command -v cygpath >/dev/null 2>&1; then
  FLUTTER_ROOT="$(cygpath -u "$FLUTTER_ROOT")"
fi
FLUTTER_BIN="${FLUTTER_OHOS_BIN:-$FLUTTER_ROOT/bin/flutter}"
FLUTTER_BIN="${FLUTTER_BIN#\"}"
FLUTTER_BIN="${FLUTTER_BIN%\"}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-${HOS_SDK_HOME:-/c/Program Files/Huawei/DevEco Studio/sdk}}"
DEVECO_SDK_HOME="${DEVECO_SDK_HOME#\"}"
DEVECO_SDK_HOME="${DEVECO_SDK_HOME%\"}"
if command -v cygpath >/dev/null 2>&1; then
  DEVECO_SDK_HOME="$(cygpath -u "$DEVECO_SDK_HOME")"
fi
export HOS_SDK_HOME="${HOS_SDK_HOME:-$DEVECO_SDK_HOME}"
HOS_SDK_HOME="${HOS_SDK_HOME#\"}"
HOS_SDK_HOME="${HOS_SDK_HOME%\"}"
if command -v cygpath >/dev/null 2>&1; then
  HOS_SDK_HOME="$(cygpath -u "$HOS_SDK_HOME")"
fi
export HOS_SDK_HOME

DEVECO_ROOT="$DEVECO_SDK_HOME"
if [[ -d "$DEVECO_ROOT/../tools/ohpm/bin" ]]; then
  DEVECO_ROOT="$(cd "$DEVECO_ROOT/.." && pwd)"
fi
# Hvigor's SignHap fails on ZIP64 HAPs under JDK 17; DevEco's JBR 21 handles them.
if [[ -x "$DEVECO_ROOT/jbr/bin/java.exe" ]]; then
  export JAVA_HOME="$(cygpath -w "$DEVECO_ROOT/jbr")"
  export PATH="$DEVECO_ROOT/jbr/bin:$PATH"
fi
export PATH="$FLUTTER_ROOT/bin:$DEVECO_ROOT/tools/ohpm/bin:$DEVECO_ROOT/tools/hvigor/bin:$DEVECO_ROOT/tools/node/bin:$PATH"
if command -v cygpath >/dev/null 2>&1; then
  OHPM_TOOL_DIR="$ROOT/build/ohos-tools"
  mkdir -p "$OHPM_TOOL_DIR"
  NODE_WIN="$(cygpath -w "$DEVECO_ROOT/tools/node/node.exe")"
  OHPM_CLI_WIN="$(cygpath -w "$DEVECO_ROOT/tools/ohpm/bin/pm-cli.js")"
  printf '@echo off\r\n"%s" "%s" %%*\r\n' "$NODE_WIN" "$OHPM_CLI_WIN" > "$OHPM_TOOL_DIR/ohpm.bat"
  export PATH="$OHPM_TOOL_DIR:$PATH"
fi

[[ -x "$FLUTTER_BIN" ]] || { printf 'Flutter executable not found: %s\n' "$FLUTTER_BIN" >&2; exit 1; }
if ! HAP_HELP="$("$FLUTTER_BIN" build hap --help 2>&1)" ||
   ! grep -Eq 'Usage: flutter build hap|^[[:space:]]+hap[[:space:]]' <<< "$HAP_HELP"; then
  printf 'This Flutter SDK does not support "build hap". FLUTTER_ROOT must point to Flutter-OHOS, not the standard Flutter SDK.\n' >&2
  exit 1
fi
if [[ ! -d "$DEVECO_SDK_HOME/openharmony" &&
      ! -d "$DEVECO_SDK_HOME/default/openharmony" ]]; then
  printf 'HarmonyOS SDK not found under DEVECO_SDK_HOME: %s\n' "$DEVECO_SDK_HOME" >&2
  exit 1
fi
HVIGOR_WRAPPER="$DEVECO_ROOT/tools/hvigor/bin/hvigorw.js"
[[ -f "$HVIGOR_WRAPPER" ]] || {
  printf 'Missing DevEco hvigor wrapper: %s\n' "$HVIGOR_WRAPPER" >&2
  exit 1
}
if command -v cygpath >/dev/null 2>&1; then
  HVIGOR_WRAPPER="$(cygpath -m "$HVIGOR_WRAPPER")"
fi
"$DEVECO_ROOT/tools/node/node.exe" -e '
  const fs = require("fs");
  const path = require("path");
  const crypto = require("crypto");
  const os = require("os");
  const target = process.argv[1];
  fs.writeFileSync(process.argv[2], `"use strict";\nrequire(${JSON.stringify(target)});\n`);
  process.chdir(process.argv[3]);
  const userHome = process.env.HVIGOR_USER_HOME;
  const hvigorHome = userHome && path.isAbsolute(userHome)
    ? userHome
    : path.join(os.homedir(), ".hvigor");
  const hash = crypto.createHash("MD5").update(process.cwd()).digest("hex");
  const workspace = path.join(hvigorHome, "project_caches", hash, "workspace");
  fs.mkdirSync(workspace, { recursive: true });
  fs.writeFileSync(path.join(workspace, "package.json"), JSON.stringify({ dependencies: {} }));
' "$HVIGOR_WRAPPER" "$ROOT/ohos/hvigor/hvigor-wrapper.js" "$ROOT/ohos"

cd "$ROOT"
"$FLUTTER_BIN" pub get
"$FLUTTER_BIN" build hap "--$MODE" --target-platform "$TARGET_PLATFORM"

if [[ "$MODE" == "debug" ]]; then
  SIGNED_HAP="$ROOT/build/hap/debug/entry-debug-signed.hap"
else
  SIGNED_HAP="$ROOT/build/hap/release/entry-release-signed.hap"
fi
UNSIGNED_HAP="$ROOT/ohos/entry/build/default/outputs/default/entry-default-unsigned.hap"
DEFAULT_SIGNED_HAP="$ROOT/ohos/entry/build/default/outputs/default/entry-default-signed.hap"
if [[ -f "$SIGNED_HAP" ]]; then
  HAP="$SIGNED_HAP"
  SIGNING_STATUS="signed"
elif [[ -f "$DEFAULT_SIGNED_HAP" ]]; then
  HAP="$DEFAULT_SIGNED_HAP"
  SIGNING_STATUS="signed"
elif [[ -f "$UNSIGNED_HAP" ]]; then
  HAP="$UNSIGNED_HAP"
  SIGNING_STATUS="unsigned"
else
  printf 'Build finished without a HAP artifact.\n' >&2
  exit 1
fi
OUTPUT_HAP="$ROOT/build/cctv-animation-$MODE$ARTIFACT_SUFFIX.hap"
cp "$HAP" "$OUTPUT_HAP"
printf '\nHAP (%s, %s): %s\n' "$SIGNING_STATUS" "$TARGET_PLATFORM" "$OUTPUT_HAP"
if [[ "$SIGNING_STATUS" == "unsigned" ]]; then
  printf 'Configure Signing Configs in DevEco Studio to produce an installable signed HAP.\n' >&2
fi
