#!/bin/zsh
# Ricrea Resources/web/clawd/clawd.js dal codice di busy-clawd (MIT). Serve solo per aggiornarlo o cambiare scripts/clawd.
# Richiede git ed esbuild (brew install esbuild).
set -euo pipefail
cd "$(dirname "$0")/.."
COMMIT=bb701493bff6d98fbffce70341e242c0230228aa
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

git init -q "$WORK/busy-clawd"
git -C "$WORK/busy-clawd" fetch -q --depth 1 https://github.com/samyin999/busy-clawd "$COMMIT"
git -C "$WORK/busy-clawd" checkout -q FETCH_HEAD
# Le funzioni del guardaroba che busy-clawd tiene per sé.
echo 'export { ALL, alone, HEAD, photoOf, REST, setsFor, withLook, withThis }' >> "$WORK/busy-clawd/hooks/window.tsx"

mkdir -p Resources/web/clawd
esbuild scripts/clawd/clawd.ts --bundle --minify --format=iife --global-name=Clawd --target=es2022 --charset=utf8 \
  --alias:busy-clawd="$WORK/busy-clawd" --alias:claude-code=./scripts/clawd/claude-code.ts --tsconfig-raw='{}' \
  --banner:js="/* busy-clawd ${COMMIT:0:7}, https://github.com/samyin999/busy-clawd, MIT: vedi busy-clawd-LICENSE.txt */" \
  --outfile=Resources/web/clawd/clawd.js --log-level=warning
cp "$WORK/busy-clawd/LICENSE" Resources/web/clawd/busy-clawd-LICENSE.txt
ls -lh Resources/web/clawd
