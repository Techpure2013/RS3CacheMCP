"""Which quest step targets a var can hide, and who owns that var.

    python rs3api/layout/questtargets.py [--resmap PATH] [--out DIR] [checkout ...]

Runs questtargets.lua in each Quest Helper checkout (later ones win for the same class), then
resolves every loc and npc step against the cache's multis. A multi shows a child per the value of
one var; a step whose ids are all multi members is hidden at the values that show none of them.

Writes the resource map's data/questtargets.json (what its quest setup and targets command read)
and q2.json (the quest checks: hidden targets, vars owned outside the prerequisites, steps whose
loc is not in the cache map near the step's tile).
"""

import argparse
import json
import os
import sqlite3
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)
from limits import LUA  # noqa: E402
from rs3mcp import common, mapwalk  # noqa: E402

CHECKOUTS = [r"C:\Users\Techp\Desktop\Quest_Helper", r"C:\Users\Techp\Desktop\Quest_Helper-review-all"]
RESMAP = r"C:\Users\Techp\Desktop\Quest-Resource-Map\data\questtargets.json"
OUT = os.path.join(ROOT, "data", "regress", "q2")
QUESTS = os.path.join(ROOT, "rs3mcp", "quests.json")
INDEX = os.path.join(common.ROOT, "rs3-index.db")

TYPES = {"loc": "objects", "npc": "npcs"}
# morph slot showing nothing
NONE = {"objects": 32767, "npcs": 65535}
INT_MAX = 2147483647
# tiles from a loc step to its loc
NEAR = 10
# tiles from the quest start
START_NEAR = 4


def dump(checkout, scratch):
    out = os.path.join(scratch, "targets-%d.json" % abs(hash(checkout)))
    subprocess.run([LUA, os.path.join(HERE, "questtargets.lua"), out], cwd=checkout, check=True,
                   stdout=subprocess.DEVNULL)
    with open(out, encoding="utf-8") as handle:
        return json.load(handle)


class Cache:
    def __init__(self):
        self.db = sqlite3.connect("file:%s?mode=ro" % common.DB.replace(os.sep, "/"), uri=True)
        self.index = sqlite3.connect("file:%s?mode=ro" % INDEX.replace(os.sep, "/"), uri=True)
        self.configs, self.varbits, self.varps = {}, {}, {}

    def config(self, t, cid):
        key = (t, cid)
        if key not in self.configs:
            row = self.db.execute("select name, display, data from config where type=? and id=?",
                                  (t, cid)).fetchone()
            self.configs[key] = None if row is None else {
                "name": row[0], "display": row[1], "data": json.loads(row[2]) if row[2] else {}}
        return self.configs[key]

    def placed(self, ids):
        q = "select 1 from loc_section where loc_id in (%s) and placed > 0 limit 1" % ",".join("?" * len(ids))
        return bool(ids) and self.db.execute(q, sorted(ids)).fetchone() is not None

    def parents(self, t, cid):
        return [r[0] for r in self.index.execute(
            "select parent_id from morph_edge where type=? and child_id=?", (t, cid))]

    def var(self, raw):
        """Name, kind and top value of the var a morph's packed field names."""
        bit, varp = raw >> 16, raw & 0xFFFF
        if bit != 0xFFFF:
            vid = -(bit + 1)
            if vid not in self.varbits:
                row = self.db.execute("select name, mask, shift from varbit where id=?", (vid,)).fetchone()
                self.varbits[vid] = (row[0], (row[1] >> row[2]) if row[1] else INT_MAX) if row else (None, INT_MAX)
            name, top = self.varbits[vid]
            return {"name": name, "kind": "varbit", "id": vid, "top": top}
        if varp not in self.varps:
            row = self.db.execute("select name from config where type='VarPlayer' and id=?", (varp,)).fetchone()
            self.varps[varp] = row[0] if row else None
        return {"name": self.varps[varp], "kind": "varp", "id": varp, "top": INT_MAX}

    def morph(self, t, cid):
        """The var and the child per value; None when cid wears no other look."""
        c = self.config(t, cid)
        d = c["data"] if c else {}
        m = d.get("morphs") or d.get("morphsWide")
        if not m:
            return None
        wide = "morphsWide" in d
        return {"var": self.var(m["var"]), "ids": list(m.get("ids") or []),
                "atEnd": m.get("unk") if wide else m.get("fallback"),
                "pastEnd": m.get("fallback") if wide else None}


