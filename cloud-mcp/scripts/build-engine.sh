#!/usr/bin/env bash
set -euo pipefail
mkdir -p runtime
if command -v dart >/dev/null 2>&1 && dart --version 2>&1 | grep -q '3\.11\.5'; then
  DART="$(command -v dart)"
else
  SDK_DIR="$(mktemp -d)"
  trap 'rm -rf "$SDK_DIR"' EXIT
  BASE=https://storage.googleapis.com/dart-archive/channels/stable/release/3.11.5/sdk
  curl -fsSL --retry 2 "$BASE/dartsdk-linux-x64-release.zip" -o "$SDK_DIR/sdk.zip"
  curl -fsSL --retry 2 "$BASE/dartsdk-linux-x64-release.zip.sha256sum" -o "$SDK_DIR/checksum"
  HASH="$(awk '{print $1;exit}' "$SDK_DIR/checksum")"
  [[ "$HASH" =~ ^[0-9a-f]{64}$ ]]
  printf '%s  %s\n' "$HASH" "$SDK_DIR/sdk.zip" | sha256sum -c -
  unzip -q "$SDK_DIR/sdk.zip" -d "$SDK_DIR"
  DART="$SDK_DIR/dart-sdk/bin/dart"
fi
"$DART" --version
"$DART" compile exe engine/bridge.dart -o runtime/training-engine
chmod 755 runtime/training-engine
runtime/training-engine tools > runtime/tools.json
node -e 'const t=require("./runtime/tools.json");if(t.length!==27)throw Error("Native tool catalog mismatch");console.log("Native tools:",t.length)'
