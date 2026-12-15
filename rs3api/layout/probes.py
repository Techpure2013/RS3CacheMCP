"""Statement flags for a plugin: a flagged copy of each file and map.lua saying what each flag covers, for
plugin_sim with RS3_SIM_PROBES=<out dir>/map.lua. Coverage then needs no line hook.

usage: python -I probes.py <plugin dir> <out dir>
"""
import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BRIDGE = HERE.parent / "stmtmap.mjs"
SKIP = {"test", "tests", ".git"}


def lua_str(s):
    return '"' + s.replace("\\", "/").replace('"', '\\"') + '"'


def main():
    plugin = sys.argv[1].replace("\\", "/").rstrip("/") + "/"
    out = Path(sys.argv[2])
    files = []
    for dirpath, dirs, names in os.walk(plugin):
        dirs[:] = [d for d in dirs if d.lower() not in SKIP]
        for n in names:
            if n.endswith(".lua"):
                path = os.path.join(dirpath, n).replace("\\", "/")
                rel = path[len(plugin):]
                files.append({"path": path, "out": (out / rel).as_posix()})
    res = subprocess.run(["node", str(BRIDGE)], input=json.dumps({"files": files, "first": 1}), capture_output=True,
                         text=True, cwd=BRIDGE.parent, timeout=300)
    answer = json.loads(res.stdout or "{}")
    if "error" in answer or "files" not in answer:
        sys.exit("flagging failed: %s %s" % (answer.get("error"), res.stderr[-400:]))
    # flags read through a local, so no function gains an _ENV upvalue
    for f in files:
        copy = Path(f["out"])
        copy.write_text("local __C = __C; " + copy.read_text(encoding="utf-8"), encoding="utf-8")
    rows = ["-- statement flags, written by probes.py", "return {", "  files = {"]
    for f in files:
        rows.append("    [%s] = %s," % (lua_str(f["path"].lower()), lua_str(f["out"])))
    rows += ["  },", "  probes = {"]
    count = 0
    for f in answer["files"]:
        src = "@" + f["path"]
        for p in f["probes"]:
            count += 1
            rows.append("    [%d] = { src = %s, line = %d, rows = { %s }, alt = { %s } }," % (
                p["id"], lua_str(src), p["line"], ", ".join(map(str, p["rows"])), ", ".join(map(str, p["alt"]))))
    rows += ["  },", "}"]
    (out / "map.lua").write_text("\n".join(rows) + "\n", encoding="utf-8")
    print("%d files, %d statements flagged -> %s" % (len(files), count, (out / "map.lua").as_posix()))


if __name__ == "__main__":
    main()
