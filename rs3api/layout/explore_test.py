"""The explorer: every row of a list longer than its view clicked, and a quest a click opens walked through its steps.

usage: python -I explore_test.py
"""
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
LUA = r"C:\Users\Techp\lua54\lua54.exe"
FIXTURE = HERE / "client_fixtures" / "scrolllist"


def quest_walk():
    """The questwalk fixture: (main.lua lines run, values walked)."""
    fixture = str(HERE / "client_fixtures" / "questwalk").replace("\\", "/") + "/"
    with tempfile.TemporaryDirectory() as tmp:
        log, lines = Path(tmp) / "explore.txt", Path(tmp) / "lines.txt"
        env = dict(os.environ, RS3_SIM_EXPLORE_LOG=str(log), RS3_SIM_COVERAGE=str(lines), RS3_SIM_KILL_EVERY="0")
        subprocess.run([LUA, "plugin_sim.lua", fixture, "0", "1"], cwd=HERE, env=env, capture_output=True,
                       timeout=300)
        walked = sum(int(m) for m in re.findall(r"^vars\t\d+\t\d+\t\d+\t(\d+)", log.read_text(encoding="utf-8"), re.M))
        ran = set()
        for row in lines.read_text(encoding="utf-8").splitlines():
            if row.split("\t")[0].endswith("questwalk/main.lua"):
                ran |= {int(n) for n in row.split("\t")[1].split(",") if n}
    return ran, walked


def main():
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "explore.txt"
        env = dict(os.environ, RS3_SIM_EXPLORE_LOG=str(log), RS3_SIM_KILL_EVERY="0")
        subprocess.run([LUA, "plugin_sim.lua", str(FIXTURE).replace("\\", "/") + "/", "0", "1"], cwd=HERE, env=env,
                       capture_output=True, timeout=300)
        text = log.read_text(encoding="utf-8")
    picked = {int(n) for n in re.findall(r"^pick\t.*\|row (\d+)\t", text, re.M)}
    scrolled = len(re.findall(r"^scrolled to", text, re.M))
    ran, walked = quest_walk()
    checks = [
        ("every row of a 30-row list with 5 in view is clicked", picked == set(range(1, 31)),
         "rows clicked: %d" % len(picked)),
        ("rows out of view are reached by scrolling", scrolled > 0, "scrolls: %d" % scrolled),
        ("a quest opened by a click has its progress var walked", walked >= 4, "values walked: %d" % walked),
        ("each step keyed in the quest's file runs", {6, 8, 10, 12} <= ran,
         "step lines run: %s" % sorted({6, 8, 10, 12} & ran)),
    ]
    failed = 0
    for name, ok, detail in checks:
        print("%s   %s  (%s)" % ("ok" if ok else "FAIL", name, detail))
        failed += not ok
    print("%d passed, %d failed" % (len(checks) - failed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
