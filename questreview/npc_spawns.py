"""Builds the fake client's npc spawns for Quest_Helper's tests.

    python questreview/npc_spawns.py <npc-coords csv> <out csv>

Starts from a spawn list (npc_id, name, x, y, plane, ...), keeps the rows whose
id and name agree with the live cache, and swaps in what the game showed
wherever rec-world.jsonl recorded the npcs round the player, when there is one.
"""

import csv
import json
import sqlite3
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from rs3mcp.common import DB as LIVE_DB, ROOT as DATA  # noqa: E402

RECORDED = Path(DATA) / "rec-world.jsonl"

# listing reach in tiles, measured
REACH = 32
# instanced copies of the map start here
INSTANCE_X = 6400
NO_CHILD = 65535


def load_cache():
    db = sqlite3.connect(f"file:{LIVE_DB}?mode=ro", uri=True)
    names, sizes, parents = {}, {}, {}
    for npc_id, display, data in db.execute("select id, display, data from config where type='npcs'"):
        d = json.loads(data) if data else {}
        names[npc_id] = display or ""
        sizes[npc_id] = d.get("size") or 1
        for key in ("morphs", "morphsWide"):
            morphs = d.get(key) or {}
            for child in (morphs.get("ids") or []) + [morphs.get("fallback")]:
                if child is not None and child != NO_CHILD:
                    parents.setdefault(child, set()).add(npc_id)
    return names, sizes, parents


def load_snapshots():
    snaps = []
    if not RECORDED.exists():
        return snaps
    for line in RECORDED.open(encoding="utf-8"):
        d = json.loads(line)
        if d.get("kind") != "npcs" or d["player"][0] >= INSTANCE_X:
            continue
        x, z, level = d["player"][:3]
        npcs = [dict(zip(d["columns"], row)) for row in d["rows"]]
        snaps.append({"x": x, "z": z, "level": level, "npcs": npcs})
    # newest look wins
    return snaps[::-1]


def inside(snap, x, z, level):
    return level == snap["level"] and max(abs(x - snap["x"]), abs(z - snap["z"])) <= REACH


def from_list(path, names, sizes, parents, snaps, stats):
    out = []
    for r in csv.DictReader(open(path, encoding="utf-8")):
        npc_id, x, z, level = int(r["npc_id"]), int(r["x"]), int(r["y"]), int(r["plane"])
        if npc_id not in names:
            stats["dropped, id not in the cache"] += 1
            continue
        if names[npc_id].lower() != r["name"].lower():
            stats["dropped, name differs from the cache"] += 1
            continue
        if any(inside(s, x, z, level) for s in snaps):
            stats["dropped, inside a recorded look"] += 1
            continue
        # child id to its parent
        owners = parents.get(npc_id, set())
        parent = next(iter(owners)) if len(owners) == 1 else npc_id
        stats["child mapped to its parent" if parent != npc_id else "own parent"] += 1
        if len(owners) > 1:
            stats["child of several parents, kept as its own"] += 1
        out.append((npc_id, parent, x, z, level, sizes[npc_id], names[npc_id]))
    return out


def from_snapshots(snaps, sizes, stats):
    out = []
    for i, snap in enumerate(snaps):
        for n in snap["npcs"]:
            if any(inside(newer, n["x"], n["z"], n["level"]) for newer in snaps[:i]):
                continue
            stats["added from a recorded look"] += 1
            out.append((n["id"], n["parent"], n["x"], n["z"], n["level"], sizes.get(n["id"], 1), n["name"] or ""))
    return out


def main():
    source, target = sys.argv[1:3]
    names, sizes, parents = load_cache()
    snaps = load_snapshots()
    stats = Counter()
    rows = from_list(source, names, sizes, parents, snaps, stats) + from_snapshots(snaps, sizes, stats)

    unique, seen = [], set()
    for row in rows:
        key = (row[0], row[2], row[3], row[4])
        if key in seen:
            stats["dropped, same npc on the same tile"] += 1
            continue
        seen.add(key)
        unique.append(row)
    unique.sort(key=lambda row: (row[4], row[2], row[3], row[0]))

    with open(target, "w", encoding="utf-8", newline="\n") as f:
        f.write("id,parent,x,z,level,size,name\n")
        for row in unique:
            f.write(",".join(str(v) for v in row) + "\n")
    for k, v in sorted(stats.items()):
        print(f"{v:6}  {k}")
    print(f"{len(unique):6}  spawns written to {target}")


if __name__ == "__main__":
    main()
