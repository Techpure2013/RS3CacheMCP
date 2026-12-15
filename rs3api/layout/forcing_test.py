"""The test client's forcing, on a plugin built for it: a forced condition, a forced pcall and a direct call
each have to run the lines they unlock.

usage: python -I forcing_test.py
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
LUA = r"C:\Users\Techp\lua54\lua54.exe"
FIXTURE = HERE / "client_fixtures" / "forcing"


def run(plugin, tmp, flagged):
    """One run of the fixture: (stdout, lines that ran)."""
    plan = Path(tmp) / "plan.lua"
    lines = Path(tmp) / ("lines-flags.txt" if flagged else "lines-hook.txt")
    plan.write_text(
        "return {\n"
        '  ["@%smain.lua"] = { [8] = { actions = { { root = "wanted", path = {}, value = { probe = true } } } } },\n'
        '  __calls = { { source = "@%smain.lua", line = 29, name = "neverCalled" } },\n'
        "}\n" % (plugin, plugin), encoding="utf-8")
    env = dict(os.environ, RS3_SIM_FAULTS="1", RS3_SIM_FORCE=str(plan), RS3_SIM_COVERAGE=str(lines),
               RS3_SIM_CLICK_ROUNDS="0", RS3_SIM_KILL_EVERY="0")
    if flagged:
        subprocess.run([sys.executable, "-I", "probes.py", plugin, str(Path(tmp) / "flags")], cwd=HERE, check=True,
                       capture_output=True, timeout=300)
        env["RS3_SIM_PROBES"] = str(Path(tmp) / "flags" / "map.lua")
    out = subprocess.run([LUA, "plugin_sim.lua", plugin, "0", "1"], cwd=HERE, env=env, capture_output=True,
                         text=True, errors="replace", timeout=900).stdout
    ran = set()
    for row in lines.read_text(encoding="utf-8").splitlines():
        if row.startswith("@") and row.split("\t")[0].endswith("forcing/main.lua"):
            ran |= {int(n) for n in row.split("\t")[1].split(",") if n}
    return out, ran


def main():
    plugin = FIXTURE.as_posix() + "/"
    failed = total = 0
    with tempfile.TemporaryDirectory() as tmp:
        for flagged in (False, True):
            out, ran = run(plugin, tmp, flagged)
            how = "statement flags" if flagged else "line hook"
            checks = [
                ("a forced condition runs its body (line 9)", 9 in ran),
                ("a forced pcall runs its handler (lines 23, 24)", {23, 24} <= ran),
                ("the handler's own error is caught and named", "main.lua:21 -> " in out and "handler gave up" in out),
                ("a function nothing calls is called directly (line 30)", 30 in ran),
                ("forcing reports what it set", "1 of 1 values set" in out),
            ]
            for name, ok in checks:
                total += 1
                print("%-4s %s, %s" % ("ok" if ok else "FAIL", name, how))
                failed += 0 if ok else 1
    print("%d passed, %d failed" % (total - failed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
