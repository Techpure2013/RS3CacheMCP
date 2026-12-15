"""Fetch mod.io plugin zips by curl, check md5, unpack each into its own folder."""
import hashlib, json, os, subprocess, sys, zipfile

ROOT = sys.argv[1]
# already in the beta client's plugins folder, unless --all
SKIP = set() if "--all" in sys.argv else {6397965, 6398181, 6398193, 6398478, 6398482, 6442936}

rows = json.load(open(os.path.join(ROOT, "manifest.json")))
zips = os.path.join(ROOT, "zips")
os.makedirs(zips, exist_ok=True)
for mid, slug, ver, size, md5, url in rows:
    if mid in SKIP:
        continue
    out = os.path.join(zips, slug + ".zip")
    if not (os.path.exists(out) and hashlib.md5(open(out, "rb").read()).hexdigest() == md5):
        subprocess.run(["curl", "-sSL", "--fail", "-o", out, url], check=True)
    got = hashlib.md5(open(out, "rb").read()).hexdigest()
    if got != md5:
        print(f"{slug}: md5 mismatch {got}")
        continue
    dest = os.path.realpath(os.path.join(ROOT, slug))
    os.makedirs(dest, exist_ok=True)
    with zipfile.ZipFile(out) as z:
        for name in z.namelist():
            target = os.path.realpath(os.path.join(dest, name))
            if not target.startswith(dest + os.sep) and target != dest:
                raise SystemExit(f"{slug}: unsafe path {name}")
        z.extractall(dest)
    print(f"{slug} {ver} {os.path.getsize(out)} bytes, {len(os.listdir(dest))} entries")
