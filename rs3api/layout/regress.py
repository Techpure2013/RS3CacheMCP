"""Regression check for the test client: fixed runs whose results must not move unless we mean them to.

    python -I regress.py --save      run everything, keep the results as the baseline
    python -I regress.py             run everything, compare with the baseline
    python -I regress.py vectors qh  only these runs

Runs are bounded by click limits, rounds and reloads, never by CPU time, so the same code does the same work
on a busy machine. Exact fields: error set, failure verdicts, phase list, walked vars, held-callback sites.
Counted fields allow a little drift: coverage per file, handler calls, held counts.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE.parent.parent / "data"
# repeatable Lua build (luatools/build-det)
sys.path.insert(0, str(Path(__file__).resolve().parent))
from limits import LUA_DET as LUA  # noqa: E402
BASELINE = DATA / "regress" / "baseline.json"
BYID = r"C:\Users\Techp\Downloads\modio-plugins\byid"

# plugin runs: every phase, bounded by counts, no per-line call counts
LIGHT = {"RS3_DEV_PLUGINS": BYID, "RS3_SIM_REACH": "1", "RS3_SIM_TRACE_CALLS": "0", "RS3_SIM_CLICK_CAP": "250",
         "RS3_SIM_CLICK_ROUNDS": "2", "RS3_SIM_DEP_RELOADS": "1", "RS3_SIM_RELOAD_CLICKS": "60"}
# name -> plugin dir, reloads, seconds, extra env
RUNS = {
    "questwalk": (HERE / "client_fixtures" / "questwalk", 0, 1, {"RS3_SIM_KILL_EVERY": "0"}),
    "scrolllist": (HERE / "client_fixtures" / "scrolllist", 0, 1, {"RS3_SIM_KILL_EVERY": "0"}),
    "vectors": (HERE / "client_fixtures" / "vectors", 0, 1, {"RS3_SIM_KILL_EVERY": "0", "RS3_SIM_CLICK_ROUNDS": "0"}),
    "standin": (HERE / "client_fixtures" / "standin", 1, 1, {"RS3_SIM_KILL_EVERY": "0"}),
    "drop-log": (DATA / "regress" / "drop-log", 1, 2, dict(LIGHT, **{
        "RS3_SIM_SEED": str(DATA / "sim-seed" / "drop-log.lua"), "RS3_SIM_PLAYER": "regress-drop-log"})),
    "qh": (DATA / "regress" / "qh", 1, 2, dict(LIGHT, **{"RS3_SIM_NOFAULTS": "1", "RS3_SIM_PLAYER": "regress-qh"})),
}
# counted fields: allowed drift as a share
DRIFT = 0.05


def norm_msg(text, root):
    text = text.replace("\\", "/").replace(root, "")
    text = re.sub(r"0x[0-9a-f]+", "ADDR", text)
    return re.sub(r"\d+", "N", text)[:160]


def rel(path, root):
    path = (path or "").replace("\\", "/")
    return path[len(root):] if path.startswith(root) else path.rsplit("/", 1)[-1]


def flags_for(name, root):
    """Statement flags for a pinned plugin, built once; a line hook instead would cost about 400x."""
    out = DATA / "regress" / "flags" / name
    if not (out / "map.lua").exists():
        subprocess.run([sys.executable, "-I", "probes.py", root, str(out)], cwd=HERE, check=True,
                       capture_output=True, timeout=600)
    return out / "map.lua"


def run_one(name, tmp):
    plugin, reloads, secs, extra = RUNS[name]
    root = str(plugin).replace("\\", "/") + "/"
    findings, lines = Path(tmp) / (name + ".json"), Path(tmp) / (name + ".lines")
    env = dict(os.environ, RS3_SIM_FINDINGS=str(findings), RS3_SIM_COVERAGE=str(lines), **extra)
    if "data" in Path(plugin).parts:
        env["RS3_SIM_PROBES"] = str(flags_for(name, root))
    env.pop("RS3_SIM_BUDGET_S", None)
    start = time.time()
    try:
        out = subprocess.run([LUA, "plugin_sim.lua", root, str(reloads), str(secs)], cwd=HERE, env=env,
                             capture_output=True, text=True, errors="replace", timeout=900)
    except subprocess.TimeoutExpired:
        return {"failed": "over 900 s"}, time.time() - start
    took = time.time() - start
    if out.returncode != 0 or not findings.exists():
        return {"failed": "exit %d: %s" % (out.returncode, (out.stderr or out.stdout)[-400:])}, took
    t = json.loads(findings.read_text(encoding="utf-8"))
    res = {
        "errors": sorted({norm_msg(e.get("message") or "", root) for e in t.get("errors") or []}),
        "faults": {f["name"]: [c[1] if isinstance(c, list) else c.get("2", "skip") for c in f.get("checks") or []]
                   for f in t.get("faults") or []},
        "phases": [lap["label"] for lap in t.get("laps") or []],
        "walked": sorted({w["var"] for w in t.get("walks") or []}),
        "kept_sites": sorted({"%s:%s %s" % (rel(k["path"], root), k["line"], k["hook"]) for k in t.get("kept") or []
                              if (k.get("path") or "").replace("\\", "/").startswith(root)}),
        "kept_n": sum(k["n"] for k in t.get("kept") or []),
        "handlers": {re.sub(r":\d+", "", h["key"]): h["calls"] for h in t.get("handlers") or []},
        "coverage": {},
    }
    if lines.exists():
        for row in lines.read_text(encoding="utf-8").splitlines():
            src, _, nums = row.partition("\t")
            if src.lstrip("@").replace("\\", "/").startswith(root):
                res["coverage"][rel(src.lstrip("@"), root)] = len([n for n in nums.split(",") if n])
    return res, took


def drift(a, b):
    return abs(a - b) > max(2, DRIFT * max(abs(a), abs(b)))


def compare(name, base, now):
    """Differences worth a look, as lines."""
    if "failed" in now:
        return ["run failed: " + now["failed"]]
    if "failed" in base:
        return ["baseline run had failed; now it runs"]
    out = []
    for key in ("errors", "phases", "walked", "kept_sites"):
        if base.get(key) != now.get(key):
            gone = [x for x in base.get(key) or [] if x not in (now.get(key) or [])]
            new = [x for x in now.get(key) or [] if x not in (base.get(key) or [])]
            out.append("%s changed: %s%s" % (key, ("gone " + "; ".join(map(str, gone[:4]))) if gone else "",
                                             (" new " + "; ".join(map(str, new[:4]))) if new else ""))
    if base.get("faults") != now.get("faults"):
        for f in sorted(set(base.get("faults", {})) | set(now.get("faults", {}))):
            if base["faults"].get(f) != now["faults"].get(f):
                out.append("failure check moved: %s %s -> %s" % (f, base["faults"].get(f), now["faults"].get(f)))
    if drift(base.get("kept_n", 0), now.get("kept_n", 0)):
        out.append("held callbacks %d -> %d" % (base.get("kept_n", 0), now.get("kept_n", 0)))
    for field in ("handlers", "coverage"):
        b, n = base.get(field, {}), now.get(field, {})
        moved = [(k, b.get(k, 0), n.get(k, 0)) for k in sorted(set(b) | set(n)) if drift(b.get(k, 0), n.get(k, 0))]
        for k, x, y in moved[:6]:
            out.append("%s %s: %d -> %d" % (field, k, x, y))
        if len(moved) > 6:
            out.append("%s: %d more moved" % (field, len(moved) - 6))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("runs", nargs="*")
    ap.add_argument("--save", action="store_true")
    a = ap.parse_args()
    names = a.runs or list(RUNS)
    base = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    results, bad = dict(base), 0
    with tempfile.TemporaryDirectory() as tmp:
        for name in names:
            res, took = run_one(name, tmp)
            results[name] = res
            if a.save:
                BASELINE.parent.mkdir(parents=True, exist_ok=True)
                BASELINE.write_text(json.dumps(results, indent=1, sort_keys=True), encoding="utf-8")
                print("%-11s saved (%.0f s)%s" % (name, took, "  FAILED " + res["failed"][:120] if "failed" in res else ""),
                      flush=True)
                continue
            if name not in base:
                print("%-11s no baseline (%.0f s)" % (name, took))
                continue
            diffs = compare(name, base[name], res)
            bad += bool(diffs)
            print("%-11s %s (%.0f s)%s" % (name, "CHANGED" if diffs else "same", took,
                                            "".join("\n    " + d for d in diffs)), flush=True)
    if a.save:
        BASELINE.parent.mkdir(parents=True, exist_ok=True)
        BASELINE.write_text(json.dumps(results, indent=1, sort_keys=True), encoding="utf-8")
        print("baseline -> %s" % BASELINE)
    else:
        print("%d of %d changed" % (bad, len(names)))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
