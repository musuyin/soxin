set -eu
root="$HOME/.soxin"
export SOXIN_PROMPT_DIR="$root/prompts"
export SOXIN_CONFIG="$root/config.json"
cd "$root/releases/$(cat "$root/active")"
exec node src/service/check-codex.ts
