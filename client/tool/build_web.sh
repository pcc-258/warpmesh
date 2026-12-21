#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
FLUTTER="${FLUTTER:-/Users/chencheng.peng/development/flutter_arm64/bin/flutter}"
"$FLUTTER" build web --release "$@"
# Do not ship Flutter's legacy service worker: stable asset names plus SW cache
# made deploys invisible until a hard refresh. Every load fetches fresh assets.
rm -f build/web/flutter_service_worker.js
python3 - <<'PY'
from pathlib import Path
p = Path('build/web/flutter_bootstrap.js')
s = p.read_text()
start = s.find('serviceWorkerSettings: {')
if start != -1:
    end = s.find('}', start)
    if end != -1:
        s = s[:start] + 'serviceWorkerSettings: null' + s[end + 1:]
        p.write_text(s)
PY
