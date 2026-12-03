set -eu
if ! node --input-type=module -e "await import('node:sqlite'); if(!process.features.typescript)process.exit(1)" 2>/dev/null; then pkg install -y nodejs; fi
for dep in git codex unzip curl; do command -v "$dep" >/dev/null || pkg install -y "$dep"; done
node --input-type=module -e "await import('node:sqlite'); if(!process.features.typescript)process.exit(1)"
git --version
codex --version
