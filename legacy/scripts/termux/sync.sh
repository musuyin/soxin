set -eu
root="$HOME/.soxin"
export SOXIN_CONFIG="$root/config.json"
cd "$root/releases/$(cat "$root/active")"
exec node src/service/sync.ts
