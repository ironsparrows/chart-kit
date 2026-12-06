#!/usr/bin/env bash
# Rebuilds the vendored Vela bundle, notices and licences. Usage: Scripts/build-vela-bundle.sh [version]
set -euo pipefail

version="${1:-0.11.1}"
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$root/Scripts/vela-bundle"
resources="$root/Sources/ChartKit/Engine/Vela/Resources"

cd "$work"
if [ "$(node -p "require('./package.json').dependencies['@luxalgo/vela']")" = "$version" ]; then
  npm ci --ignore-scripts
else
  npm install --save-exact --ignore-scripts "@luxalgo/vela@$version"
fi

mkdir -p "$resources"
./node_modules/.bin/esbuild entry.js --bundle --minify --format=iife --global-name=Vela \
  --target=safari16 --legal-comments=none --log-level=warning \
  --metafile=meta.json --outfile="$resources/vela-bundle.min.js"

node check-licenses.mjs meta.json --out-dir "$root"
printf '%s\n' "$version" > "$resources/VERSION"
