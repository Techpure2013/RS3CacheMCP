"""Name lists from the client console's `pan` output.

    python -m rs3mcp.panlists <out folder> NPC=<file> Obj=<file> Loc=<file> VarPlayer=<file> VarClient=<file>

`pan <Type>` in the developer console copies that type's index to the clipboard, one config a
line: `id NAME` for NPC, Obj and Loc, `id NAME TYPE` for vars, and `id NAME TYPE baseId mask` for a
varbit. The ids are the client's own build, so a list made here belongs to that client's cache
(the beta client's lists do not fit the live cache). The out folder gets every shipped list, with
the types given replaced; point RS3MCP_NAMES at it for a build of that cache.
"""

import csv
import io
import os
import shutil
import sys

from . import common

FILES = {"NPC": "Vars - NPC.csv", "Obj": "Vars - Obj.csv", "Loc": "Vars - Loc.csv",
         "VarPlayer": "Vars - VarPlayer (1).csv", "VarClient": "Vars - VarClient.csv"}
VAR_HEAD = ["ID", "CONFIG_NAME", "ValueType", "CONFIG_NAME - BaseVar", "BaseVar ID", "Varbit Mask"]


def read_pan(path):
    rows = []
    for line in io.open(path, encoding="utf-8"):
        parts = line.split()
        if len(parts) >= 2 and parts[0].lstrip("-").isdigit():
            rows.append(parts)
    return rows


def plain_rows(pan):
    return [["ID", "CONFIG_NAME"]] + [[p[0], p[1]] for p in sorted(pan, key=lambda p: int(p[0]))]


def var_rows(pan, varbits):
    names = {p[0]: p[1] for p in pan if len(p) == 3}
    out = [VAR_HEAD if varbits else VAR_HEAD[:3]]
    for p in sorted(pan, key=lambda p: int(p[0])):
        kind = p[2] if len(p) > 2 else ""
        if len(p) == 5:
            out.append([p[0], p[1], kind, names.get(p[3], ""), p[3], p[4]])
        elif varbits:
            out.append([p[0], p[1], kind, "", "", ""])
        else:
            out.append([p[0], p[1], kind])
    return out


def make(out_dir, given, source=None):
    """Copy the shipped lists to out_dir and replace each given type; {type: rows written}."""
    source = source or common.NAMES
    os.makedirs(out_dir, exist_ok=True)
    for f in os.listdir(source):
        if f.startswith("Vars - ") and f.endswith(".csv"):
            shutil.copyfile(os.path.join(source, f), os.path.join(out_dir, f))
    written = {}
    for typ, path in given.items():
        pan = read_pan(path)
        rows = var_rows(pan, typ == "VarPlayer") if typ.startswith("Var") else plain_rows(pan)
        with io.open(os.path.join(out_dir, FILES[typ]), "w", encoding="utf-8", newline="") as fh:
            csv.writer(fh).writerows(rows)
        written[typ] = len(rows) - 1
    return written


if __name__ == "__main__":
    out = sys.argv[1]
    given = dict(a.split("=", 1) for a in sys.argv[2:])
    unknown = [t for t in given if t not in FILES]
    if unknown:
        raise SystemExit("no list for %s; known: %s" % (", ".join(unknown), ", ".join(FILES)))
    for typ, n in make(out, given).items():
        print("%-10s %6d names" % (typ, n))
