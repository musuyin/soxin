set -eu
umask 077
root="$HOME/.soxin"
release="$2"
mkdir -p "$root/releases" "$root/data"
stage=$(mktemp -d "$root/releases/.install-XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
unzip -p "$1" assets/service.tgz > "$stage/archive"
printf '%s  %s\n' "$release" "$stage/archive" | sha256sum -c -
tar -xzf "$stage/archive" -C "$stage"
rm "$stage/archive"
cd "$stage"
node --input-type=module -e "await import('node:sqlite'); await import('./src/service/runtime.ts')"
if [ ! -d "$root/releases/$release" ]; then mv "$stage" "$root/releases/$release"; fi
cd "$root/releases/$release"
mkdir -p "$root/prompts"
for file in prompts/*.md; do
  name=${file##*/}
  if [ ! -e "$root/prompts/$name" ]; then cp "$file" "$root/prompts/$name"; fi
done
if [ ! -e "$root/config.json" ]; then cp soxin.example.json "$root/config.json"; fi
printf '%s' "$3" > "$root/device-key.next"
mv "$root/device-key.next" "$root/device-key"
export SOXIN_CONFIG="$root/config.json"
if [ ! -e "$root/data/csv-enabled" ]; then node src/service/migrate.ts csv; fi
