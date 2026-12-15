"""
Rates for drop lines the wiki gives only a word: Common, Uncommon, Rare or Very rare.

The words are Module:DropsLine's bands, cut at 1/16, 1/64 and 1/256, so a word alone pins a rate to
within 4x at best, and Very rare not at all. But monsters share items, and the wiki rates most of
them somewhere. A worded line takes the item's rate from the rated page that shares the most items
with this one, if that rate falls inside the word's band. Without one it takes the band's median
over monsters' own drops, which hardly moves with level.

Measured 2026-12-10 on the 150 newest monster pages, each guessed from older pages only: 68% of
lines within 2x of the wiki's rate, against 48% for the word alone. Common, Uncommon and Rare lines
land within 2x 80 to 94% of the time, Very rare 53%: a new boss's own uniques have nothing to copy.

The rated lines come from `python rs3mcp/wikiharvest.py droplines`. Before that runs, every guess is
the band median.
"""

import sqlite3
from collections import Counter, defaultdict
from fractions import Fraction

from . import wiki

FLOOR = {"common": Fraction(1, 16), "uncommon": Fraction(1, 64), "rare": Fraction(1, 256), "very rare": Fraction(0)}
TOP = {"common": Fraction(1), "uncommon": Fraction(1, 16), "rare": Fraction(1, 64), "very rare": Fraction(1, 256)}
# own-line medians, measured 2026-12-10
MEDIAN = {"common": Fraction(1, 11), "uncommon": Fraction(1, 32), "rare": Fraction(1, 128),
          "very rare": Fraction(1, 9952)}
_STORED = {}


def index(rows):
    """(page, item, rate) rows as {rates: page -> item -> rate, holders: item -> sorted pages}."""
    rates, holders = defaultdict(dict), defaultdict(set)
    for page, item, p in rows:
        rates[page].setdefault(item.lower(), p)
        holders[item.lower()].add(page)
    return {"rates": rates, "holders": {k: sorted(v) for k, v in holders.items()}}


def stored():
    """The harvested combat lines, read once a process."""
    if "index" not in _STORED:
        try:
            rows = wiki._db().execute("select page, item, num, den from dropline where combat = 1 and rdt = 0 "
                                      "and num is not null and num < den").fetchall()
        except sqlite3.OperationalError:
            rows = []
        _STORED["index"] = index((page, item, Fraction(num, den)) for page, item, num, den in rows)
    return _STORED["index"]


def fill(page, lines, idx=None):
    """Gives each worded line a guessed p, and a guess saying where it came from."""
    idx = idx or stored()
    worded = [line for line in lines if line["p"] is None and line["rarity"].strip().lower() in MEDIAN]
    mine = {line["item"].lower() for line in lines}
    overlap = Counter(other for name in mine for other in idx["holders"].get(name, ()) if other != page)
    for line in worded:
        band, key = line["rarity"].strip().lower(), line["item"].lower()
        best, shared = None, 0
        for other in idx["holders"].get(key, ()):
            p = idx["rates"][other][key]
            if other != page and overlap[other] > shared and FLOOR[band] <= p < TOP[band]:
                best, shared = (other, p), overlap[other]
        if best:
            line["p"], line["guess"] = best[1], "as on %s, sharing %d item%s" % (
                best[0], shared, "" if shared == 1 else "s")
        else:
            line["p"], line["guess"] = MEDIAN[band], "the %s median" % line["rarity"].strip()
