"""
Drop Log's saved kills and drops, read from the game client's PluginData.db without changing it.

Drop Log keeps everything in the client's plugin store, a sqlite table
DataStore(PluginID, Key, Type, Value). What it holds, checked on a save and in Drop Log 2.0's
source (engine/persistence.lua, engine/lootsave.lua, core/store.lua):

- a value is bytes ending in a NUL, holding JSON in which every table is a list of {key, value}
  pairs and every number a float
- keys end in the character, dropLog_op__tech. 2.0 splits a big value into key_part1,
  key_part2... under a head {savedInPieces, list}
- dropLog_<char>: per NPC id, kills, and per item id timesSeen, the kills that dropped it, which
  goes up once per kill however many stacks land. Every version of Drop Log has it
- killLog_<char>, 2.0 only: a row per kill, {m, name, s, ss}, every kill kept, in order
- lootLog_<char>: a row per drop, {objId, name, count, m, k, s, ss}. k is its kill's id, and ids
  carry on across sessions. s is the time to 128 seconds, as the client keeps a 32-bit float,
  and ss is the exact second of the day. Older saves have rows with neither k nor ss
"""

import bisect
import json
import os
import re
import shutil
import sqlite3
import tempfile
from pathlib import Path

DAY = 86400
# drops land a tick or two late
SLACK = 5
# kills this close share drops in turn
NEAR = 30


def candidates():
    """Where the client keeps PluginData.db on Windows, live then beta, newest layout first."""
    root = os.environ.get("PROGRAMDATA") or r"C:\ProgramData"
    out = []
    for game in ("RuneScape", "RuneScape-BETA"):
        out.append(os.path.join(root, "Jagex", game, "plugins", "PluginData.db"))
        out.append(os.path.join(root, "Jagex", game, "PluginData.db"))
    return out


def _open(path):
    """Read-only, or a copy when the running client won't let it be opened that way (a lock, or a
    journal a read-only open can't use). Returns (connection, temp dir)."""
    conn = None
    try:
        conn = sqlite3.connect(Path(path).resolve().as_uri() + "?mode=ro", uri=True)
        conn.execute("select count(*) from DataStore").fetchone()
        return conn, None
    except sqlite3.DatabaseError as e:
        if conn is not None:
            conn.close()
        if "no such table" in str(e).lower() or "not a database" in str(e).lower():
            raise ValueError("%s is not a plugin store (%s)" % (path, e))
    tmp = tempfile.mkdtemp(prefix="dropsim-")
    shutil.copyfile(path, os.path.join(tmp, "PluginData.db"))
    return sqlite3.connect(os.path.join(tmp, "PluginData.db")), tmp


def _close(conn, tmp):
    conn.close()
    if tmp:
        shutil.rmtree(tmp, ignore_errors=True)


def _key(k):
    if isinstance(k, float) and k.is_integer():
        return int(k)
    if isinstance(k, str) and re.fullmatch(r"-?\d+", k):
        return int(k)
    return k


def unpack(value):
    """A saved value as plain Python: a {key, value} pair list becomes a list when its keys are the
    numbers 1 to n, otherwise a dict, and whole floats become ints. Drop Log keys its tables by
    tostring(id), so "1" and 2 differ: only a number key makes a list."""
    if isinstance(value, list):
        if not value or not all(isinstance(e, dict) and set(e) == {"key", "value"} for e in value):
            return [unpack(e) for e in value]
        raw = [e["key"] for e in value]
        if all(isinstance(k, (int, float)) and not isinstance(k, bool) for k in raw) \
                and sorted(raw) == list(range(1, len(raw) + 1)):
            return [unpack(e["value"]) for e in sorted(value, key=lambda e: e["key"])]
        return {_key(e["key"]): unpack(e["value"]) for e in value}
    if isinstance(value, float) and value.is_integer():
        return int(value)
    return value


def decode(raw):
    """One stored value, NUL-terminated JSON, as plain Python; None when empty."""
    if raw is None:
        return None
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8", "replace")
    raw = raw.rstrip("\x00").strip()
    return unpack(json.loads(raw)) if raw else None