def ranges(values):
    out = []
    for v in sorted(values):
        if out and v == out[-1][1] + 1:
            out[-1][1] = v
        else:
            out.append([v, v])
    return out


def show_values(m, wanted, none):
    """The values whose child is in wanted, as ranges; past the end is one range up to the top."""
    n, top = len(m["ids"]), m["var"]["top"]
    vals = {v for v, ch in enumerate(m["ids"]) if v <= top and ch != none and ch in wanted}
    if n <= top and m["atEnd"] not in (None, none) and m["atEnd"] in wanted:
        vals.add(n)
    out = ranges(vals)
    if n + 1 <= top and m["pastEnd"] not in (None, none) and m["pastEnd"] in wanted:
        out.append([n + 1, top])
    return out


def children(m, none):
    kids = {ch for ch in m["ids"] if ch != none}
    kids |= {ch for ch in (m["atEnd"], m["pastEnd"]) if ch not in (None, none)}
    return kids


def covers_all(show, top):
    return len(show) == 1 and show[0] == [0, top]


def groups(cache, kind, ids):
    """One entry per multi the step's ids belong to, or None if one id always shows."""
    t, none = TYPES[kind], NONE[TYPES[kind]]
    named = set(ids)
    parents = {}
    for cid in ids:
        if cache.config(t, cid) is None:
            continue
        if cache.morph(t, cid):
            parents.setdefault(cid, set())
        ups = cache.parents(t, cid)
        for p in ups:
            parents.setdefault(p, set()).add(cid)
        if not cache.morph(t, cid) and not ups:
            return None
    out = []
    for p, kids in sorted(parents.items()):
        m = cache.morph(t, p)
        if m is None:
            continue
        # parent alone: any child
        wanted = (kids or children(m, none)) | ({p} & named)
        show = show_values(m, wanted, none)
        if covers_all(show, m["var"]["top"]):
            return None
        out.append({"parent": p, "var": m["var"]["name"], "kind": m["var"]["kind"], "show": show})
    return out or None


class Owners:
    """Which quest a var is named after: its master, its config name, or its master's stem."""

    def __init__(self, rows):
        self.rows = {r["questConfig"]: r for r in rows}
        self.masters = {r["var"]: r["questConfig"] for r in rows if r.get("var")}
        self.prefixes = []
        for r in rows:
            cfg, master = r["questConfig"], r.get("var")
            self.prefixes.append((cfg, cfg))
            # PLAGUE_CITY names its vars PLAGUECITY_
            if "_" in cfg and len(cfg) >= 7:
                self.prefixes.append((cfg.replace("_", ""), cfg))
            if master:
                stem = master.rsplit("_", 1)[0] if "_" in master else None
                shared = stem and any(o != master and self.family(o, stem) for o in self.masters)
                self.prefixes.append((master if shared or not stem else stem, cfg))
        self.prefixes.sort(key=lambda p: -len(p[0]))

    def tracked(self, cfg):
        """cfg, or its same-title twin that has the master var (QUEST_200_COA and Q200_COA)."""
        row = self.rows.get(cfg)
        if row is None or row.get("var"):
            return cfg
        twin = next((c for c, r in self.rows.items() if r.get("var") and r.get("title") == row.get("title")), None)
        return twin or cfg

    @staticmethod
    def family(name, prefix):
        return bool(prefix) and (name == prefix or name.startswith(prefix + "_"))

    def owner(self, var):
        if var in self.masters:
            return self.masters[var]
        for prefix, cfg in self.prefixes:
            if self.family(var, prefix):
                return cfg
        return None

    def chain(self, cfg):
        seen, todo = set(), [cfg]
        while todo:
            c = todo.pop()
            if c in seen:
                continue
            seen.add(c)
            todo += (self.rows.get(c) or {}).get("preReqQuests") or []
        seen.discard(cfg)
        return seen


GENERIC = {"QUEST", "MINIQUEST", "MQ", "TUTORIAL"}


def series(var, cfg, row):
    """A var under the quest's master stem, or sharing two leading words with its config or master."""
    master = (row or {}).get("var") or ""
    stem = master.rsplit("_", 1)[0] if "_" in master else ""
    if stem and stem not in GENERIC and Owners.family(var, stem):
        return True
    words = var.split("_")
    for name in (cfg, (row or {}).get("var") or ""):
        other = name.split("_")
        n = 0
        while n < min(len(words), len(other)) and words[n] == other[n]:
            n += 1
        if n >= 2:
            return True
    return False


