"""A plugin's saved PersistentDB rows from a client PluginData.db, as a Lua file the sim seeds from.

The character in every key and string becomes @CHAR@, so the saved name never reaches the
output; the sim puts its own player's key back. Saved tables are JSON lists of {key, value}
pairs; keys keep their type (drop-log keys rows by tostring(id)), whole floats become integers
[inferred: what GetStructuredData hands back].

usage: seedlua.py PluginData.db "Drop Log" out.lua
"""
import json
import re
import sqlite3
import sys
from pathlib import Path

PLACE = "@CHAR@"


def lua_string(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch in '"\\':
            out.append("\\" + ch)
        elif o < 32 or o == 127:
            out.append("\\%03d" % o)
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def lua_number(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, float) and v.is_integer() and abs(v) < 2 ** 53:
        return str(int(v))
    return repr(v)


def lua(v, rename):
    if isinstance(v, list):
        parts = []
        for e in v:
            if not (isinstance(e, dict) and "key" in e and "value" in e):
                raise ValueError("not a pair list entry: %r" % (e,))
            parts.append("[%s]=%s" % (lua(e["key"], rename), lua(e["value"], rename)))
        return "{" + ",".join(parts) + "}"
    if isinstance(v, str):
        return lua_string(rename(v))
    if isinstance(v, (int, float)):
        return lua_number(v)
    if v is None:
        return "nil"
    raise ValueError("unexpected %r" % (v,))


def main():
    db_path, plugin, out = sys.argv[1], sys.argv[2], sys.argv[3]
    db = sqlite3.connect(Path(db_path).resolve().as_uri() + "?mode=ro", uri=True)
    rows = db.execute("select Key, Value from DataStore where PluginID = ?", (plugin,)).fetchall()
    chars = {m.group(1) for k, _ in rows for m in [re.fullmatch(r"dropLog_(.+?)(?:_part\d+)?", k)] if m}
    if len(chars) > 1:
        sys.exit("more than one character in the save: %d" % len(chars))
    char = chars.pop() if chars else None

    def rename(s):
        return s.replace(char, PLACE) if char else s

    written = 0
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- saved PersistentDB rows, character as @CHAR@\nlocal S = {}\n")
        for key, value in rows:
            raw = value.decode("utf-8", "replace") if isinstance(value, bytes) else (value or "")
            raw = raw.rstrip("\x00").strip()
            if not raw:
                continue
            f.write("S[%s]=%s\n" % (lua_string(rename(key)), lua(json.loads(raw), rename)))
            written += 1
        f.write("return S\n")
    print("%d rows of %d written to %s" % (written, len(rows), out))


if __name__ == "__main__":
    main()
