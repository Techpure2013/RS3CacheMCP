"""
The drops table in rs3-cache.db: a monster's wiki drop lines, their rolls worked out, filled on demand.

drop_page holds one row per page asked about; drop_line one row per line per version, with the roll it
belongs to (grp, counted from 0 within the version) and that roll's kind. The rate is an exact
fraction, num/den.

Tools open the database read-only, so this writes through a connection of its own. rs3 rebuild swaps
in a whole new database file and the rows go with it; they come back the next time a page is asked
for, from the page in the wiki store, without asking the wiki again.
"""

import json
import sqlite3
import time
from fractions import Fraction

from . import common, wiki, wikidrops

SCHEMA = (
    "create table if not exists drop_page (page text primary key, name text, rates text, kills integer, "
    "npcs text, skipped text, stored integer)",
    "create table if not exists drop_line (page text, version text, grp integer, kind text, item text, "
    "obj integer, num integer, den integer, lo real, hi real, noted integer, rolls integer, notes text)",
    "create index if not exists drop_line_page on drop_line (page, version, grp)",
)


def _conn(db=None):
    conn = sqlite3.connect(db or common.DB, timeout=15)
    for sql in SCHEMA:
        conn.execute(sql)
    # columns added after the table first shipped
    have = {row[1] for row in conn.execute("pragma table_info(drop_line)")}
    for name, kind in (("source", "text"), ("piles", "integer"), ("threshold", "integer"),
                       ("inorder", "integer"), ("guess", "text")):
        if name not in have:
            conn.execute("alter table drop_line add column %s %s" % (name, kind))
    return conn


def _versions(model):
    names = []
    for line in model["lines"]:
        if line["version"] and line["version"] not in names:
            names.append(line["version"])
    return names or [""]


def store(model, db=None):
    """Write a page's lines for every version, replacing what was there."""
    page, rows, faults = model["page"], [], {}
    for version in _versions(model):
        lines = wikidrops.lines_for(model, version)
        grps, faults[version] = wikidrops.groups(lines)
        for g, grp in enumerate(grps):
            for i in grp["lines"]:
                line = lines[i]
                ids = wiki._resolve(line["item"])
                rows.append((page, version, g, grp["kind"], line["item"], ids[0] if ids else None,
                             line["p"].numerator, line["p"].denominator, line["low"], line["high"],
                             int(line["noted"]), line["rolls"],
                             json.dumps(line["notes"]) if line["notes"] else None, line["table"],
                             line.get("piles", 1), line.get("threshold"), line.get("order"), line.get("guess")))
    skipped = {"notRolled": model["notRolled"], "unread": model["unread"],
               "faults": {v: f for v, f in faults.items() if f}, "rules": wikidrops.RULES,
               "versionRates": model.get("versionRates") or {},
               "piles": {"count": model.get("piles", 1), "from": model.get("pilesFrom")}}
    conn = _conn(db)
    try:
        with conn:
            conn.execute("delete from drop_line where page = ?", (page,))
            conn.executemany("insert into drop_line (page, version, grp, kind, item, obj, num, den, lo, hi, noted, "
                             "rolls, notes, source, piles, threshold, inorder, guess) values (%s)" % ",".join("?" * 18),
                             rows)
            conn.execute("insert or replace into drop_page values (?,?,?,?,?,?,?)",
                         (page, model["name"], model["rates"]["from"], model["rates"].get("kills"),
                          json.dumps({str(k): v for k, v in model["npcs"].items()}), json.dumps(skipped),
                          int(time.time())))
    finally:
        conn.close()


def read(page, db=None):
    """A stored page, {page, name, rates, kills, npcs, skipped, versions: {version: [{kind, lines}]}}, or
    None when it isn't stored."""
    conn = _conn(db)
    try:
        head = conn.execute("select name, rates, kills, npcs, skipped from drop_page where page = ?",
                            (page,)).fetchone()
        if head is None:
            return None
        versions = {}
        for row in conn.execute("select version, grp, kind, item, obj, num, den, lo, hi, noted, rolls, notes, source, "
                                "piles, threshold, inorder, guess from drop_line where page = ? "
                                "order by version, grp, rowid", (page,)):
            groups = versions.setdefault(row[0], [])
            while len(groups) <= row[1]:
                groups.append({"kind": row[2], "lines": []})
            groups[row[1]]["lines"].append({
                "item": row[3], "obj": row[4], "p": Fraction(row[5], row[6]), "lo": row[7], "hi": row[8],
                "noted": bool(row[9]), "rolls": row[10], "notes": json.loads(row[11]) if row[11] else [],
                "source": row[12], "piles": row[13] or 1, "threshold": row[14], "order": row[15],
                "guess": row[16]})
    finally:
        conn.close()
    return {"page": page, "name": head[0], "rates": head[1], "kills": head[2],
            "npcs": {int(k): v for k, v in json.loads(head[3]).items()},
            "skipped": json.loads(head[4]), "versions": versions}


def ensure(page, db=None, fetch=None):
    """A page's stored table, filled from the wiki store (or the wiki) first when it isn't there or was
    grouped under older rules."""
    got = read(page, db)
    if got is not None and got["skipped"].get("rules") == wikidrops.RULES:
        return got
    model = wikidrops.page_model(page, fetch)
    if model is None or not model["lines"]:
        return None
    store(model, db)
    return read(page, db)


def flat(groups):
    """Stored groups as wikidrops' (lines, groups), for its chance sums."""
    lines, grps = [], []
    for g in groups:
        idx = []
        for line in g["lines"]:
            idx.append(len(lines))
            lines.append(line)
        grps.append({"kind": g["kind"], "lines": idx})
    return lines, grps
