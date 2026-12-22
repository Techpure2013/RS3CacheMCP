"""Quests: which var tracks one, and at what values it starts and completes.

Read from the database's Quest rows (specs/Quest.ops), so a rebuild after an update brings them up to
date. A database built before those were read falls back to quests.json, a pull off a running client.
"""

import io
import json
import os
import re

from rs3mcp.common import connect

TABLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "quests.json")


def _tile(packed):
    return {"level": packed >> 28, "x": packed >> 14 & 0x3FFF, "z": packed & 0x3FFF}


def from_cache():
    """Every quest in the database, in the row shape of quests.json. Empty when it has none decoded."""
    try:
        c = connect()
        found = [(r["id"], r["name"], json.loads(r["data"])) for r in c.execute(
            "select id, name, data from config where type = 'Quest' and data > ''")]
        # varbits go by -(id + 1) here
        track = {i: [dict(v, id=v["var"]) for v in q.get("varps", ())]
                 + [dict(v, id=-v["var"] - 1) for v in q.get("varbits", ())] for i, _, q in found}
        ids = [v["id"] for vs in track.values() for v in vs]
        marks = ",".join("?" * len(ids))
        named = dict(c.execute("select id, name from config where type = 'VarPlayer' and id in (%s)" % marks,
                               ids).fetchall())
        bits = {r["id"]: r for r in c.execute(
            "select id, base_name, base_id, mask from varbit where id in (%s)" % marks, ids)}
    except Exception:
        return []
    # the newest quests have a code name only in the pull
    pulled = {r["configID"]: r["questConfig"] for r in shipped()}
    config = {i: name or pulled.get(i) for i, name, _ in found}
    out = []
    for i, _, q in found:
        row = {"title": q.get("name"), "sortName": q.get("sortName") or q.get("name"),
               "questConfig": config[i], "configID": i, "members": bool(q.get("members")),
               "questPoints": q.get("questPoints", 0), "difficulty": str(q.get("difficulty", 0)),
               "preReqQuests": [config.get(n) or n for n in q.get("quests", ())],
               "preReqSkills": [{"skill": str(s["skill"]), "level": s["level"]} for s in q.get("skills", ())],
               "preReqQuestPoints": q.get("needPoints", 0),
               "startCoords": [_tile(p) for p in q.get("starts", ())]}
        for v in track[i][:1]:
            bit = bits.get(v["id"])
            # a whole var is its own base
            base = (bit["base_name"], bit["base_id"], bit["mask"]) if bit else (named.get(v["id"]), v["id"], None)
            row.update(var=named.get(v["id"]), varId=v["id"], start=v["start"], complete=v["complete"],
                       isVarBit=v["id"] < 0, baseVar=base[0], baseVarId=base[1], mask=base[2])
        out.append(row)
    return out


def shipped():
    try:
        return (json.load(io.open(TABLE, encoding="utf-8")) or {}).get("rows") or []
    except (OSError, ValueError):
        return []


def rows():
    return from_cache() or [dict(r, source="quests.json, not the game: run rs3 rebuild") for r in shipped()]


def _norm(s):
    return re.sub(r"[^a-z0-9]", "", str(s or "").lower())


def _shift(mask):
    return (mask & -mask).bit_length() - 1 if mask else 0


def _answer(r):
    out = {"title": r.get("title") or r.get("sortName"),
           "configName": r.get("questConfig"), "configID": r.get("configID")}
    if r.get("varId") is not None:
        out["var"] = {"name": r.get("var"), "id": r["varId"],
                      "startsAt": r.get("start"), "completeAt": r.get("complete"),
                      "baseVar": r.get("baseVar"), "baseVarId": r.get("baseVarId"),
                      "mask": r.get("mask"), "shift": _shift(r.get("mask") or 0)}
    else:
        out["var"] = None
        out["note"] = "no progression var recorded for this quest"
    for k in ("members", "questPoints", "difficulty", "preReqQuests", "preReqSkills",
              "preReqQuestPoints", "startCoords", "source"):
        if r.get(k) is not None:
            out[k] = r[k]
    return out


def tool_quest(args):
    name = str(args.get("name") or "").strip()
    if not name:
        raise ValueError("give a quest title, config name, or config id")
    key = _norm(name)
    every = rows()

    exact = [r for r in every
             if key in (_norm(r.get("title")), _norm(r.get("sortName")),
                        _norm(r.get("questConfig")), _norm(r.get("var")), _norm(r.get("baseVar")))]
    if exact:
        return _answer(next((r for r in exact if r.get("varId") is not None), exact[0]))
    if name.lstrip("-").isdigit():
        want = int(name)
        for r in every:
            if r.get("configID") == want:
                return _answer(r)
    loose = [r for r in every if key and (key in _norm(r.get("title"))
                                          or key in _norm(r.get("questConfig")))]
    if len(loose) == 1:
        return _answer(loose[0])
    if loose:
        return {"found": len(loose), "did_you_mean":
                [{"title": r.get("title"), "configName": r.get("questConfig")} for r in loose[:20]]}
    return {"found": 0, "note": "no quest by that title, config name or var"}


def tool_quest_var(args):
    v = args.get("var")
    if v is None:
        raise ValueError("give a var id or a var name")
    hits = []
    for r in rows():
        if str(v).lstrip("-").isdigit():
            n = int(v)
            if n in (r.get("varId"), r.get("baseVarId")) or r.get("varId") == -n:
                hits.append(r)
        elif _norm(v) in (_norm(r.get("var")), _norm(r.get("baseVar"))):
            hits.append(r)
    return {"found": len(hits), "quests": [_answer(r) for r in hits[:20]],
            "note": "A quest varbit is a slice of a shared var, so one base var id can carry "
                    "several quests. Only the base var transmits."}


TOOLS = [
    {"name": "rs3_quest", "fn": tool_quest,
     "description": "One quest by title, config name or config id: its cache id, and the var that "
                    "tracks it with the values it starts and completes at, plus the base var, mask "
                    "and shift the bits sit at. rs3_quest_var answers the other direction.",
     "inputSchema": {"type": "object", "required": ["name"], "properties": {
         "name": {"type": "string", "description": "title, config name, var name, or config id"}}}},
    {"name": "rs3_quest_var", "fn": tool_quest_var,
     "description": "Which quest a var belongs to, from a varbit id, a base var id, or a var name. "
                    "Answers the other direction from rs3_quest.",
     "inputSchema": {"type": "object", "required": ["var"], "properties": {
         "var": {"type": "string",
                 "description": "var id (negative for a varbit) or name, as rs3_var returns"}}}},
]
