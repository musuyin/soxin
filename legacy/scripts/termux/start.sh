set -eu
umask 077
root="$HOME/.soxin"
export SOXIN_PROMPT_DIR="$root/prompts"
export SOXIN_CONFIG="$root/config.json"
export SOXIN_RELEASE="$1"
export SOXIN_DEVICE_KEY="$(cat "$root/device-key")"
cd "$root/releases/$1"
healthy() {
  node --input-type=module -e "
    import {createHmac,randomUUID} from 'node:crypto';
    const n=randomUUID(); const r=await fetch('http://127.0.0.1:4321/api/health?n='+n,{signal:AbortSignal.timeout(1500)});
    const h=await r.json(); if(h.release!==process.env.SOXIN_RELEASE || h.proof!==createHmac('sha256',process.env.SOXIN_DEVICE_KEY).update(n+':'+h.release).digest('hex'))process.exit(1)
  " 2>/dev/null
}
if healthy; then exit 0; fi
if [ -f "$root/service.pid" ]; then
  pid=$(cat "$root/service.pid")
  case "$pid" in ''|*[!0-9]*) exit 2;; esac
  if kill -0 "$pid" 2>/dev/null; then
    case "$(readlink "/proc/$pid/cwd")" in "$root/releases/"*) ;; *) exit 3;; esac
    if tr '\0' '\n' < "/proc/$pid/cmdline" | grep -Fxq src/service/main.ts; then
      kill -TERM "$pid"
      for i in $(seq 1 300); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
      if kill -0 "$pid" 2>/dev/null; then exit 4; fi
    fi
  fi
fi
if curl -fsS --max-time 2 http://127.0.0.1:4321/api/health >/dev/null; then exit 5; fi
node src/service/main.ts >> "$root/service.log" 2>&1 </dev/null &
pid=$!
printf '%s' "$pid" > "$root/service.pid"
trap 'kill -TERM "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true' TERM INT HUP
for i in $(seq 1 30); do
  if healthy; then
    printf '%s' "$1" > "$root/active.tmp"
    mv "$root/active.tmp" "$root/active"
    # Keep the Termux foreground-service task alive while Node serves the WebView.
    wait "$pid"
    exit $?
  fi
  if ! kill -0 "$pid" 2>/dev/null; then wait "$pid"; exit 1; fi
  sleep 1
done
kill -TERM "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
exit 1
