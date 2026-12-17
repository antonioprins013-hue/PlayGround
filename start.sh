#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
BUILD_DIR="$PROJECT_DIR/dist"
PORT="${PORT:-3000}"

/usr/bin/time -p mkdir -p "$BUILD_DIR"
if [[ -f "$PROJECT_DIR/package.json" ]]; then
  if [[ -f "$PROJECT_DIR/package-lock.json" ]]; then
    /usr/bin/time -p npm ci --no-audit --no-fund
  else
    /usr/bin/time -p npm install --no-audit --no-fund
  fi
  if /usr/bin/time -p npm run build --if-present; then
    :
  else
    echo "Build failed." >&2
    exit 1
  fi
else
  for asset in index.html style.css game.js; do
    [[ -f "$PROJECT_DIR/$asset" ]] || { echo "Missing static asset: $asset" >&2; exit 1; }
    /usr/bin/time -p cp "$PROJECT_DIR/$asset" "$BUILD_DIR/$asset"
  done
fi
[[ -f "$BUILD_DIR/index.html" ]] || { echo "Build output has no index.html: $BUILD_DIR" >&2; exit 1; }

if [[ -n "${OPENCODE_WEB_DIR:-}" ]]; then
  /usr/bin/time -p mkdir -p "$OPENCODE_WEB_DIR"
  /usr/bin/time -p node -e 'const fs=require("node:fs");fs.writeFileSync(process.argv[1],JSON.stringify({project:process.argv[2],directory:process.argv[3]}))' \
    "$OPENCODE_WEB_DIR/deployment-output.json" "$PROJECT_DIR" "$BUILD_DIR"
fi

exec /usr/bin/time -p python3 -m http.server "$PORT" --directory "$BUILD_DIR" --bind 0.0.0.0
