"""The test client's API against the docs: each fixture asserts a docs page's examples at load, so any
"error:" line in its run is a place the model and the docs disagree.

usage: python -I api_model_test.py
"""
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
LUA = r"C:\Users\Techp\lua54\lua54.exe"
# fixture -> the docs page it follows
FIXTURES = {"vectors": "math/vector.md"}


def main():
    failed = 0
    for name, page in FIXTURES.items():
        fixture = str(HERE / "client_fixtures" / name).replace("\\", "/") + "/"
        env = dict(os.environ, RS3_SIM_CLICK_ROUNDS="0", RS3_SIM_KILL_EVERY="0")
        out = subprocess.run([LUA, "plugin_sim.lua", fixture, "0", "1"], cwd=HERE, env=env, capture_output=True,
                             text=True, errors="replace", timeout=300)
        errors = [line for line in (out.stdout + out.stderr).splitlines() if line.startswith("error:")]
        ok = out.returncode == 0 and not errors
        failed += not ok
        print("%s   %s follows %s%s" % ("ok" if ok else "FAIL", name, page, "" if ok else ": " + "; ".join(errors[:3])))
    print("%d passed, %d failed" % (len(FIXTURES) - failed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
