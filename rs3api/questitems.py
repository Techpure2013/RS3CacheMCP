"""Build the quest item table the editor reads, out of the wiki.

    python rs3api/questitems.py [-o <file.json>] [--limit N]

The client knows a quest's vars, prerequisites and start tile. It does not know that Druidic
Ritual wants a vial, so that comes from the wiki's {{Quest details}} items field, matched against
the item names in the cache.

A line that does not resolve is kept as a note with no id. Some of them are prose rather than
items ("Some free inventory spaces"), and inventing an id for those is worse than saying so.
"""

import io
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from rs3mcp import wiki  # noqa: E402  run as a script, rs3cache isn't on the path
from rs3mcp.common import connect  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "rs3mcp", "questitems.json")
QUESTS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                      "rs3mcp", "quests.json")

ARTICLE = re.compile(r"^(a|an|the|some|several|any)\s+", re.I)
PROSE = re.compile(r"\b(you|your|bring|obtain|purchase|buy it|inventory space|following|"
                   r"either|optional|recommended|access)\b", re.I)
NUMBERS = {w: n for n, w in enumerate("zero one two three four five six seven eight nine ten "
                                      "eleven twelve".split())}
NUMBERS.update(a=1, an=1)
SHARED = 15
DOSES = (4, 6, 3, 2, 1)
# "pieces of coal" is filed as coal
UNIT = re.compile(r"^(pieces?|lumps?|bunch(es)?|handfuls?|pinch(es)?|portions?|sets?)\s+of\s+", re.I)
OUTFIT = re.compile(r"^(.*?)\s+(outfit|gear|robes|clothing)s?$", re.I)
QUALIFIER = re.compile(r"^(regular|normal|plain|unnoted|un-noted)\s+", re.I)
# "coins to purchase a boat"
PURPOSE = re.compile(r"\s+(to|for)\s+.*$", re.I)


def item_names():
    """display name, lowercased -> (rank, id, CONFIG_NAME) of the copy a player would bring.

    Quest and event copies share the real item's name ("Climbing boots" is also
    DEATH_CLIMBINGBOOTS_QUEST), so a tradeable copy beats one the cache ties to a quest
    or marks dummy, and the lowest id settles the rest. A name shared by SHARED or more items
    ("Key") only counts when one of them is filed under that very name (COINS).
    """
    best, shared = {}, {}
    for row in connect().execute("select id, display, name, data from config where type='items' "
                                 "and display is not null and display <> ''"):
        data = json.loads(row["data"] or "{}")
        copy = data.get("quests") or data.get("dummy") or re.search(r"FAKE|DUMMY|^RAND_|^CONSTRUCTION_HOUSE_FURNITURE", row["name"] or "")
        rank = (0 if data.get("tradeable") else 1, 1 if copy else 0, row["id"])
        key = row["display"].strip().lower()
        shared[key] = shared.get(key, 0) + 1
        if key not in best or rank < best[key][0]:
            best[key] = (rank, row["id"], row["name"])
    return {k: v for k, v in best.items()
            if shared[k] < SHARED or v[2] == re.sub(r"[^A-Z0-9]+", "_", k.upper()).strip("_")}


def details(text):
    """The {{Quest details}} fields, brace matched by the wiki module's own parser."""
    got = wiki.templates(text, "Quest details")
    return got[0] if got else None


def unlink(s):
    s = re.sub(r"\[\[[^\]|]*\|([^\]]*)\]\]", r"\1", s or "")
    s = re.sub(r"\[\[([^\]]*)\]\]", r"\1", s)
    s = re.sub(r"\{\{[^}]*\}\}", "", s)
    return re.sub(r"'''?", "", s).strip()


def clean(line):
    """One line -> (quantity, name, note)."""
    s = line.strip().lstrip("*").strip()
    s = re.sub(r"\{\{(?:No)?Coins\|([\d,]+)[^}]*\}\}", r"\1 coins", s, flags=re.I)
    s = re.sub(r"\{\{kg\}\}", "kg", s, flags=re.I)
    note = ""
    m = re.search(r"\(([^()]*)\)\s*$", s) or re.search(r"\s+[-–]\s+(.*)$", s)
    if m:
        note = unlink(m.group(1))
        s = s[: m.start()].strip()
    s = re.sub(r"^at least\s+", "", unlink(s), flags=re.I)
    qty = 1
    span = re.match(r"^(\d+)\s*[-–]\s*(\d+)\s+(.*)$", s)
    m = re.match(r"^(\d[\d,]*)\s*[x×]?\s+(.*)$", s)
    w = re.match(r"^(\w+)\s+(.*)$", s)
    if span:
        qty, s = int(span.group(2)), span.group(3).strip()
    elif m:
        qty = int(m.group(1).replace(",", ""))
        s = m.group(2).strip()
    elif w and w.group(1).lower() in NUMBERS:
        qty = NUMBERS[w.group(1).lower()]
        s = w.group(2).strip()
    return qty, s.rstrip(".").strip(), note


