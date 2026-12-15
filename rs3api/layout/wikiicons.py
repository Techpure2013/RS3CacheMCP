"""Item icons for the design page, off runescape.wiki, one request a second.

The client draws inventory icons from 3D models, so the cache has no picture of an item. The wiki's
inventory icons are renders of the same models.

    python -m rs3api.layout.wikiicons dump.json items.json

Courtesy (Techpure, 2026-08-29): sequential, one second apart, a User-Agent saying what this is,
nothing fetched twice, and a 429 stops the run.
"""

import json
import os
import subprocess
import sys
import time
import urllib.parse

from rs3mcp import common

OUT = os.path.join(common.ROOT, "client", "icons")
AGENT = "rs3-plugin-design-preview/1.0 (local layout preview of a RuneScape plugin; a few icons, cached)"


def shown(dump):
    """(object id, quantity) for every item slot in a layout dump."""
    tree = json.load(open(dump, encoding="utf-8"))
    out = []

    def walk(n):
        p = n["props"]
        if isinstance(p.get("associatedObjectID"), int) and p["associatedObjectID"] > 0:
            out.append((p["associatedObjectID"], p.get("associatedObjectQuantity") or 1))
        for k in n["kids"]:
            walk(k)
    walk(tree)
    return out


def picture(stacks, qty):
    """The stack threshold whose picture a count shows, or None for an item with one picture."""
    if not stacks:
        return None
    best = 1
    for n in stacks:
        if n <= qty:
            best = n
    return best


def icon_file(objId, stacks, qty):
    n = picture(stacks, qty)
    return "%d.png" % objId if n is None else "%d_%d.png" % (objId, n)


def cache_name(objId):
    import sqlite3
    db = sqlite3.connect(os.path.join(common.ROOT, "rs3-cache.db"))
    row = db.execute("select data from config where type = 'items' and id = ?", (objId,)).fetchone()
    return json.loads(row[0]).get("name") if row and row[0] else None


def fetch(name, path):
    url = "https://runescape.wiki/w/Special:FilePath/" + urllib.parse.quote(name.replace(" ", "_") + ".png")
    r = subprocess.run(["curl", "-sSL", "-A", AGENT, "-o", path, "-w", "%{http_code}", url],
                       capture_output=True, text=True, timeout=60)
    return r.stdout.strip()


def wanted(dump, items_json):
    """{file: wiki name} for every picture the dump's slots show."""
    rows = {int(k): v for k, v in json.load(open(items_json, encoding="utf-8")).items()}
    out = {}
    for objId, qty in shown(dump):
        row = rows.get(objId, {})
        if row.get("noteOf"):
            # a note draws its item, one of it
            base = row["noteOf"]
            out["%d.png" % base] = cache_name(base)
            continue
        name = row.get("name") or cache_name(objId)
        n = picture(row.get("stacks"), qty)
        out[icon_file(objId, row.get("stacks"), qty)] = name if n is None else "%s %d" % (name, n)
    return out


def run(dump, items_json):
    os.makedirs(OUT, exist_ok=True)
    got, missing = 0, []
    for file, name in sorted(wanted(dump, items_json).items()):
        path = os.path.join(OUT, file)
        if os.path.exists(path):
            got += 1
            continue
        if not name:
            missing.append((file, "no name"))
            continue
        code = fetch(name, path)
        time.sleep(1)
        if code == "429":
            os.remove(path)
            print("429 from the wiki, stopping")
            break
        if code != "200":
            if os.path.exists(path):
                os.remove(path)
            missing.append((file, name, code))
            continue
        got += 1
    return got, missing


if __name__ == "__main__":
    ok, missing = run(sys.argv[1], sys.argv[2])
    print(ok, "icons on disk")
    for m in missing:
        print("  missing", m)
