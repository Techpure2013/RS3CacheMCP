"""Var layouts off the cache as a lua file the sandbox's var world loads.

    python -m rs3api.layout.vardefs out.lua NAME_OR_PREFIX [...]

Every varbit whose name matches, with its base varp, mask and shift, and every varbit sharing
those bases, so a base var is whole. Ids are the API's: a varbit is negative.
"""

import io
import os
import sqlite3
import sys

from rs3mcp.common import ROOT


def rows(patterns, db=None):
    con = sqlite3.connect(db or os.path.join(ROOT, "rs3-cache.db"))
    bases = set()
    for p in patterns:
        like = p if "%" in p else p + "%"
        for (base,) in con.execute("select distinct base_id from varbit where domain = 'VarPlayer' and name like ?", (like,)):
            bases.add(base)
    out = []
    for base in sorted(bases):
        out += con.execute("select id, name, base_id, base_name, mask, shift from varbit where domain = 'VarPlayer' "
                           "and base_id = ? order by shift, id", (base,)).fetchall()
    return out


def write(path, patterns):
    found = rows(patterns)
    lines = ["-- var layouts off the cache, written by rs3api.layout.vardefs: %s" % " ".join(patterns),
             "return {"]
    for vid, name, base, base_name, mask, shift in found:
        lines.append('  { id = %d, name = "%s", base = %d, baseName = "%s", mask = %d, shift = %d },'
                     % (vid, name, base, base_name, mask, shift))
    lines.append("}")
    io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    return len(found)


if __name__ == "__main__":
    print(write(sys.argv[1], sys.argv[2:]), "varbits to", sys.argv[1])