def variants(name):
    """Spellings worth trying: as written, without an article or a unit, singular, each side of
    an 'or'."""
    out = []

    def add(v):
        v = v.strip()
        if v and v not in out:
            out.append(v)

    for part in re.split(r"\s+or\s+", name):
        bare = QUALIFIER.sub("", ARTICLE.sub("", part.strip()))
        for v in (part, ARTICLE.sub("", part.strip()), bare, PURPOSE.sub("", bare)):
            for w in (v, UNIT.sub("", v.strip())):
                add(w)
                if w.endswith("s"):
                    add(w[:-1])
                # singular head: ball of wool
                head = re.match(r"^(\w+)s(\s+of\s+.*)$", w)
                if head:
                    add(head.group(1) + head.group(2))
    return out


def links(line, name):
    """Pages linked at the head of the item: [[Bowl (unfired)|unfired bowl]] names Bowl (unfired).
    "Key from the [[Guard]]" links the guard, not the key, so a link more than a word in is left
    out."""
    words = (name or "").lower().split()
    out = []
    for target, shown in re.findall(r"\[\[([^\]|#]+)(?:\|([^\]]*))?\]\]", line or ""):
        first = (shown or target).strip().lower().split()[:1]
        if first and any(w.startswith(first[0]) for w in words[:2]):
            out.append(target.strip())
    return out


def dosed(tried, names):
    """A potion is filed by dose (Prayer potion (4)), fullest first; "Super energy potions" and
    "Guthix balance flask" try the name without the potion word too."""
    stems = [re.sub(r"\s+(potions?|flasks?)$", "", v, flags=re.I) for v in tried]
    for v in tried + stems:
        for dose in DOSES:
            hit = names.get("%s (%s)" % (v.lower(), dose))
            if hit is not None:
                return hit
    return None


def resolve(name, names, targets=(), real=False):
    """(id, CONFIG_NAME, rank) for the best copy any spelling or link target reaches; a tie goes
    to the one written first. real=True turns down a quest or dummy copy."""
    tried = variants(name) + [v for t in targets for v in variants(t)]
    hits = [names[v.lower()] for v in tried if v.lower() in names]
    # dosed potions compete too
    dose = dosed(tried, names)
    hits += [dose] if dose is not None else []
    best = min(hits, key=lambda h: h[0][:2]) if hits else None
    if best is None or (real and best[0][1]):
        return None
    return best[1], best[2], best[0]


def match_key(name):
    """For pairing the two sources: A bucket and Bucket, Iron bars and Iron bar."""
    s = ARTICLE.sub("", (name or "").strip().lower())
    s = re.sub(r"[^a-z0-9]", "", s)
    return s[:-1] if s.endswith("s") else s


LINK = re.compile(r"\[\[([^\]|#]+)(?:\|([^\]]*))?\]\]")


def wearables():
    """(display, slot, rank, id, CONFIG_NAME) for everything worn, quest and dummy copies out."""
    out = []
    for row in connect().execute("select id, display, name, data from config where type='items' "
                                 "and display is not null and display <> ''"):
        data = json.loads(row["data"] or "{}")
        copy = data.get("quests") or data.get("dummy") or re.search(
            r"FAKE|DUMMY|^RAND_", row["name"] or "")
        if data.get("wearSlot") is None or copy:
            continue
        out.append((row["display"].strip().lower(), data["wearSlot"],
                    (0 if data.get("tradeable") else 1, row["id"]), row["id"], row["name"]))
    return out


def outfit(name, worn):
    """'mourner outfit' -> one piece per worn slot of everything called Mourner <piece>, or []
    when fewer than two slots fill."""
    s = UNIT.sub("", ARTICLE.sub("", re.sub(r"\s*\([^()]*\)", "", name).strip()))
    m = OUTFIT.match(s)
    if not m or len(m.group(1)) < 4:
        return []
    stems = {m.group(1).lower(), m.group(1).lower().rstrip("s")}
    best = {}
    for display, slot, rank, oid, config_name in worn:
        if any(display.startswith(stem + " ") for stem in stems):
            if slot not in best or rank < best[slot][0]:
                best[slot] = (rank, oid, config_name)
    return [(oid, config_name) for _, oid, config_name in best.values()] if len(best) > 1 else []


