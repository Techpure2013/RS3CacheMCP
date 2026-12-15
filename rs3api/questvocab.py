"""Write the gameval name lists the QuestHelper CI checker validates against.

    python rs3api/questvocab.py <quest-helper>/scripts/questcheck/vocab

Each list is sorted and front coded: the first byte of a line says how many
characters it shares with the line above, the rest is what changed. Sorted
gameval names repeat their prefixes heavily, so that is a third of the plain
text and still a plain diff when a game update adds a name.
"""

import re
import sqlite3
import sys
from pathlib import Path

DB = Path(__file__).resolve().parent.parent / "data" / "rs3-cache.db"
TYPINGS = Path(__file__).resolve().parent.parent / "data" / "api-typings"

SOURCES = {
    "Loc": "objects",
    "Obj": "items",
    "NPC": "npcs",
    "Interface": "interfaces",
    "Font": "Font",
    "Inv": "Inv",
    "StyleSheet": "StyleSheet",
    "Quest": "Quest",
    "VarPlayer": "VarPlayer",
    "VarClient": "VarClient",
}

MAX_SHARED = 35


def encode(names):
    out, prev = [], ""
    for name in names:
        n = 0
        while n < len(prev) and n < len(name) and prev[n] == name[n] and n < MAX_SHARED:
            n += 1
        out.append(chr(48 + n) + name[n:])
        prev = name
    return out


def write(path, table, names):
    body = "\n".join(["questcheck-vocab 1 %s %d" % (table, len(names))] + encode(names))
    path.write_text(body + "\n", encoding="utf-8", newline="\n")
    return path.stat().st_size


def enum_members():
    """Fully qualified members of every client enum, from the generated typings."""
    found = []
    for path in sorted(TYPINGS.glob("*.lua")):
        text = path.read_text(encoding="utf-8", errors="replace")
        for m in re.finditer(r"---@enum\s+[\w.]+\s*\n([\w.]+)\s*=\s*\{(.*?)\n\}", text, re.S):
            name, body = m.group(1), m.group(2)
            for key in re.findall(r"([A-Z][A-Z0-9_]*)\s*=", body):
                found.append(name + "." + key)
    return sorted(set(found))


def main(out_dir):
    con = sqlite3.connect(DB)
    out_dir.mkdir(parents=True, exist_ok=True)
    total = 0

    for table, kind in SOURCES.items():
        rows = con.execute(
            "SELECT DISTINCT name FROM config WHERE type = ? AND name IS NOT NULL AND name <> ''",
            (kind,),
        )
        names = sorted(r[0] for r in rows)
        if not names:
            raise SystemExit("no names for %s (cache type %s)" % (table, kind))
        total += write(out_dir / (table + ".txt"), table, names)
        print("%-10s %7d names" % (table, len(names)))

    rows = con.execute("SELECT DISTINCT name FROM varbit WHERE name IS NOT NULL AND name <> ''")
    names = sorted(r[0] for r in rows)
    total += write(out_dir / "VarBit.txt", "VarBit", names)
    print("%-10s %7d names" % ("VarBit", len(names)))

    names = enum_members()
    if not names:
        raise SystemExit("no enums found in %s" % TYPINGS)
    total += write(out_dir / "Enum.txt", "Enum", names)
    print("%-10s %7d names" % ("Enum", len(names)))

    built = con.execute("SELECT v FROM meta WHERE k = 'built'").fetchone()
    (out_dir / "SOURCE.txt").write_text(
        "game cache read %s\n" % (built[0] if built else "unknown"), encoding="utf-8", newline="\n"
    )
    print("%-10s %7.1f KB" % ("total", total / 1024))


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "."))
