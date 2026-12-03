#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

cd -- "$(dirname "${BASH_SOURCE[0]}")"
if [[ ! -f dist/dashboard/index.html ]]; then
  echo 'Run npm ci and npm run build before starting SoXin.' >&2
  exit 1
fi

port=$(node --env-file-if-exists=.env --input-type=module -e '
  import { loadConfig } from "./src/service/config.ts"
  console.log(loadConfig().dashboardPort)
')
url="http://127.0.0.1:$port"

ready() {
  curl --noproxy '*' --fail --silent --max-time 1 "$url/api/chat/conversations" >/dev/null
}

if ready; then
  termux-open-url "$url/#chat"
  exit
fi

(
  for ((attempt = 0; attempt < 40; attempt++)); do
    if ready; then
      termux-open-url "$url/#chat"
      exit
    fi
    sleep .25
  done
) &

exec npm start
