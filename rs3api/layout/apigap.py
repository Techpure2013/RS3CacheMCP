"""Fields and methods the typings give a class that the test client never names: each one reads nil
there, where the game has a value, and a plugin reading it fails in the test for a reason of ours.

usage: python -I apigap.py [Class ...]     (default: the ui component classes)
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
TYPINGS = HERE.parent.parent / "data" / "api-typings"
OURS = [HERE / n for n in ("uifake.lua", "plugin_sim.lua", "client.lua", "simworld.lua", "input.lua", "csvm.lua")]
CLASS = re.compile(r"^---@class ([\w.]+)(?:\s*:\s*([\w., ]+))?", re.M)
# read-only fields: the game fills them
FIELD = re.compile(r"^---@field (\w+) [^\n]*\(Read-only\)", re.M)
METHOD = re.compile(r"^function [\w.]+[:.](\w+)\(", re.M)


def classes():
    out, parents = {}, {}
    for f in TYPINGS.glob("*.lua"):
        text = f.read_text(encoding="utf-8", errors="replace")
        marks = list(CLASS.finditer(text))
        for i, m in enumerate(marks):
            body = text[m.end():marks[i + 1].start() if i + 1 < len(marks) else len(text)]
            name = m.group(1)
            out.setdefault(name, set()).update(FIELD.findall(body))
            out[name].update(METHOD.findall(body))
            if m.group(2):
                parents[name] = [p.strip() for p in m.group(2).split(",")]
    return out, parents


def members(name, out, parents, seen=None):
    seen = seen or set()
    if name in seen:
        return set()
    seen.add(name)
    got = set(out.get(name, set()))
    for p in parents.get(name, []):
        got |= members(p, out, parents, seen)
    return got


def write_lua(path, out, parents):
    """Every ui class's read-only fields, for uifake to flag when read."""
    lines = ["-- read-only fields by component kind, written by apigap.py --lua", "return {"]
    for name in sorted(n for n in out if n.startswith("ui.")):
        fields = sorted(f for f in members(name, out, parents) if f[:1].islower())
        if fields:
            lines.append("    %s = { %s }," % (name[3:], ", ".join("%s = true" % f for f in fields)))
    lines.append("}")
    Path(path).write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("read-only fields written to %s" % path)


def main():
    out, parents = classes()
    if sys.argv[1:2] == ["--lua"]:
        write_lua(sys.argv[2], out, parents)
        return
    wanted = sys.argv[1:] or [n for n in out if n.startswith("ui.") or n == "Component"]
    ours = "".join(p.read_text(encoding="utf-8", errors="replace") for p in OURS if p.exists())
    total = 0
    for name in sorted(wanted):
        missing = sorted(m for m in members(name, out, parents) if not re.search(r"\b%s\b" % re.escape(m), ours))
        if missing:
            total += len(missing)
            print("%-28s %3d missing: %s" % (name, len(missing), ", ".join(missing)))
    print("%d members named in the typings and never in the test client" % total)


if __name__ == "__main__":
    main()
