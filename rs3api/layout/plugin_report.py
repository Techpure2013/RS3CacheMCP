"""One plugin, start to report: flags, a traced reach run, forcing, a measuring run, the report and its PDF.
Each step runs alone under the memory cap and says how long it took.

usage: python -I plugin_report.py <plugin dir> <out dir> [--deps <dir>] [--seed <seed.lua>] [--reloads N]
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from limits import EDGE, LUA  # noqa: E402
PIDS = "pids.txt"


def step(label, cmd, env=None, out=None, err=None, timeout=1800):
    """A step, timed; its output to files when given."""
    start = time.time()
    with open(out, "w", encoding="utf-8") if out else open(os.devnull, "w") as so, \
            open(err, "w", encoding="utf-8") if err else open(os.devnull, "w") as se:
        child = subprocess.Popen(cmd, cwd=HERE, env=env, stdout=so, stderr=se)
        # child pids on record
        with open(PIDS, "a", encoding="utf-8") as f:
            f.write("%d %s\n" % (child.pid, label))
        try:
            code = child.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            child.kill()
            code = -9
    print("%-26s %6.0f s%s" % (label, time.time() - start, "" if code == 0 else "  (exit %d)" % code), flush=True)
    return code


# what a run's exit code means
EXITS = {3: "it hit the memory cap", -9: "it ran past its time limit", 4294967295: "it was stopped from outside",
         -1: "it was stopped from outside"}


def stop(label, code, err):
    """Ends the pipeline on a failed step, saying why."""
    tail = ""
    if err and Path(err).exists():
        lines = Path(err).read_text(encoding="utf-8", errors="replace").strip().splitlines()
        tail = "\n".join(lines[-6:])
    sys.exit("%s failed: %s (exit %d)%s" % (label, EXITS.get(code, "see its stderr"), code,
                                          "\n" + tail if tail else ""))


def plugin_title(plugin):
    """The plugin's own name and version, for the file name."""
    try:
        meta = json.loads((Path(plugin) / "plugin.json").read_text(encoding="utf-8"))
        title = "%s %s" % (meta.get("name") or "", meta.get("version") or "")
    except (OSError, ValueError):
        title = ""
    return re.sub(r"[^A-Za-z0-9.]+", "-", title).strip("-") or Path(plugin).name


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("plugin")
    ap.add_argument("out")
    ap.add_argument("--deps", help="where its dependencies are, RS3_DEV_PLUGINS")
    ap.add_argument("--seed", help="saved data to start from, from seedlua.py")
    ap.add_argument("--reloads", default="2")
    ap.add_argument("--measure", action="store_true",
                    help="also a full cost-model run for call costs; slow, otherwise they come from the traced run")
    a = ap.parse_args()
    plugin = a.plugin.replace("\\", "/").rstrip("/") + "/"
    name = plugin.rstrip("/").split("/")[-1]
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    global PIDS
    PIDS = str(out / "pids.txt")
    flags = out / "flags"
    base = dict(os.environ, RS3_SIM_PROBES=str(flags / "map.lua"), RS3_SIM_PLAYER="report-" + name,
                RS3_NET_SHARE_S="300")
    if a.deps:
        base["RS3_DEV_PLUGINS"] = a.deps
    if a.seed:
        base["RS3_SIM_SEED"] = a.seed
    total = time.time()
    measure, measuring, started = out / "trace-stdout.txt", None, time.time()
    if a.measure:
        measure = out / "measure.txt"
        menv = dict(base, RS3_SIM_MEASURE="1")
        menv.pop("RS3_SIM_PROBES")
        with open(measure, "w", encoding="utf-8") as mo, open(out / "measure-stderr.txt", "w", encoding="utf-8") as me:
            measuring = subprocess.Popen([LUA, "plugin_sim.lua", plugin, a.reloads, "2"], cwd=HERE, env=menv,
                                         stdout=mo, stderr=me)
    if step("flags", [sys.executable, "-I", "probes.py", plugin, str(flags)]) != 0:
        sys.exit("flagging failed")
    trace = out / "trace.json"
    code = step("traced run", [LUA, "plugin_sim.lua", plugin, a.reloads, "2"],
                dict(base, RS3_SIM_FINDINGS=str(trace), RS3_SIM_BUDGET_S="900"), out / "trace-stdout.txt",
                out / "trace-stderr.txt", 1500)
    if code != 0:
        stop("traced run", code, out / "trace-stderr.txt")
    for line in (out / "trace-stderr.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("optional dependency"):
            print("  note: " + line, flush=True)
    step("coverage", [sys.executable, "-I", "coverage.py", plugin, str(trace) + ".lines", str(out / "coverage.md")],
         out=out / "coverage-stdout.txt")
    plan = out / "force-plan.lua"
    step("forcing plan", [sys.executable, "-I", "forceplan.py", plugin, str(out / "coverage.md.why.json"), str(plan)],
         out=out / "plan-stdout.txt")
    forced = out / "forced.json"
    if plan.exists() and step("forced run", [LUA, "plugin_sim.lua", plugin, "0", "2"],
         dict(base, RS3_SIM_FINDINGS=str(forced), RS3_SIM_FORCE=str(plan), RS3_SIM_NOFAULTS="1", RS3_SIM_BUDGET_S="300"),
         out / "forced-stdout.txt",
         out / "forced-stderr.txt", 900) != 0:
        forced.unlink(missing_ok=True)
    if measuring:
        code = measuring.wait(timeout=2400)
        print("%-26s %6.0f s%s (alongside)" % ("measuring run", time.time() - started, "" if code == 0 else
                                               "  (exit %d)" % code), flush=True)
    html_path = out / "code-report.html"
    args = [sys.executable, "-I", "report.py", str(trace), str(measure), str(html_path)]
    if forced.exists():
        args += ["--forced", str(forced)]
    step("report", args, out=out / "report-stdout.txt")
    pdf = out / ("%s-Code-Report.pdf" % plugin_title(plugin))
    profile = out / "edge-profile"
    step("pdf", [EDGE, "--headless=new", "--disable-gpu", "--user-data-dir=" + str(profile), "--no-pdf-header-footer",
                 "--print-to-pdf=" + str(pdf), html_path.resolve().as_uri()])
    print("%-26s %6.0f s -> %s" % ("all", time.time() - total, pdf), flush=True)


if __name__ == "__main__":
    main()
