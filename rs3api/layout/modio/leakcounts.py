import glob, json, os, re, sys

D = sys.argv[1]
t = open(os.path.join(D, "leaks", "leaks.md"), encoding="utf-8").read()
rows = [l for l in t.splitlines() if l.startswith("| ") and not l.startswith("| plugin") and not l.startswith("| ---")]
name = lambda r: r.split(" | ")[0][2:]
keep = [name(r) for r in rows if "keeps old copies" in r]
nm = [name(r) for r in rows if "not measured" in r]
print(len(rows), "rows,", len(keep), "keep copies,", len(nm), "not measured")
sec = {m.group(1): m.group(2) for m in re.finditer(r"^### (\S+)\n((?:- .*\n?)*)", t, re.M)}
cb = [p for p in keep if "callback the client kept" in sec.get(p, "")]
st = [p for p in keep if "own Lua state" in sec.get(p, "") or "event handler" in sec.get(p, "")]
print("callback chains:", len(cb))
print("module state:", st)
print("neither:", [p for p in keep if p not in cb and p not in st])
pui = set()
for pj in glob.glob(os.path.join(D, "*", "plugin.json")):
    if re.search(r'"prettyui"\s*:', open(pj, encoding="utf-8-sig").read(), re.I):
        pui.add(os.path.basename(os.path.dirname(pj)))
print("keepers without a PrettyUI dependency:", [p for p in keep if p not in pui])
print("measured non-keepers using PrettyUI:", [name(r) for r in rows if name(r) in pui and name(r) not in keep and name(r) not in nm])
