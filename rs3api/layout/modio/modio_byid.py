"""byid/<mod id> junctions: the downloads, else the beta client's installed copy."""
import _winapi, json, os, sys

ROOT = sys.argv[1]
INSTALLED = r"C:\ProgramData\Jagex\RuneScape-BETA\plugins"
byid = os.path.join(ROOT, "byid")
os.makedirs(byid, exist_ok=True)
for mid, slug, ver, *_ in json.load(open(os.path.join(ROOT, "manifest.json"))):
    link = os.path.join(byid, str(mid))
    src = os.path.join(ROOT, slug)
    where = "download"
    if not os.path.isdir(src):
        src, where = os.path.join(INSTALLED, str(mid)), "installed"
    if not os.path.exists(link):
        _winapi.CreateJunction(src, link)
    print(mid, slug, where)
