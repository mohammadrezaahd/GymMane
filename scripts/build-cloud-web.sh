#!/usr/bin/env bash
set -euo pipefail
# Use the same reviewed SDK as the Android release pipeline.
SDK=/tmp/coahos-flutter-3.41.9
if [ ! -x "$SDK/bin/flutter" ]; then
  git clone --depth 1 --branch 3.41.9 https://github.com/flutter/flutter.git "$SDK"
fi
export PATH="$SDK/bin:$PATH"
flutter --version
flutter config --enable-web
(cd cloud-mcp && bash scripts/build-engine.sh && node --test test/*.test.js)
flutter pub get
flutter build web --release --pwa-strategy=none --no-wasm-dry-run
mkdir -p build/web/cloud-assets
cp cloud-mcp/public/style.css build/web/cloud-assets/style.css
cp web/cloud-tools.html build/web/cloud-tools.html
cp web/cloud-tools.js build/web/cloud-assets/tools.js