def lines_of(field):
    """A details field's lines, bulleted or not, minus template lines left open."""
    return [b for b in re.split(r"\n|<br\s*/?>", field or "")
            if b.strip() and not re.match(r"^\s*(\{\{[^}]*|\}\}.*)$", b)]


def recommended(field, names):
    """The recommended list is prose ("Prayer restoration such as [[prayer potion]]s"), so each
    line gives the first real item it links; a count at its head is the quantity."""
    out = []
    for b in lines_of(field):
        qty, name, _note = clean(b)
        head = links(re.sub(r"\([^()]*\)\s*$|\s+[-–]\s+.*$", "", b), name)
        for target, shown in LINK.findall(b):
            hit = resolve(shown or target, names, [target], real=True)
            if hit is not None:
                out.append({"id": hit[0], "config": hit[1], "name": unlink(shown or target),
                            "qty": qty if target.strip() in head else 1})
                break
    return collapse(out)


def parts(name, qty):
    """'cosmic rune and 3 air runes' -> [(1, 'cosmic rune'), (3, 'air runes')]."""
    pieces = [p.strip() for p in re.split(r",\s*(?:and\s+)?|\s+and\s+", name) if p.strip()]
    if len(pieces) < 2:
        return [(qty, name)]
    return [(qty, pieces[0])] + [clean(p)[:2] for p in pieces[1:]]


def collapse(items):
    """One row per item, keeping the larger quantity: two spellings can land on one id."""
    out, seen = [], {}
    for item in items:
        key = item.get("config") or item.get("id")
        if key in seen:
            seen[key]["qty"] = max(seen[key]["qty"], item["qty"])
            continue
        seen[key] = item
        out.append(item)
    return out


def item_block(text):
    """The body of `self.itemReqs = { ... }`, matched on braces rather than on indent."""
    m = re.search(r"self\.itemReqs\s*=\s*\{", text)
    if m is None:
        return None
    depth, i = 0, m.end() - 1
    while i < len(text):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[m.end():i]
        i += 1
    return None


def from_classes(folder, names):
    """What the quest classes themselves say, which beats anything scraped.

    A class declares `self.itemReqs = { ... }` as a literal block and names its quest in
    QuestHelper:new(title, configName). Only the block is read, so a step's own requirement is
    left out of the bring-list.
    """
    out = {}
    if not os.path.isdir(folder):
        return out
    for root, _dirs, files in os.walk(folder):
        for fn in files:
            if not fn.endswith(".lua"):
                continue
            text = io.open(os.path.join(root, fn), encoding="utf-8", errors="replace").read()
            m = re.search(r'QuestHelper:new\(\s*"([^"]+)"\s*,\s*"([^"]+)"', text)
            if m is None:
                continue
            title, config_name = m.group(1), m.group(2)
            body = item_block(text)
            if body is None:
                continue

            # every ItemRequirement the class assigns to a field
            assigned = {}
            for fld, name, target, qty in re.findall(
                    r'self\.(\w+)\s*=\s*ItemRequirement:new\(\s*"([^"]+)"\s*,\s*'
                    r'(id\.Obj\.[A-Z0-9_]+|\d+)\s*(?:,\s*(\d+))?', text):
                assigned[fld] = (name, target, qty)

            found = re.findall(r'ItemRequirement:new\(\s*"([^"]+)"\s*,\s*'
                               r'(id\.Obj\.[A-Z0-9_]+|\d+)\s*(?:,\s*(\d+))?', body)
            found += [assigned[f] for f in re.findall(r"self\.(\w+)", body) if f in assigned]

            items, seen = [], set()
            for name, target, qty in found:
                if name in seen:
                    continue
                seen.add(name)
                config = target.split(".")[-1] if target.startswith("id.Obj.") else None
                items.append({"name": name, "config": config,
                              "id": None if config else int(target),
                              "qty": int(qty) if qty else 1})
            if items:
                out[config_name] = {"title": title, "items": items, "notes": [],
                                    "source": "quest class"}
    return out


def quests():
    rows = (json.load(io.open(QUESTS, encoding="utf-8")) or {}).get("rows") or []
    return [(r["questConfig"], r.get("title") or r.get("sortName")) for r in rows
            if (r.get("title") or r.get("sortName"))]


