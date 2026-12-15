"""config.* tables for the client model, from data/rs3-cache.db.

Writes <out>/<Type>.lua for each type asked, only when the database is newer.
Each file returns { byName = { NAME = id }, rows = { [id] = "<lua table text>" } },
rows kept as text so a plugin builds only the objects it reads.

usage: python -I configdump.py <out dir> <Type> [<Type> ...]   e.g. Obj NPC Enum Quest Inv
"""
import json
import os
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
DB = os.environ.get("RS3_CONFIG_DB") or os.path.join(ROOT, "data", "rs3-cache.db")
QUESTS = os.path.join(ROOT, "rs3mcp", "quests.json")

# enum value types, checked by enum name
REF = {3: "Quest", 6: "Seq", 30: "Loc", 32: "NPC", 33: "Obj", 73: "Struct", 74: "DBRow"}


def lua(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        out = v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")
        return '"' + out + '"'
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            key = "[%s]" % k if isinstance(k, int) else ("%s" % k if str(k).isidentifier() else "[%s]" % lua(str(k)))
            parts.append("%s=%s" % (key, lua(x)))
        return "{" + ",".join(parts) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    raise TypeError(type(v))


def params(data):
    out = {}
    for k, v in (data.get("params") or {}).items():
        out[int(k)] = v
    return out


def ops(data):
    return {i: data["option%d" % i] for i in range(1, 6) if data.get("option%d" % i)}


def obj(cid, name, display, data):
    value = data.get("value")
    cost = (value["high"] << 32) | value["low"] if isinstance(value, dict) else 1
    return {
        "id": cid, "configName": name, "typeName": "Obj", "name": display or data.get("name") or "null",
        # [played] op 65 GE, op 15 untradeable, limit 100
        "cost": cost, "isMembers": bool(data.get("members")), "isTradeable": "unk0F" not in data,
        "isStockmarket": bool(data.get("tradeable")),
        "stockmarketBuyLimit": data.get("geLimit") or 100, "category": data.get("category", -1),
        "interfaceOpNames": ops(data), "params": params(data),
    }


def npc(cid, name, display, data):
    attack = -1
    for i, op in ops(data).items():
        if op == "Attack":
            attack = i
    return {
        "id": cid, "configName": name, "typeName": "NPC", "name": display or data.get("name") or "null",
        "combatLevel": data.get("combatLevel", 0), "size": data.get("size", 1), "attackOpIndex": attack,
        "params": params(data),
        # examine-only [docs]; familiar, shown level [inferred]
        "isExamineOnly": not ops(data), "isFamiliar": bool(data.get("familiar")),
        "visibleCombatLevel": data.get("combatLevel", 0),
    }


def plain(kind):
    def make(cid, name, display, data):
        row = {"id": cid, "configName": name, "typeName": kind}
        if display:
            row["name"] = display
        if data.get("params"):
            row["params"] = params(data)
        return row
    return make


def enums(con):
    rows = {}
    entries = {}
    for eid, key, value, kt, vt in con.execute("select enum_id, key, value, key_type, value_type from enum_entry"):
        entries.setdefault(eid, []).append((key, value, kt, vt))
    for cid, name in con.execute("select id, name from config where api = 'config.Enum'"):
        values, out_vt, in_vt = [], None, None
        for key, value, kt, vt in sorted(entries.get(cid, []), key=lambda e: (len(e[0] or ""), e[0])):
            in_vt, out_vt = kt, vt
            k = int(key) if key is not None and key.lstrip("-").isdigit() else key
            if vt in REF and value not in (None, "-1"):
                v = {"__ref": REF[vt], "id": int(value)}
            elif value is not None and value.lstrip("-").isdigit():
                v = int(value)
            else:
                v = value
            values.append([k, v])
        rows[cid] = (name, {"id": cid, "configName": name, "typeName": "Enum", "inputValueType": in_vt,
                            "outputValueType": out_vt, "valueCount": len(values), "values": values})
    return rows


def quests():
    rows = {}
    for r in (json.load(open(QUESTS, encoding="utf-8")) or {}).get("rows") or []:
        cid = r.get("configID")
        if cid is None:
            continue
        rows[cid] = (r["questConfig"], {
            "id": cid, "configName": r["questConfig"], "typeName": "Quest", "name": r.get("title"),
            "isMembers": bool(r.get("members")), "questPoints": r.get("questPoints"),
            "difficulty": r.get("difficulty"), "preReqQuestPoints": r.get("preReqQuestPoints"),
            "sortName": r.get("sortName") or r.get("title"),
            # var with start and end
            "questVar": {"varId": r.get("varId"), "startState": r.get("start"), "endState": r.get("complete")}
            if r.get("varId") is not None else None,
        })
    return rows


def dbrow(cid, name, display, data):
    """A DB row with its columns: types and value tuples by column id."""
    row = {"id": cid, "configName": name, "typeName": "DBRow"}
    cols = (data.get("columns") or {}).get("columns") or []
    if data.get("table") is not None:
        row["tableID"] = data["table"]
    if cols:
        row["columns"] = {c["id"]: {"types": c.get("types") or [], "values": c.get("values") or []} for c in cols}
    return row


def invs(con):
    return {i: (n, {"id": i, "configName": n, "typeName": "Inv", "size": s})
            for i, n, s in con.execute("select inv_id, name, size from inv")}


def var_rows(con, domain):
    bits = {i: (b, m, s) for i, b, m, s in con.execute(
        "select id, base_id, mask, shift from varbit where domain = ?", (domain,))}
    out = {}
    for cid, name in con.execute("select id, name from config where api = ?", ("var." + domain,)):
        row = {"id": cid, "configName": name, "typeName": domain, "isVarBit": cid in bits}
        if cid in bits:
            row["baseId"], row["varBitMask"], row["shift"] = bits[cid]
        out[cid] = (name, row)
    return out


MAKERS = {"Obj": obj, "NPC": npc, "DBRow": dbrow}
VAR_DOMAINS = ("VarPlayer", "VarClient")


def rows_for(con, kind):
    if kind == "Enum":
        return enums(con)
    if kind == "Quest":
        return quests()
    if kind == "Inv":
        return invs(con)
    if kind in VAR_DOMAINS:
        return var_rows(con, kind)
    make = MAKERS.get(kind) or plain(kind)
    out = {}
    for cid, name, display, data in con.execute(
            "select id, name, display, data from config where api = ?", ("config." + kind,)):
        out[cid] = (name, make(cid, name, display, json.loads(data) if data else {}))
    return out


def write(out_dir, kind, con):
    path = os.path.join(out_dir, kind + ".lua")
    # rebuilt when any source is newer
    sources = [DB, os.path.abspath(__file__)] + ([QUESTS] if kind == "Quest" else [])
    newest = max(os.path.getmtime(s) for s in sources if os.path.exists(s))
    if os.path.exists(path) and os.path.getmtime(path) >= newest:
        return path, False
    rows = rows_for(con, kind)
    with open(path + ".tmp", "w", encoding="utf-8", newline="\n") as f:
        f.write("return {byName={")
        f.write(",".join("[%s]=%d" % (lua(n), i) for i, (n, _) in rows.items() if n))
        f.write("},rows={")
        f.write(",".join("[%d]=%s" % (i, lua(lua(r))) for i, (_, r) in rows.items()))
        f.write("}}\n")
    os.replace(path + ".tmp", path)
    return path, True


def main():
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    con = sqlite3.connect("file:%s?mode=ro" % DB.replace("\\", "/"), uri=True)
    for kind in sys.argv[2:]:
        path, made = write(out_dir, kind, con)
        print("%s %s" % ("made" if made else "kept", path))


main()