def scope_of(var, cfg, owners):
    owner = owners.owner(var)
    mine = {cfg, owners.tracked(cfg)} if cfg else set()
    if var in owners.masters:
        return "progress", owner
    if owner in mine or any(series(var, c, owners.rows.get(c)) for c in mine):
        return "own", owner if owner in mine else None
    return ("quest" if owner else "world"), owner


def near_start(coord, row):
    for s in (row or {}).get("startCoords") or []:
        if coord and coord.get("level", 0) == s.get("level", 0) and \
                max(abs(coord["x"] - s["x"]), abs(coord["z"] - s["z"])) <= START_NEAR:
            return True
    return False


class Placements:
    """Locs the cache map places, by 3x3 block of map squares."""

    def __init__(self):
        self.grids = {}

    def near(self, coord, family):
        sx, sz, level = coord["x"] // 64, coord["z"] // 64, coord.get("level", 0)
        key = (sx, sz, level)
        if key not in self.grids:
            try:
                self.grids[key] = mapwalk.Grid(sx - 1, sz - 1, sx + 1, sz + 1, level)
            except Exception:  # squares the cache has no map for
                self.grids[key] = None
        g = self.grids[key]
        if g is None:
            return None
        best = None
        for lx, lz, lid, _shape, _rot in g.locs:
            if lid in family:
                d = max(abs(lx - coord["x"]), abs(lz - coord["z"]))
                best = d if best is None else min(best, d)
        return best


def family_of(cache, kind, ids):
    t = TYPES[kind]
    out = set(ids)
    for cid in ids:
        for p in cache.parents(t, cid):
            out.add(p)
        m = cache.morph(t, cid)
        if m:
            out |= children(m, NONE[t])
    return out


def build(dumps, cache, owners):
    classes = {}
    for d in dumps:
        for q in d["quests"]:
            classes[q["path"]] = q
    resmap, findings = {}, []
    placements = Placements()
    for path, q in sorted(classes.items()):
        cfg = q.get("config")
        tracked = owners.tracked(cfg) if cfg else None
        row = owners.rows.get(tracked)
        chain = (owners.chain(cfg) | owners.chain(tracked)) if cfg else set()
        title = (row or {}).get("title") or q.get("name")
        targets, seen = [], set()

        def finding(kind, step, text, **extra):
            findings.append(dict({"quest": title, "config": cfg, "path": path, "check": kind, "weight": "lead",
                                  "ids": step["ids"] if step else None,
                                  "at": step.get("coord") if step else None,
                                  "text": text}, **extra))

        for step in q["steps"]:
            t = TYPES[step["kind"]]
            missing = [i for i in step["ids"] if cache.config(t, i) is None]
            if missing:
                finding("unknown id", step, "%s ids %s are not in the cache" % (step["kind"], missing))
            key = (step["kind"], tuple(step["ids"]))
            gs = groups(cache, step["kind"], step["ids"])
            if gs and key not in seen:
                seen.add(key)
                first = cache.config(t, step["ids"][-1]) or {}
                name = first.get("display") or (first.get("data") or {}).get("name") or first.get("name")
                for g in gs:
                    g["scope"], g["owner"] = scope_of(g["var"] or "", cfg, owners)
                    if g["owner"] and g["owner"] in owners.rows:
                        g["ownerTitle"] = owners.rows[g["owner"]].get("title")
                    starter = step["kind"] == "npc" and near_start(step.get("coord"), row)
                    g["setup"] = bool(g["var"]) and g["var"] not in q["vars"] and (
                        g["scope"] == "quest" or (starter and g["scope"] in ("own", "world")))
                targets.append({"kind": step["kind"], "ids": step["ids"], "name": name,
                                "text": step.get("text"), "at": step.get("coord"), "vars": gs})
                for g in gs:
                    fresh = any(lo <= 0 <= hi for lo, hi in g["show"])
                    if g["scope"] == "quest" and g["owner"] not in chain and not fresh:
                        finding("needs another quest's var", step,
                                "%s shows only when %s is %s, a var of %s, which is not a requirement; "
                                "players without it rely on the server to set it"
                                % (name, g["var"], fmt(g["show"]), g.get("ownerTitle") or g["owner"]),
                                var=g["var"], owner=g["owner"])
                    elif g["scope"] == "world" and not fresh:
                        finding("hidden until a world var is set", step,
                                "%s shows only when %s is %s, a var no quest owns; playing the quest "
                                "may set it, a jumped stage will not"
                                % (name, g["var"], fmt(g["show"])), var=g["var"], weight="info")
            if step["kind"] == "loc" and step.get("coord") and not missing:
                fam = family_of(cache, "loc", step["ids"])
                d = placements.near(step["coord"], fam)
                if d is not None and d <= NEAR:
                    pass
                elif not cache.placed(fam):
                    finding("loc the server spawns", step,
                            "no loc of %s is in the cache map anywhere, so the server spawns it"
                            % step["ids"], weight="info")
                else:
                    finding("loc not near its tile", step,
                            "the cache map places %s, but %s; the id or the tile is off, or the "
                            "server spawns this copy" % (step["ids"], "none within three map squares"
                                                         if d is None else "nearest %d tiles away" % d))
        for v in q["vars"]:
            scope, owner = scope_of(v, cfg, owners)
            if scope in ("quest", "progress") and owner and owner not in (cfg, tracked) and owner not in chain:
                finding("reads another quest's var", None,
                        "the class reads %s, a var of %s, which is not a requirement"
                        % (v, (owners.rows.get(owner) or {}).get("title") or owner), var=v, owner=owner)
        clashes = settle(targets)
        for v in clashes:
            finding("targets want one var apart", None,
                    "steps need %s at values that never meet, so the setup leaves it alone" % v,
                    var=v, weight="info")
        if cfg and targets:
            resmap[cfg] = {"title": title, "targets": targets}
    return resmap, findings


