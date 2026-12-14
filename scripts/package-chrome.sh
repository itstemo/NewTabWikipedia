#!/bin/bash
# Write a fresh archive so removed files never survive from an older build.
set -euo pipefail
cd "$(dirname "$0")/.."
npm test
mkdir -p dist
out="$PWD/dist"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd apps/chrome-extension
version=$(node -p 'require("./manifest.json").version')
for file in *.js; do
  if [[ "$file" != *.test.js ]]; then node --check "$file"; fi
done
# Include runtime scripts at the root, excluding tests and development docs.
zip -Xq "$work/extension.zip" manifest.json newtab.html newtab.css *.js \
  _locales/*/messages.json fonts/*.woff2 fonts/*-OFL.txt icons/*.png -x '*.test.js'
unzip -tq "$work/extension.zip"
mv "$work/extension.zip" "$out/curiosaria-$version.zip"
echo "$out/curiosaria-$version.zip"