def _raw(conn, plugin, key):
    row = conn.execute("select Value from DataStore where PluginID = ? and Key = ?", (plugin, key)).fetchone()
    return decode(row[0]) if row else None


def value(conn, plugin, key):
    """A saved table, put back together when 2.0 split it into pieces."""
    head = _raw(conn, plugin, key)
    if isinstance(head, dict) and "savedInPieces" in head:
        count, as_list = int(head["savedInPieces"]), bool(head.get("list"))
    elif head is None and _raw(conn, plugin, key + "_part1"):
        # head lost, pieces kept
        count, as_list = 0, None
        while _raw(conn, plugin, "%s_part%d" % (key, count + 1)):
            count += 1
    else:
        return head
    out = None
    for i in range(1, count + 1):
        piece = _raw(conn, plugin, "%s_part%d" % (key, i))
        if not piece:
            continue
        if out is None:
            out = [] if isinstance(piece, list) else {}
        if isinstance(out, list) and isinstance(piece, list):
            out.extend(piece)
        elif isinstance(out, dict) and isinstance(piece, dict):
            out.update(piece)
    if out is None:
        out = [] if as_list else {}
    return out


def logs(conn):
    """(plugin, character) for every Drop Log in a store; character '' is a log from before Drop
    Log kept one per character."""
    out = set()
    for plugin, key in conn.execute("select PluginID, Key from DataStore where Key like 'dropLog%'"):
        if re.search(r"_part\d+$", key):
            continue
        if key == "dropLog":
            out.add((plugin, ""))
        elif key.startswith("dropLog_"):
            out.add((plugin, key[len("dropLog_"):]))
    return sorted(out)


def character_key(name):
    """A display name as Drop Log keys it: lower case, anything not a letter or digit an underscore."""
    return re.sub(r"[^0-9a-z]", "_", (name or "").lower())


def found(paths=None):
    """(path, plugin, character) for every Drop Log in these stores, by default the usual places."""
    out = []
    for path in paths if paths is not None else [p for p in candidates() if os.path.exists(p)]:
        try:
            conn, tmp = _open(path)
        except ValueError:
            continue
        try:
            out += [(path, plugin, who) for plugin, who in logs(conn)]
        finally:
            _close(conn, tmp)
    return out


def _describe(entry):
    path, plugin, who = entry
    return "%s (%s, in %s)" % (who or "before characters", plugin, path)


def _prefer(entries):
    """Of several stores of one character's log, the current Drop Log's, in the first place looked."""
    if len({e[2] for e in entries}) > 1:
        return entries
    current = [e for e in entries if re.sub(r"[^a-z]", "", e[1].lower()) == "droplog"]
    return (current or entries)[:1]


def load(path=None, character=None):
    """One character's Drop Log. Raises ValueError saying what to pass when it can't pick one."""
    if path and not os.path.exists(path):
        raise ValueError("there is no %s" % path)
    paths = [path] if path else [p for p in candidates() if os.path.exists(p)]
    if not paths:
        raise ValueError("no PluginData.db in the usual places; pass save= with its path")
    every = found(paths)
    if not every:
        raise ValueError("no Drop Log save in %s" % ", ".join(paths))
    entries = every
    if character is not None:
        want = character_key(character)
        entries = [e for e in every if e[2] == want or e[2].strip("_") == want.strip("_")]
        if not entries:
            raise ValueError("no log for %r; there are %s" % (character, "; ".join(map(_describe, every))))
    entries = _prefer(entries)
    if len(entries) > 1:
        raise ValueError("several logs here, so pass character=: %s" % "; ".join(map(_describe, entries)))
    where, plugin, who = entries[0]
    conn, tmp = _open(where)
    try:
        return _read(conn, where, plugin, who)
    finally:
        _close(conn, tmp)


def _int(v):
    return int(v) if isinstance(v, (int, float)) else None


