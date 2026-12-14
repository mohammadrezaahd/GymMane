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
cp cloud-mcp/public/index.html build/web/cloud-tools.html
cp cloud-mcp/public/app.js build/web/cloud-assets/tools.js
python3 - <<'PY'
from pathlib import Path
p=Path('build/web/cloud-tools.html')
s=p.read_text().replace('https://coahos-mcp.vercel.app/mcp','https://gymmane-preview.vercel.app/mcp').replace('href="/style.css"','href="/cloud-assets/style.css"').replace('src="/app.js"','src="/cloud-assets/tools.js"')
s=s.replace('<body><main','<body><main').replace('<section class="hero">','<p><a href="/account">Return to account</a> | <a href="/">Open training app</a></p><section class="hero">',1)
p.write_text(s)
p=Path('build/web/cloud-assets/tools.js')
s=p.read_text().replace('https://coahos-mcp.vercel.app/mcp','https://gymmane-preview.vercel.app/mcp')
s += '''
// The signed-in browser may manage its existing cloud account directly.
// Account deletion still requires the recovery key.
refresh().then(()=>status('Signed in to your cloud account.')).catch(()=>{});
'''
p.write_text(s)
PY
