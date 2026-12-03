#!/bin/bash
set -euo pipefail

cd -- "$(dirname "${BASH_SOURCE[0]}")"

mode="${1:-app}"
case "$mode" in
  app|discord) ;;
  *) printf 'Usage: %s [app|discord]\n' "$0" >&2; exit 2 ;;
esac

if ! command -v node >/dev/null || ! command -v npm >/dev/null; then
  echo 'SoXin requires Node.js 24.17 or later and npm on PATH.' >&2
  exit 1
fi

node -e 'const [major, minor] = process.versions.node.split(".").map(Number); if (major < 24 || (major === 24 && minor < 17)) { console.error("SoXin requires Node.js 24.17 or later."); process.exit(1) }'

if [[ ! -d node_modules/.bin ]] || ! cmp -s package.json node_modules/.soxin-package.json || ! cmp -s package-lock.json node_modules/.soxin-package-lock.json; then
  npm ci --include=dev
  cp package.json node_modules/.soxin-package.json
  cp package-lock.json node_modules/.soxin-package-lock.json
fi

if [[ "$mode" == discord ]]; then
  exec npm run discord
fi

npm run build
exec npm start