def harvest(limit=None, say=print):
    names = item_names()
    worn = wearables()
    say("%d item names from the cache" % len(names))
    out, pages, lines, got = {}, 0, 0, 0
    todo = quests()[: limit or None]
    for n, (config_name, title) in enumerate(todo, 1):
        text = wiki.wikitext(title) or ""
        fields = details(text)
        if fields is None:
            continue
        pages += 1
        items, notes = [], []
        for b in lines_of(fields.get("items")):
            qty, name, note = clean(b)
            # a heading such as "For fixing the bridge:"
            if not name or name.endswith(":") or name.lower() in ("none", "n/a"):
                continue
            lines += 1
            # judged without a bracketed remark or a purpose
            core = PURPOSE.sub("", re.sub(r"\s*\([^()]*\)", "", name))
            if len(core) > 60 or PROSE.search(core):
                notes.append(name if not note else "%s (%s)" % (name, note))
                continue
            found = [(qty, name, resolve(name, names, links(re.sub(r"\([^()]*\)\s*$|\s+[-–]\s+.*$", "", b), name)))]
            split = parts(name, qty)
            if len(split) > 1:
                each = [(part_qty, part, resolve(part, names)) for part_qty, part in split]
                if all(h for _, _, h in each):
                    found = each
            # linked outfits only, never "pieces of"
            linked = re.search(r"\[\[[^\]]*\b(outfit|gear|robes|clothing)s?\b", b, re.I)
            if found[0][2] is None and linked and not re.match(r"pieces?\s", name, re.I):
                kit = outfit(name, worn)
                found = [(qty, name, piece) for piece in kit] or found
            if found[0][2] is None:
                notes.append(name if not note else "%s (%s)" % (name, note))
                continue
            # "(including the gas mask)"
            extra = re.search(r"\(including (?:the |an? )?([^()]+)\)", name, re.I)
            hit = extra and resolve(extra.group(1), names)
            if hit:
                found.append((qty, extra.group(1), hit))
            got += 1
            for part_qty, part, hit in found:
                items.append({"id": hit[0], "config": hit[1], "name": part, "qty": part_qty,
                              **({"note": note} if note else {})})
        rec = recommended(fields.get("recommended"), names)
        if items or notes or rec:
            out[config_name] = {"title": title, "items": items, "notes": notes,
                                "recommended": rec, "source": "wiki"}
        if n % 25 == 0:
            say("  %d/%d pages, %d items resolved" % (n, len(todo), got))
    say("%d quests with a details template, %d item lines, %d resolved (%.0f%%)"
        % (pages, lines, got, 100.0 * got / lines if lines else 0))
    return out


def main(argv):
    dest = argv[argv.index("-o") + 1] if "-o" in argv else OUT
    limit = int(argv[argv.index("--limit") + 1]) if "--limit" in argv else None
    started = time.time()
    table = harvest(limit)

    classes = argv[argv.index("--classes") + 1] if "--classes" in argv else None
    if classes:
        authored = from_classes(classes, None)
        merged, added, sharpened = 0, 0, 0
        for config_name, got in authored.items():
            seat = table.get(config_name)
            if seat is None:
                table[config_name] = got
                added += 1
                continue
            merged += 1
            by_key = {match_key(i["name"]): i for i in seat["items"]}
            for item in got["items"]:
                hit = by_key.get(match_key(item["name"]))
                if hit is None:
                    seat["items"].append(item)
                    added += 1
                elif (item.get("config") or item.get("id")) and (
                        item.get("config") != hit.get("config") or item.get("id") != hit.get("id")):
                    # take the hand-picked id over the name match
                    hit["config"], hit["id"] = item.get("config"), item.get("id")
                    sharpened += 1
            seat["source"] = "wiki + quest class"
        print("%d quests have a class: %d merged into a wiki list, %d items added, %d given an "
              "exact id" % (len(authored), merged, added, sharpened))
    # pool lists across a title's config names
    by_title = {}
    for seat in table.values():
        by_title.setdefault((seat.get("title") or "").lower(), []).append(seat)
    for seats in by_title.values():
        for field in ("items", "recommended", "notes"):
            pooled = [x for seat in seats for x in seat.get(field, [])]
            for seat in seats:
                seat[field] = list(dict.fromkeys(pooled)) if field == "notes" else collapse(
                    [dict(x) for x in pooled])
    with io.open(dest, "w", encoding="utf-8", newline="\n") as fh:
        json.dump({"quests": table}, fh, separators=(",", ":"), sort_keys=True)
    print("%d quests -> %s (%d KB) in %.0fs"
          % (len(table), dest, os.path.getsize(dest) // 1024, time.time() - started))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
