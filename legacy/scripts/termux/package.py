"""Build a deterministic, allowlisted service archive for the Android APK."""
import gzip
import hashlib
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile

root = Path(__file__).resolve().parents[2]
subprocess.run(["npm.cmd" if os.name == "nt" else "npm", "run", "build"], cwd=root, check=True)
assets = Path(sys.argv[1]).resolve()
assets.mkdir(parents=True, exist_ok=True)
# AGP expands assets with a .gz suffix when it merges assets.
archive = assets / "service.tgz"
commands = ("install", "start", "sync", "probe", "dependencies", "check", "login")
files = {}
for folder, pattern in [("src/shared", "*.ts"), ("src/memory", "*.ts"), ("src/sync", "*.ts"),
                        ("src/storage", "*.ts"), ("src/prompts", "*.ts"), ("dist/dashboard", "**/*"),
                        ("node_modules/zod", "**/*")]:
    for path in (root / folder).glob(pattern):
        if path.is_file():
            files[path.relative_to(root).as_posix()] = path
for file in ["soxin.example.json", "LICENSE", *["prompts/" + name + ".md" for name in
             ("identity","personality","conversation","memory","technical")],
             *["src/service/" + name + ".ts" for name in ("config","main","ownership","runtime","dashboard","migrate","sync","check-codex")],
             *["src/adapters/" + name + ".ts" for name in ("chat-images","codex","dashboard-chat")]]:
    files[file] = root / file
scripts = {f"scripts/termux/{name}.sh": (root / f"scripts/termux/{name}.sh").read_bytes().replace(b"\r\n", b"\n")
           for name in commands}
with archive.open("wb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as zipped, tarfile.open(fileobj=zipped, mode="w|") as tar:
    for name in sorted([*files, *scripts, "package.json"]):
        if name in scripts:
            content = scripts[name]
        else:
            content = files[name].read_bytes() if name in files else b'{"type":"module","private":true}'
        info = tarfile.TarInfo(name)
        info.size = len(content)
        tar.addfile(info, io.BytesIO(content))
(assets / "release").write_text(hashlib.sha256(archive.read_bytes()).hexdigest(), encoding="ascii")
for name, source in scripts.items():
    (assets / Path(name).name).write_bytes(source)
