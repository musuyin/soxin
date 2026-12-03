"""Check the APK's pinned service and Dashboard before distribution."""
import hashlib
import io
from pathlib import PurePosixPath
import sys
import tarfile
import zipfile

with zipfile.ZipFile(sys.argv[1]) as apk:
    required_assets = {"service.tgz", "release", "install.sh", "start.sh", "sync.sh",
                       "probe.sh", "dependencies.sh", "check.sh", "login.sh"}
    missing = {"assets/" + name for name in required_assets} - set(apk.namelist())
    if missing:
        raise ValueError("Missing APK assets: " + ", ".join(sorted(missing)))
    if "assets/service.tar" in apk.namelist():
        raise ValueError("Unexpected expanded service archive")
    commands = {name: apk.read("assets/" + name) for name in required_assets if name.endswith(".sh")}
    payload = apk.read("assets/service.tgz")
    if hashlib.sha256(payload).hexdigest() != apk.read("assets/release").decode().strip():
        raise ValueError("Service digest mismatch")
with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as archive:
    for name, source in commands.items():
        if archive.extractfile("scripts/termux/" + name).read() != source:
            raise ValueError("Command differs from the pinned service release: " + name)
    names = set(archive.getnames())
    for name in names:
        path = PurePosixPath(name)
        if path.is_absolute() or ".." in path.parts or any(part.startswith(".env") for part in path.parts):
            raise ValueError("Unexpected private or absolute path")
        if "discord" in name.lower() or name.endswith((".sqlite", ".local.json", ".db")):
            raise ValueError("Unexpected service payload file")
        if name.startswith("node_modules/") and not name.startswith("node_modules/zod/"):
            raise ValueError("Unexpected runtime dependency")
    if not {"src/service/main.ts", "src/service/sync.ts", "dist/dashboard/index.html",
            "node_modules/zod/package.json", "prompts/identity.md"} <= names:
        raise ValueError("Incomplete service archive")
print("Verified APK service digest, Dashboard and runtime dependency allowlist.")
