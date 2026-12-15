"""A plugin's PersistentDB keys as a lua file the layout fake loads.

The client keeps structured data as json lists of {key, value}: integer keys for lists, string keys
for maps, and every number written as a float. GetStructuredData hands whole numbers back as lua
integers (qd dbtypes, 2026-09-25: 17 of 17 saved as 400.0 came back as 400), so the snapshot does
the same.

  python -m rs3api.layout.dbsnap drop-log out.lua    reads a copy of the beta PluginData.db
"""

import io
import json
import math
import os
import shutil
import sqlite3
import sys
import tempfile

DB = r"C:\ProgramData\Jagex\RuneScape-BETA\PluginData.db"


def lua_str(s):
    out = ['"']
    for b in s.encode("utf-8"):
        c = chr(b)
        if c == '"' or c == "\\":
            out.append("\\" + c)
        elif 32 <= b < 127:
            out.append(c)
        else:
            out.append("\\%03d" % b)
    out.append('"')
    return "".join(out)


def lua_num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if math.isinf(v) or math.isnan(v):
        return "0.0"
    # the client reads a saved 2.0 back as 2
    if float(v).is_integer():
        return str(int(v))
    return repr(float(v))


def lua_value(v):
    if isinstance(v, list):
        return lua_table(v)
    if isinstance(v, str):
        return lua_str(v)
    if v is None:
        return "nil"
    return lua_num(v)


def lua_table(pairs):
    """A {key, value} list as a lua table constructor."""
    parts = []
    for p in pairs:
        if not isinstance(p, dict) or "key" not in p:
            continue
        k = p["key"]
        key = "[%d]" % k if isinstance(k, int) else "[%s]" % lua_str(str(k))
        parts.append("%s=%s" % (key, lua_value(p.get("value"))))
    return "{" + ",".join(parts) + "}"


def read(plugin, db=DB):
    """{key: decoded json} for one plugin, off a copy of the live db."""
    tmp = os.path.join(tempfile.gettempdir(), "PluginData.snap.db")
    shutil.copy(db, tmp)
    con = sqlite3.connect(tmp)
    out = {}
    for key, value in con.execute("select Key, Value from DataStore where PluginID = ?", (plugin,)):
        text = value if isinstance(value, str) else (value or b"").decode("utf-8", "replace")
        text = text.rstrip("\x00")
        try:
            out[key] = json.loads(text)
        except ValueError:
            out[key] = text
    con.close()
    return out


def write(plugin, path, db=DB):
    keys = read(plugin, db)
    lines = ["-- " + plugin + " PersistentDB snapshot, written by rs3api.layout.dbsnap", "return {"]
    for key in sorted(keys):
        v = keys[key]
        lines.append("[%s]=%s," % (lua_str(key), lua_table(v) if isinstance(v, list) else lua_value(v)))
    lines.append("}")
    io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    return len(keys)


def ids_in(value, out):
    """Every item id a snapshot mentions: map keys that are numbers, and objId fields."""
    if isinstance(value, list):
        for p in value:
            if not isinstance(p, dict):
                continue
            k, v = p.get("key"), p.get("value")
            if isinstance(k, str) and k.lstrip("-").isdigit() and int(k) > 0:
                out.add(int(k))
            if k == "objId" and isinstance(v, (int, float)) and v > 0:
                out.add(int(v))
            ids_in(v, out)
    return out


def write_objects(plugin, path, db=DB):
    """config.Obj rows for every id in the plugin's data, from the cache database."""
    from rs3mcp import common
    ids = set()
    for v in read(plugin, db).values():
        ids_in(v, ids)
    cache = sqlite3.connect(os.path.join(common.ROOT, "rs3-cache.db"))
    lines = ["-- config.Obj rows off the cache, written by rs3api.layout.dbsnap", "return {"]
    found, rows = 0, {}
    for i in sorted(ids):
        row = cache.execute("select data from config where type = 'items' and id = ?", (i,)).fetchone()
        if row is None or not row[0]:
            continue
        d = json.loads(row[0])
        noted = d.get("noteTemplate") is not None and d.get("noteLink") is not None
        if noted:
            # a note takes its item's name
            base = cache.execute("select data from config where type = 'items' and id = ?", (d["noteLink"],)).fetchone()
            linked = json.loads(base[0]) if base and base[0] else {}
            d = dict(linked, noteOf=d["noteLink"])
        value = d.get("value") or {}
        cost = (value.get("high", 0) << 32) + value.get("low", 0) if isinstance(value, dict) else int(value)
        ops = [d.get("option%d" % n) or "" for n in range(1, 6)]
        # notes always stack
        stackable = noted or d.get("stackable") is True
        lines.append("[%d]={name=%s,cost=%d,category=%d,interfaceOpNames={%s},stackable=%s%s}," % (
            i, lua_str(d.get("name") or ""), cost, d.get("category", -1), ",".join(lua_str(o) for o in ops),
            "true" if stackable else "false", ",noteOf=%d" % d["noteOf"] if noted else ""))
        # the counts where the stack picture changes
        stacks = sorted(s["count"] for n, s in d.items() if n.startswith("stack") and isinstance(s, dict) and "count" in s)
        rows[i] = {"name": d.get("name") or "", "stackable": stackable, "noteOf": d["noteOf"] if noted else None,
                   "stacks": stacks}
        found += 1
    lines.append("}")
    io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    # the same rows for the design page
    io.open(os.path.splitext(path)[0] + ".json", "w", encoding="utf-8", newline="\n").write(json.dumps(rows))
    return found, len(ids)


if __name__ == "__main__":
    print(write(sys.argv[1], sys.argv[2]), "keys to", sys.argv[2])
    if len(sys.argv) > 3:
        print("%d of %d items to %s" % (write_objects(sys.argv[1], sys.argv[3]) + (sys.argv[3],)))
