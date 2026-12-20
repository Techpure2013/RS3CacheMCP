"""A plugin's saved data off the client, as a seed file plugin_sim.lua loads (RS3_SIM_SEED).

    python rs3api/layout/seedfromclient.py "<plugin name>" <out.lua> [--list]

Reads RuneScape-BETA/plugins/PluginData.db read-only. The client writes a table as a list of
{key, value} pairs; those become Lua tables again. The seed file holds the player's own data,
so it is written under data/, which git ignores.
"""

import json
import os
import sqlite3
import sys

DB = os.environ.get("RS3_PLUGIN_DATA", r"C:\ProgramData\Jagex\RuneScape-BETA\plugins\PluginData.db")


def unpair(v):
    """The client's {key, value} lists back into dicts, all the way down."""
    if isinstance(v, list):
        if v and all(isinstance(x, dict) and set(x) == {"key", "value"} for x in v):
            return {x["key"]: unpair(x["value"]) for x in v}
        return [unpair(x) for x in v]
    return v


def luastr(s):
    """A Lua string literal: decimal escapes for anything unprintable."""
    out = []
    for ch in s.encode("utf-8"):
        c = chr(ch)
        if c in '"' + chr(92):
            out.append(chr(92) + c)
        elif 32 <= ch < 127:
            out.append(c)
        else:
            out.append(chr(92) + "%03d" % ch)
    return '"' + "".join(out) + '"'


def lua(v, indent=""):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(int(v)) if isinstance(v, float) and v.is_integer() else repr(v)
    if isinstance(v, str):
        return luastr(v)
    inner = indent + "    "
    if isinstance(v, list):
        return "{\n" + "".join("%s%s,\n" % (inner, lua(x, inner)) for x in v) + indent + "}"
    return "{\n" + "".join("%s[%s] = %s,\n" % (inner, luastr(str(k)), lua(x, inner)) for k, x in v.items()) + indent + "}"


def rows(plugin):
    c = sqlite3.connect("file:" + DB + "?mode=ro", uri=True)
    out = {}
    for key, kind, value in c.execute("select Key, Type, Value from DataStore where PluginID = ?", (plugin,)):
        text = bytes(value).rstrip(b"\x00").decode("utf-8", "replace")
        try:
            out[key] = unpair(json.loads(text))
        except ValueError:
            out[key] = text
    c.close()
    return out


def main(argv):
    plugin, path = argv[0], argv[1]
    data = rows(plugin)
    if "--list" in argv:
        for k, v in data.items():
            print(k, type(v).__name__, len(json.dumps(v)))
        return
    with open(path, "w", encoding="utf-8") as f:
        f.write("-- saved data off the client\nreturn " + lua(data) + "\n")
    print(len(data), "keys to", path)


if __name__ == "__main__":
    main(sys.argv[1:])
