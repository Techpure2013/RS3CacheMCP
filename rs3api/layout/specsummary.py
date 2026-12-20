"""What a spec dump holds: the parts under each root, and the visible ones by type.

    python rs3api/layout/specsummary.py data/client/live/spec/<name>.json
"""

import collections
import json
import sys

TYPES = {0: "Layer", 3: "Rectangle", 4: "Text", 5: "Sprite", 6: "Model", 9: "Line"}


def main(path):
    spec = json.load(open(path, encoding="utf-8"))
    for key, part in spec["parts"].items():
        if not isinstance(part, dict) or not part.get("rows"):
            print(key, "no rows:", part)
            continue
        cols = part["columns"]
        rows = [dict(zip(cols, r)) for r in part["rows"]]
        print("%s: %d parts, %d visible, taken %s" % (key, len(rows), sum(r["visible"] for r in rows), spec["taken"]))
        kinds = collections.Counter(TYPES.get(r["type"], "type %s" % r["type"]) for r in rows if r["visible"])
        print("  visible by type:", dict(kinds))
        for r in rows:
            if r["depth"] == 1:
                below = 0
                print("  root %s:%s:%s type %-9s at %4d,%-4d %4dx%-4d %s %r" % (
                    r["static"], r["category"], r["dynamic"], TYPES.get(r["type"], r["type"]), r["gx"], r["gy"],
                    r["w"], r["h"], "shown" if r["visible"] else "hidden", (r["text"] or "")[:30]))


if __name__ == "__main__":
    main(sys.argv[1])
