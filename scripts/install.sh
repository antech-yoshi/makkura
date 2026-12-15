#!/bin/zsh
# 組み立てて /Applications に入れ、起動し直す
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

# 動いていれば終わらせる（まっくらの途中なら、モニターを点けてから終わる）
if pgrep -x Makkura >/dev/null; then
    pkill -TERM -x Makkura || true
    for _ in {1..150}; do
        pgrep -x Makkura >/dev/null || break
        sleep 0.2
    done
fi

rm -rf /Applications/Makkura.app
ditto build/Makkura.app /Applications/Makkura.app
open /Applications/Makkura.app
echo "入れました：/Applications/Makkura.app"