def settle(targets):
    """The lowest value every setup group on a var shows; setup dropped where none does."""
    want = {}
    for t in targets:
        for g in t["vars"]:
            if g["setup"]:
                want.setdefault(g["var"], []).append(g)
    clashes = []
    for v, gs in sorted(want.items()):
        common_vals = None
        for g in gs:
            vals = set()
            for lo, hi in g["show"]:
                vals |= set(range(lo, min(hi, lo + 64) + 1))
            common_vals = vals if common_vals is None else common_vals & vals
        if not common_vals:
            for g in gs:
                g["setup"] = False
            clashes.append(v)
            continue
        for g in gs:
            g["value"] = min(common_vals)
    return clashes


def fmt(show):
    return ", ".join(str(lo) if lo == hi else "%d-%d" % (lo, hi) for lo, hi in show)


def show(out, quest):
    """One quest's findings, leads first; quest is a config name, title or class path."""
    with open(os.path.join(out, "q2.json"), encoding="utf-8") as handle:
        found = json.load(handle)
    q = quest.lower()
    mine = [f for f in found if q in ((f["config"] or "").lower(), (f["quest"] or "").lower())
            or q in f["path"].lower()]
    mine.sort(key=lambda f: (f["weight"] != "lead", f["check"]))
    for f in mine:
        at = f.get("at") or {}
        tile = " at %d,%d,%d" % (at["x"], at["z"], at.get("level", 0)) if at else ""
        print("%-4s %-30s%s: %s" % (f["weight"], f["check"], tile, f["text"]))
    print("%d finding(s) for %s" % (len(mine), quest))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("checkouts", nargs="*", default=[c for c in CHECKOUTS if os.path.isdir(c)])
    ap.add_argument("--resmap", default=RESMAP)
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--show", metavar="QUEST", help="print one quest's findings from the last build")
    a = ap.parse_args()
    if a.show:
        return show(a.out, a.show)
    os.makedirs(a.out, exist_ok=True)
    dumps = [dump(c, a.out) for c in a.checkouts]
    with open(QUESTS, encoding="utf-8") as handle:
        owners = Owners(json.load(handle)["rows"])
    resmap, findings = build(dumps, Cache(), owners)
    with open(a.resmap, "w", encoding="utf-8", newline="") as handle:
        json.dump({"quests": resmap}, handle, separators=(",", ":"), sort_keys=True)
    with open(os.path.join(a.out, "q2.json"), "w", encoding="utf-8", newline="") as handle:
        json.dump(findings, handle, indent=1)
    counts = {}
    for f in findings:
        counts[f["check"]] = counts.get(f["check"], 0) + 1
    print("%d quests with hideable targets -> %s" % (len(resmap), a.resmap))
    for k, n in sorted(counts.items()):
        print("  %-28s %d" % (k, n))


if __name__ == "__main__":
    main()
