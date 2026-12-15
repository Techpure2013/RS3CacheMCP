"""A game interface's components off the cache, as a lua file a sandbox scenario builds from.

    python -m rs3api.layout.ifacedefs <interface id> out.lua

Kind numbers are the cache's: 0 container, 3 rectangle, 4 text, 5 sprite, 6 model. Size and
position modes too: mode 1 on a size is the parent's size less the value, on a position it
centres. Hooks keep their script ids and var triggers.
"""

import io
import json
import os
import sqlite3
import sys

from rs3api.layout.dbsnap import lua_str, lua_num
from rs3mcp.common import ROOT


def rows(iface, db=None):
    con = sqlite3.connect(db or os.path.join(ROOT, "rs3-cache.db"))
    base = iface << 16
    out = []
    for cid, data in con.execute("select id, data from config where type = 'interfaces' and id between ? and ? "
                                 "order by id", (base, base + 0xFFFF)):
        d = json.loads(data)
        c = {"id": cid - base, "kind": d.get("kind"), "x": d.get("x", 0), "y": d.get("y", 0),
             "w": d.get("width", 0), "h": d.get("height", 0), "xMode": d.get("xMode", 0), "yMode": d.get("yMode", 0),
             "wMode": d.get("widthMode", 0), "hMode": d.get("heightMode", 0), "hidden": bool(d.get("hidden")),
             "options": d.get("options") or []}
        if d.get("parent") is not None and d.get("parent") != -1 and d.get("parent") != 65535:
            c["parent"] = d["parent"]
        if d.get("model"):
            c["model"] = d["model"].get("model")
        if d.get("rectangle"):
            c["rgb"] = d["rectangle"].get("colour")
            c["filled"] = bool(d["rectangle"].get("filled"))
        if d.get("text"):
            t = d["text"]
            c.update(text=t.get("text", ""), font=t.get("font"), textRgb=t.get("colour"), alignX=t.get("alignX"),
                     alignY=t.get("alignY"), shadow=t.get("shadow"))
        # hook args keep their strings
        hooks = {k: [h["int"] if "int" in h else h.get("text", "") for h in v if isinstance(h, dict)]
                 for k, v in (d.get("hooks") or {}).items() if v and not k.startswith("ints")}
        if hooks:
            c["hooks"] = hooks
        triggers = (d.get("hooks") or {}).get("ints0")
        if triggers:
            c["varTriggers"] = triggers
        out.append(c)
    return out


def lua_value(v):
    if isinstance(v, dict):
        return "{" + ", ".join("%s = %s" % (k, lua_value(x)) for k, x in v.items()) + "}"
    if isinstance(v, list):
        return "{" + ", ".join(lua_value(x) for x in v) + "}"
    if isinstance(v, str):
        return lua_str(v)
    if v is None:
        return "nil"
    return lua_num(v)


def write(iface, path, db=None):
    comps = rows(iface, db)
    lines = ["-- interface %d off the cache, written by rs3api.layout.ifacedefs" % iface, "return {"]
    lines += ["  " + lua_value(c) + "," for c in comps]
    lines.append("}")
    io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    return len(comps)


if __name__ == "__main__":
    # optional third argument: another cache db, e.g. data/beta/rs3-cache.db
    db = sys.argv[3] if len(sys.argv) > 3 else None
    print(write(int(sys.argv[1]), sys.argv[2], db), "components to", sys.argv[2])