def epoch(row):
    """A saved row's time in seconds since 1970, or None when it was saved without one."""
    s = row.get("s")
    if not isinstance(s, (int, float)) or s <= 0:
        return None
    ss = row.get("ss")
    if isinstance(ss, (int, float)):
        return int((s - ss + DAY // 2) // DAY * DAY + ss)
    return int(s)


def _rows(v):
    return [r for r in v if isinstance(r, dict)] if isinstance(v, list) else []


def _read(conn, path, plugin, who):
    def key(k):
        return k + "_" + who if who else k

    monsters = {}
    for npc, m in (value(conn, plugin, key("dropLog")) or {}).items():
        if not isinstance(m, dict) or not isinstance(npc, int):
            continue
        items = {}
        for obj, it in (m.get("items") or {}).items():
            if isinstance(it, dict):
                items[obj] = {"name": str(it.get("name") or obj), "timesSeen": _int(it.get("timesSeen")) or 0,
                              "totalCount": _int(it.get("totalCount")) or 0}
        monsters[npc] = {"name": str(m.get("name") or npc), "kills": _int(m.get("kills")) or 0, "items": items}
    kills = value(conn, plugin, key("killLog"))
    return {
        "path": path, "plugin": plugin, "character": who, "monsters": monsters,
        "kills": None if kills is None else [
            {"m": _int(r.get("m")), "name": str(r.get("name") or ""), "at": epoch(r)} for r in _rows(kills)],
        "loot": [{"objId": _int(r.get("objId")), "name": str(r.get("name") or ""), "count": _int(r.get("count")) or 0,
                  "m": _int(r.get("m")), "k": _int(r.get("k")), "at": epoch(r),
                  "exact": isinstance(r.get("ss"), (int, float))}
                 for r in _rows(value(conn, plugin, key("lootLog")))],
    }


def kill_sequence(save, npcs):
    """These NPCs' kills in order, numbered from 1, each with what it dropped by item name.

    A kill row carries no id, and a drop row names its kill only by one. So each kill's drops go to
    the latest kill of that monster at or before them, a few seconds either way, and kills close
    together take drops in turn. Returns (kills, drops that found no kill); (None, 0) for a save
    with no kill log or none of these kills in it, or with a drop that has neither a kill id nor an
    exact second, as an older Drop Log's 128 second times put a dozen kills on one."""
    if save["kills"] is None:
        return None, 0
    npcs = set(npcs)
    if not any(row["m"] in npcs for row in save["kills"]):
        return None, 0
    if any(r["k"] is None and not r["exact"] for r in save["loot"] if r["m"] in npcs):
        return None, 0
    kills = []
    for row in save["kills"]:
        if row["m"] in npcs:
            kills.append({"n": len(kills) + 1, "at": row["at"], "drops": {}})
    found_drops = {}
    for row in save["loot"]:
        if row["m"] not in npcs:
            continue
        group = found_drops.setdefault(row["k"] if row["k"] is not None else ("at", row["at"]),
                                       {"at": row["at"], "items": {}})
        if row["at"] is not None and (group["at"] is None or row["at"] < group["at"]):
            group["at"] = row["at"]
        name = row["name"].lower()
        group["items"][name] = group["items"].get(name, 0) + row["count"]
    dated = sorted((k for k in kills if k["at"] is not None), key=lambda k: (k["at"], k["n"]))
    times = [k["at"] for k in dated]
    lost = 0
    for drop in sorted(found_drops.values(), key=lambda d: (d["at"] is None, d["at"] or 0)):
        if drop["at"] is None:
            lost += 1
            continue
        at = bisect.bisect_right(times, drop["at"] + SLACK) - 1
        while at >= 0 and dated[at]["drops"] and dated[at]["at"] >= drop["at"] - NEAR:
            at -= 1
        if at < 0 or dated[at]["drops"] or dated[at]["at"] < drop["at"] - NEAR:
            lost += 1
            continue
        dated[at]["drops"] = drop["items"]
    return kills, lost
