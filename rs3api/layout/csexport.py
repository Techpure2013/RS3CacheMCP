"""Clientscripts and the configs they read, as one line of Lua each, for csvm.lua.

The world host answers a driver's `need <kind> <id>` with these, so a world fetches only what its
scripts touch, from its own build (RS3MCP_DATA picks it).

    python -m rs3api.layout.csexport script 10711
"""

import json
import sqlite3
import sys
import threading

from rs3mcp import clientscript as cs, common

_CACHE = {}


def _map():
    if "map" not in _CACHE:
        _CACHE["map"] = cs.load_map()
        _CACHE["names"] = cs.names()
        _CACHE["raw"] = dict(cs.scripts())
    return _CACHE["map"], _CACHE["names"], _CACHE["raw"]


def lua(v):
    """A value as Lua source on one line."""
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return repr(v)
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=True)
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("[%s]=%s" % (lua(k), lua(x)) for k, x in v.items()) + "}"
    raise TypeError(type(v))


def script(sid):
    """`return {...}`: header counts, code as {op name, immediate, const kind}, switch tables."""
    opmap, names, raw = _map()
    if sid not in raw:
        return "return nil"
    head = cs.read(raw[sid], opmap)
    code = []
    for op, imm in head["code"]:
        name = names.get(op) or "op%d" % op
        if isinstance(imm, tuple):
            code.append([name, imm[1], imm[0][0]])
        else:
            code.append([name, imm])
    body = {"id": sid, "argInts": head["argInts"], "argStrings": head["argStrings"], "argLongs": head["argLongs"],
            "localInts": head["localInts"], "localStrings": head["localStrings"], "localLongs": head["localLongs"],
            "code": code, "switches": [{int(k): v for k, v in s.items()} for s in head["switches"]]}
    return "return " + lua(body)


_LOCAL = threading.local()


def _db():
    """This thread's read-only connection: the host answers each request on its own thread."""
    if getattr(_LOCAL, "db", None) is None:
        _LOCAL.db = sqlite3.connect("file:%s?mode=ro" % common.DB.replace("\\", "/"), uri=True)
    return _LOCAL.db


def config(kind, cid):
    """`return {...}`: one config's decoded fields, as the database holds them."""
    row = _db().execute("select data from config where type=? and id=?", (kind, cid)).fetchone()
    return "return " + (lua(json.loads(row[0])) if row else "nil")


def effects():
    """`return {...}`: each named op's stack effect, {in = {...}, out = {...}}, where known."""
    import io
    raw = json.load(io.open(cs.OPMAP, encoding="utf-8"))["ops"]
    names = cs.names()
    out = {}
    for v in raw.values():
        name = names.get(v["op"])
        if name and v.get("in") is not None and all(isinstance(k, str) for k in v["in"] + (v.get("out") or [])):
            out[name] = {"in": v["in"], "out": v.get("out") or []}
    return "return " + lua(out)


def answer(kind, cid, text=None):
    if kind == "script":
        return script(cid)
    if kind == "ops":
        return effects()
    if kind == "textwidth":
        # the client-calibrated model, kerning and all
        from rs3api import fonts
        return "return " + lua(fonts.width(cid, text or ""))
    return config(kind, cid)


if __name__ == "__main__":
    print(answer(sys.argv[1], int(sys.argv[2]))[:2000])
