"""Builds the fake client's param tables for Quest_Helper's tests.

    python questreview/fake_params.py <Quest_Helper checkout>

Writes tests/fake/vocab/Param.csv, every param type as id,NAME,VALUETYPE,DEFAULT,
and tests/fake/data/obj-params.csv, the item values of only the params the
checkout's lua names. Every item param together runs to 380k rows.
"""

import json
import re
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from rs3mcp.common import DB as LIVE_DB  # noqa: E402

NAMED = re.compile(r"config\.Param\.([A-Z0-9_]+)")


def named_params(checkout):
    names = set()
    for folder in ("quests", "src"):
        for path in (checkout / folder).rglob("*.lua"):
            names.update(NAMED.findall(path.read_text(encoding="utf-8")))
    return sorted(names)


def param_types(db):
    rows = []
    for pid, name, data in db.execute("select id, name, data from config where type='params' order by id"):
        if not name:
            continue
        kind = json.loads(data or "{}").get("type", {})
        default = kind.get("defaultString", kind.get("defaultInt", ""))
        rows.append((pid, name, kind.get("varType", -1), default))
    return rows


def obj_params(db, wanted):
    rows = []
    for oid, data in db.execute("select id, data from config where type='items' order by id"):
        params = json.loads(data or "{}").get("params") or {}
        for name, pid in wanted:
            value = params.get(str(pid))
            if value is not None:
                rows.append(f"{oid},{name},{value}")
    return rows


def main():
    checkout = Path(sys.argv[1])
    db = sqlite3.connect(LIVE_DB)
    types = param_types(db)
    ids = {name: pid for pid, name, _, _ in types}

    named = named_params(checkout)
    unknown = [name for name in named if name not in ids]
    if unknown:
        sys.exit(f"not params in the cache: {', '.join(unknown)}")

    vocab = checkout / "tests" / "fake" / "vocab" / "Param.csv"
    vocab.write_text("".join(f"{pid},{name},{kind},{default}\n" for pid, name, kind, default in types), encoding="utf-8", newline="\n")

    rows = obj_params(db, [(name, ids[name]) for name in named])
    out = checkout / "tests" / "fake" / "data" / "obj-params.csv"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("# covers " + " ".join(named) + "\n" + "".join(row + "\n" for row in rows), encoding="utf-8", newline="\n")
    print(f"{len(types)} param types, {len(rows)} item values for {len(named)} params")


if __name__ == "__main__":
    main()
