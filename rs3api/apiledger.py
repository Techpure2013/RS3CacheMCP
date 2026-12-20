"""What has been tested of the client api, and what to test next. Nothing is ticked by hand.

Four boxes a function, each filled only by a result from the game:
  answer  a normal call and what came back
  refuse  what it does with a wrong argument
  limit   how much it takes before the client says no, or the amount it was fine at
  ways    the same job written two or more ways, with their costs

The order: drawing first, then use, the number of downloaded plugins that call it. Results come from data/client/facts.db
(the 09-19 run) and data/client/apicheck/*.txt, which --pull fills from the client's own plugin saves.

usage: python -m rs3api.apiledger [--pull] [--next N] [--class ui.Layer] [--json]
"""
import argparse
import collections
import glob
import json
import os
import re
import shutil
import sqlite3
import tempfile
import time
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
TYPINGS = ROOT / "data" / "api-typings"
FACTS = ROOT / "data" / "client" / "facts.db"
RUNS = Path(os.environ.get("RS3_APICHECK") or ROOT / "data" / "client" / "apicheck")
PLUGINS = Path.home() / "Downloads" / "modio-plugins"
SAVES = Path(os.environ.get("ProgramData", "C:/ProgramData")) / "Jagex" / "RuneScape-BETA" / "plugins" / "PluginData.db"
BOXES = ("answer", "refuse", "limit", "ways")
# typed, but nil in game
ABSENT = {"ui.Sprite#AlignTo", "ui.RadioGroup#SetEntries", "ui.RadioGroup#HasEntry"}
DEF =re.compile(r"^function ([\w.]+)([:.])(\w+)\(([^)]*)\)", re.M)
RETURNS = re.compile(r"^---@return \[? ?([\w.]+)[^\n]*\nfunction ([\w.]+[:.]\w+)\(", re.M)
CLASS = re.compile(r"^---@class ([\w.]+)(?: : ([\w.]+))?", re.M)
# what puts something on screen
DRAWS = re.compile(r"^(ui\.|Shape|Hint|Sprite|Overlay)")
# [apicheck] box | apis | what | result
LINE = re.compile(r"\[apicheck\] (answer|refuse|limit|ways) \| ([^|]+) \| ([^|]+) \| (.+)")


def functions():
    """Every function in the typings: its name as facts.db writes it."""
    out = {}
    for f in sorted(TYPINGS.glob("*.lua")):
        for owner, sep, name, args in DEF.findall(f.read_text(encoding="utf-8")):
            out[owner + ("#" if sep == ":" else ".") + name] = args
    return out


def makers():
    """Calls that hand back each class, a subclass's calls included."""
    text = "\n".join(f.read_text(encoding="utf-8") for f in sorted(TYPINGS.glob("*.lua")))
    parent = dict(CLASS.findall(text))
    out = collections.defaultdict(set)
    for cls, fn in RETURNS.findall(text):
        owner = re.split(r"[:.](?=\w+$)", fn)[0]
        cls = owner if fn.endswith(".new") else cls
        while cls:
            out[cls].add((fn if "." in fn and ":" not in fn else ":" + fn.split(":")[1]) + "(")
            cls = parent.get(cls)
    return out


def uses(names):
    """Plugins calling each name. A method needs its class in the plugin too, made there or named."""
    makes = makers()
    short = collections.defaultdict(list)
    for n in names:
        key = ":" + n.split("#")[1] + "(" if "#" in n else n + "("
        short[key].append(n)
    hits = collections.defaultdict(set)
    for plugin in (p for p in PLUGINS.glob("*") if (p / "plugin.json").exists()):
        text = []
        for path in glob.glob(str(plugin / "**" / "*.lua"), recursive=True):
            if os.sep + "test" not in path[len(str(plugin)):]:
                text.append(Path(path).read_text(encoding="utf-8", errors="replace"))
        text = "\n".join(text)
        found = {c + "(" for c in re.findall(r"(:\w+|[A-Za-z_][\w.]*\.\w+)[({]", text)}
        for key in found & short.keys():
            for n in short[key]:
                cls = n.split("#")[0]
                if "#" not in n or not makes[cls] or makes[cls] & found or cls + ":" in text:
                    hits[n].add(plugin.name)
    return {n: len(hits[n]) for n in names}


# "0.050 ms +-0.011 a change" and "garbage 0.1 KB"
TIMED = re.compile(r"(-?[\d.]+) ms \+-([\d.]+) (a change|a frame)")
UNDER = re.compile(r"under ([\d.]+) ms (a change|a frame)")
GARBAGE = re.compile(r"garbage ([\d.]+) KB")


def combine(results):
    """One reading from several runs: timings weighted by their error, garbage averaged."""
    if len(results) == 1:
        return results[0]
    timed = [(float(a), float(b)) for r in results for a, b, _ in TIMED.findall(r.split(", ")[0]) if float(b) > 0]
    kbs = [float(k) for r in results for k in GARBAGE.findall(r)]
    unders = [float(u) for r in results for u, _ in UNDER.findall(r.split(", ")[0])]
    unit = (TIMED.search(results[-1]) or UNDER.search(results[-1]))
    unit = unit.group(unit.lastindex) if unit else "a change"
    parts = []
    if timed:
        weights = [1 / e ** 2 for _, e in timed]
        mean = sum(v * w for (v, _), w in zip(timed, weights)) / sum(weights)
        parts.append("%.3g ms +-%.2g %s" % (mean, sum(weights) ** -0.5, unit))
    elif unders:
        parts.append("under %.3g ms %s" % (min(unders), unit))
    if kbs:
        parts.append("garbage %.1f KB" % (sum(kbs) / len(kbs)))
    return "%s, over %d runs" % (", ".join(parts) or results[-1], len(results))


def measured(names):
    got = {n: {} for n in names}
    if FACTS.exists():
        db = sqlite3.connect("file:%s?mode=ro" % FACTS.as_posix(), uri=True)
        for api, outcome, n in db.execute(
                "select api, outcome, count(*) from facts where kind in ('call', 'step') group by 1, 2"):
            api = api.split("(")[0]
            if api in got and outcome in ("returns", "throws", "crashed"):
                box = "answer" if outcome == "returns" else "refuse"
                got[api].setdefault(box, "%d %s" % (n, outcome))
    seen = collections.defaultdict(list)
    for path in sorted(RUNS.glob("*.txt")):
        lines = LINE.findall(path.read_text(encoding="utf-8"))
        ways = collections.Counter(what.split(":")[0] for box, _, what, _ in lines if box == "ways")
        for box, apis, what, result in lines:
            if box == "ways" and ways[what.split(":")[0]] < 2:
                continue
            for api in (a.strip() for a in apis.split(",")):
                if api not in got:
                    raise SystemExit("%s names %s, which the typings don't have" % (path.name, api))
            seen[box, apis, what.strip()].append(result.strip())
    for (box, apis, what), results in seen.items():
        for api in (a.strip() for a in apis.split(",")):
            got[api][box] = "%s: %s" % (what, combine(results) if box == "ways" else results[-1])
    return got


# a new name starts an empty store
PLUGIN = "API Check 2"


def pull():
    """The api-check plugin's saved results, off a copy of the client's saves."""
    with tempfile.TemporaryDirectory() as tmp:
        for f in SAVES.parent.glob(SAVES.name + "*"):
            if ".bak" not in f.name:
                shutil.copy(f, tmp)
        db = sqlite3.connect(os.path.join(tmp, SAVES.name))
        rows = dict(db.execute("select Key, Value from DataStore where PluginID = ?", (PLUGIN,)))
        db.close()
    rows = {k: (v.decode("utf-8", "replace") if isinstance(v, bytes) else str(v)).rstrip("\0") for k, v in rows.items()}
    # keys under the run, since run 8
    prefix = rows.get("run", "") + " "
    mine = {k[len(prefix):]: v for k, v in rows.items() if k.startswith(prefix)}
    if mine:
        rows = dict(mine, run=rows["run"])
    lines = ["[apicheck] " + rows[k] for k in sorted(rows) if re.match(r"result \d+$", k)]
    # by number since run 4
    died = ["step " + k.split()[1] for k in sorted(rows) if re.match(r"crashed \d+$", k)]
    died += [s for s in rows.get("crashed", "").split("|") if s]
    # "-" means idle
    if rows.get("running") not in (None, "", "-"):
        died.append(rows["running"] + " (still marked running)")
    lines += ["[apicheck] crash | " + step for step in died]
    done = sum(1 for k in rows if re.match(r"done \d+$", k)) or rows.get("done", "").count("|")
    print("%d results, %d steps done%s" % (len(lines), done, ", died in " + ", ".join(died) if died else ""))
    if lines:
        RUNS.mkdir(parents=True, exist_ok=True)
        run = rows.get("run", "?").split("/")[0]
        out = RUNS / ("run-%s-%s.txt" % (run, time.strftime("%Y%m%d")))
        old = out.read_text(encoding="utf-8").splitlines() if out.exists() else []
        # crash lines change as a run goes on
        old, new = [x for x in old if " crash | " not in x], [x for x in lines if " crash | " not in x]
        if old and old != new[:len(old)]:
            raise SystemExit("%s holds other results: raise RUN in note.lua for a new run" % out.name)
        out.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print("\n".join(lines))


def ledger():
    names = functions()
    use, got = uses(names), measured(names)
    rows = [{"api": n, "plugins": use[n], "done": got[n], "missing": [b for b in BOXES if b not in got[n]]} for n in names]
    rows.sort(key=lambda r: (not DRAWS.match(r["api"]), -r["plugins"], r["api"]))
    return rows


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--next", type=int, default=12)
    ap.add_argument("--class", dest="owner")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--pull", action="store_true")
    a = ap.parse_args()
    # client text can hold bytes cp1252 lacks
    sys.stdout.reconfigure(errors="replace")
    if a.pull:
        pull()
    rows = [r for r in ledger() if not a.owner or re.split(r"[#.](?=\w+$)", r["api"])[0] == a.owner]
    if a.json:
        print(json.dumps(rows))
        return
    used = [r for r in rows if r["plugins"]]
    print("%d functions, %d used by a real plugin" % (len(rows), len(used)))
    for label, group in (("all", rows), ("used", used)):
        print("  %-5s finished %d   %s" % (label, sum(not r["missing"] for r in group), "   ".join(
            "%s %d" % (b, sum(b not in r["missing"] for r in group)) for b in BOXES)))
    print("  absent in game, not counted: " + ", ".join(sorted(ABSENT)))
    print("\nnext, drawing first, most used first:")
    for r in [r for r in rows if r["missing"] and r["api"] not in ABSENT][:a.next]:
        print("  %-44s %2d plugins   needs %s" % (r["api"], r["plugins"], ", ".join(r["missing"])))


if __name__ == "__main__":
    main()
