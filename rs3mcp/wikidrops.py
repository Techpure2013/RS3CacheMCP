"""
A monster's wiki drop table as something to roll: versions, roll groups, exact rates.

rs3_wiki hands back drop lines as a page writes them. Rolling them takes more: which version a line
belongs to, which lines share one roll, and the rates inside shared tables, which are formulas
(wikiexpand works those out). What this rests on, each checked on the page sources 2026-12-09:

- a version sits on {{DropsTableHead|version=...}}, and the infobox ties versions to NPC ids
  through idN and dropversionN (Giant Mole: id2 = 18934, 18935 is Hard Mode)
- a main table's lines share one denominator and come to 1 (Abyssal demon and Giant Mole, 128/128)
- Pre-roll lines are "rolled before other drops and replace any other drops if successful"
  (Abyssal demon)
- {{DropLogProject|jagex=yes}} marks Jagex's own rates, kills=N rates estimated from N kills

The grouping is the one inferred part. The wiki writes no roll mechanics down, so lines counting
as one roll comes from their adding up, and every answer shows the grouping it used. Lines written
"1/N" don't count: on a real Drop Log 2.0 save (2026-12-10), Sanguine bogolin's body rune and coins,
both 1/11, landed together on 217 kills where independent rolls give 218.9.
"""

import re
from fractions import Fraction

from . import dropguess, dropstats, wiki, wikiexpand

# stored tables from older rules are parsed again
RULES = 10
# whole tables named by one template
TABLES = re.compile(r"^(DropsLine.+|Rare drop table|\w+DropTable)$")
# a line pointing at the table
POINTER = "rare drop table"
# a table's intro, prose only
INTRO = re.compile(r"Intro$")
# sections kept out of the main roll
APART = re.compile(r"tertiary|unique|charm|rare drop|pre-?roll|wilderness", re.I)
PREROLL = re.compile(r"pre-?roll", re.I)
WILDERNESS = re.compile(r"wilderness", re.I)
# drops-section templates holding no drops
QUIET = {"DropsTableHead", "DropsTableBottom", "DropLogProject", "Average drop value"}
_FRACTION = re.compile(r"^(\d+(?:\.\d+)?)/(\d+(?:\.\d+)?)$")
_PERCENT = re.compile(r"^(\d+(?:\.\d+)?)%$")
PILES = re.compile(r"\b(two|three|four|five|six|seven|eight|nine|ten|\d+) (?:drop|loot) piles\b", re.I)
WORDS = {"two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10}
# a pile page's line rolled once a kill, not once a pile
PER_KILL = re.compile(r"\bper kill\b|\btheir own\b", re.I)
PER_PILE = re.compile(r"\bper (?:loot |drop )?(?:pile|slot)\b", re.I)
# one slot giving its items in turn, like triskelion fragments
IN_ORDER = re.compile(r"\b(?:dropped|obtained) in (?:a set )?order\b", re.I)
# a note naming when a line drops at all
CONDITION = re.compile(r"(?:only|not dropped)\b", re.I)
# a pet's chance rises a step every this many kills
THRESHOLD = re.compile(r"threshold of ([\d,]+)", re.I)
_HEADING = re.compile(r"^(={2,6})\s*(.*?)\s*\1\s*$", re.M)
# a page listing others by one name
DISAMBIG = re.compile(r"\{\{\s*Disambig|^'''[^']+''' may refer to", re.I | re.M)


def listed(text):
    """The pages a disambiguation page lists, in order; [] for any other page."""
    if not DISAMBIG.search(text or ""):
        return []
    return list(dict.fromkeys(link.strip() for link in re.findall(r"\[\[([^\]|#]+)", text)))


def page_for_npc(pages, npc, fetch=None):
    """The first of pages whose infobox has this NPC id, or None."""
    fetch = fetch or wiki.wikitext
    for page in pages:
        if npc in npc_versions(wiki.infobox(fetch(page) or "")[1]):
            return page
    return None


def _bare(text):
    return re.sub(r"[,~\s≈]", "", text or "")


def rate(text):
    """A rarity as written, 'Always', '14/128', '1/6,104' or '2.5%', as a Fraction; None for words
    like Rare that carry no number."""
    t = _bare(text)
    if t.lower() == "always":
        return Fraction(1)
    m = _FRACTION.match(t)
    if m and Fraction(m.group(2)) > 0:
        return Fraction(m.group(1)) / Fraction(m.group(2))
    m = _PERCENT.match(t)
    if m:
        return Fraction(m.group(1)) / 100
    return None


def denominator(text):
    """The bottom of a rarity as written, before reducing: 14/128 keeps 128."""
    m = _FRACTION.match(_bare(text))
    return Fraction(m.group(2)) if m else None


def numerator(text):
    """The top of a rarity as written: 14 of 14/128."""
    m = _FRACTION.match(_bare(text))
    return Fraction(m.group(1)) if m else None


def quantity(text):
    """(low, high, noted) from '3-6', '600 (noted)', '12,000-16,000' or '3;5'."""
    noted = "noted" in (text or "").lower()
    nums = [float(x) for x in re.findall(r"\d+(?:\.\d+)?", re.sub(r"\(.*?\)|,", "", text or ""))]
    if not nums:
        return None, None, noted
    return min(nums), max(nums), noted


def npc_versions(box):
    """NPC id -> the table versions it drops from, off the infobox's idN and dropversionN (versionN
    when there's no dropversionN)."""
    out = {}
    for key in box:
        m = re.fullmatch(r"id(\d*)", key)
        if not m:
            continue
        names = box.get("dropversion" + m.group(1)) or box.get("version" + m.group(1)) or ""
        versions = [v.strip() for v in names.split(",") if v.strip()]
        for npc in re.findall(r"\d+", box[key]):
            out.setdefault(int(npc), versions)
    return out


def piles(text):
    """(drop piles a kill, the sentence saying so) off the page's own words, or (1, None)."""
    m = PILES.search(text or "")
    if not m:
        return 1, None
    n = WORDS.get(m.group(1).lower()) or int(m.group(1))
    start = max(text.rfind(".", 0, m.start()), text.rfind("\n", 0, m.start())) + 1
    end = text.find(".", m.end())
    return n, text[start:end + 1 if end >= 0 else len(text)].strip()


def _per_kill(line):
    """A note saying the line rolls once a kill, or once for each player, and not once a pile."""
    words = " ".join(line["notes"])
    return bool(PER_KILL.search(words)) and not PER_PILE.search(words)


def _in_order(lines):
    """A template's lines sharing one rate, said to drop in order, are one slot at that rate: each
    line takes its share, and line["order"] names the slot."""
    sets = {}
    for i, line in enumerate(lines):
        if line["call"] is not None:
            sets.setdefault((line["call"], line["version"]), []).append(i)
    for (call, _), idx in sets.items():
        own = [lines[i] for i in idx]
        if len(own) > 1 and len({l["p"] for l in own}) == 1 and own[0]["p"] \
                and any(IN_ORDER.search(n) for l in own for n in l["notes"]):
            for line in own:
                line["p"], line["order"] = line["p"] / len(own), call


def drop_sections(text):
    """(mode, body) for every ==Drops== section up to its next level-two heading. Boss pages split
    them by mode, as ==Drops (normal mode)== and ==Drops (hard mode)==; mode is '' when not. A page
    with no ==Drops== may head them by level instead, as ==Level 6 drops==."""
    out = []
    for head in (r"Drops(?:\s*\(([^)]*)\))?", r"([^=]+?)\s+[Dd]rops"):
        for m in re.finditer(r"^==\s*%s\s*==\s*$" % head, text or "", re.M):
            rest = text[m.end():]
            end = re.search(r"^==[^=].*$", rest, re.M)
            out.append(((m.group(1) or "").strip(), rest[:end.start()] if end else rest))
        if out:
            return out
    return out


def drops_section(text):
    """Every ==Drops== section's body, one after another."""
    return "\n".join(body for _, body in drop_sections(text))


def _mode_version(mode, body):
    """The version a mode section's untagged tables belong to: the one its tagged tables name."""
    if not mode:
        return ""
    for head in wiki.templates(body, "DropsTableHead"):
        if (head.get("version") or "").strip():
            return head["version"].strip()
    return mode[:1].upper() + mode[1:]


def _calls(text):
    """Top-level {{...}} calls, as (start, end)."""
    out, i = [], 0
    while True:
        i = text.find("{{", i)
        if i < 0:
            return out
        depth, j = 0, i
        while j < len(text):
            if text.startswith("{{", j):
                depth += 1
                j += 2
            elif text.startswith("}}", j):
                depth -= 1
                j += 2
                if depth == 0:
                    break
            else:
                j += 1
        out.append((i, j))
        i = j


def _events(text):
    """Headings and top-level template calls, in page order."""
    out = [(m.start(), "heading", (len(m.group(1)), m.group(2))) for m in _HEADING.finditer(text)]
    out += [(a, "call", text[a:b]) for a, b in _calls(text)]
    return sorted(out, key=lambda e: e[0])


def _name(call):
    m = re.match(r"\{\{\s*([^|}]+)", call)
    return wikiexpand.title(m.group(1)) if m else ""


def _droppy(name):
    return re.search(r"drop|loot|table", name, re.I) is not None


def _line(params, ctx):
    """One DropsLine as a record: item, rate, quantity, rolls, version, notes, where it came from."""
    def field(key):
        raw = params.get(key) or ""
        if "{" in raw:
            raw = wikiexpand.expand(raw, fetch=ctx["fetch"], store=ctx["store"])
        return wiki._clean(raw)

    rarity = field("rarity")
    low, high, noted = quantity(field("quantity"))
    rolls = re.match(r"\d+", field("rolls"))
    notes = []
    for note in wiki.templates(params.get("raritynotes") or "", "DropNote"):
        # the first unnamed value, wherever it sits
        unnamed = sorted((int(k), v) for k, v in note.items() if k.isdigit())
        text = wiki._clean(unnamed[0][1] if unnamed else "")
        name = (note.get("name") or "").strip()
        if name and text:
            ctx["named"][name] = text
        text = text or ctx["named"].get(name, "")
        if text:
            notes.append(text)
    step = next((THRESHOLD.search(n) for n in notes if THRESHOLD.search(n)), None)
    return {
        "item": field("name") or field("1"),
        "rarity": rarity, "p": rate(rarity), "den": denominator(rarity),
        "quantity": field("quantity"), "low": low, "high": high, "noted": noted,
        "rolls": max(1, int(rolls.group(0))) if rolls else 1,
        "rdt": field("rdt").lower() in ("yes", "y", "true", "1"),
        "section": " / ".join(ctx["path"]),
        "version": field("version") or ctx["version"],
        "table": ctx["table"], "call": ctx["call"], "notes": notes,
        "threshold": int(step.group(1).replace(",", "")) if step else None, "piles": 1,
        "alt": {k: field(k) for k in sorted(params) if re.fullmatch(r"altrarity\d*", k) and field(k)},
    }


def _add_line(call, ctx):
    got = wiki.templates(call, "DropsLine")
    if not got:
        return
    try:
        line = _line(got[0], ctx)
    except wikiexpand.Unworkable as e:
        ctx["notRolled"].append({"table": wiki._clean(got[0].get("name") or "a drop line"), "why": str(e)})
        return
    if line["item"]:
        ctx["lines"].append(line)


def _shared(call, name, ctx):
    """A whole table named by one template: expanded, then read like the page."""
    try:
        body = wikiexpand.expand_call(call, ctx["fetch"], ctx["store"])
    except wikiexpand.Unworkable as e:
        ctx["notRolled"].append({"table": name, "why": str(e)})
        return
    ctx["counter"][0] += 1
    _walk(body, dict(ctx, table=name, call=ctx["counter"][0], inherited=ctx["version"], path=list(ctx["path"])))


def _walk(text, ctx):
    """Headings, table heads, drop lines and shared tables, in page order, into ctx."""
    for _, kind, data in _events(text):
        if kind == "heading":
            level, heading = data
            ctx["path"] = ctx["path"][:max(0, level - 3)] + [heading]
            ctx["version"] = ctx["inherited"]
            continue
        name = _name(data)
        if name == "DropsTableHead":
            got = wiki.templates(data, "DropsTableHead")
            ctx["version"] = ((got[0].get("version") or "").strip() if got else "") or ctx["inherited"]
        elif name == "DropsLine":
            _add_line(data, ctx)
        elif name in QUIET or INTRO.search(name):
            continue
        elif WILDERNESS.search(name) or (_droppy(name) and WILDERNESS.search(" ".join(ctx["path"]))):
            ctx["notRolled"].append({"table": name, "why": "only rolled in the Wilderness"})
        elif TABLES.match(name):
            _shared(data, name, ctx)
        elif _droppy(name):
            ctx["unread"].append(name)


def _pointers(ctx):
    """A drop line naming the rare drop table keeps its slot as Nothing, as the table's own lines
    carry its drops; read off the line when the page doesn't list them."""
    for line in [l for l in ctx["lines"] if l["item"].lower() == POINTER]:
        line["item"] = "Nothing"
        if line["p"] is None or any(l["rdt"] and l["version"] == line["version"] for l in ctx["lines"]):
            continue
        rolls = "|rolls=%d" % line["high"] if (line["high"] or 1) > 1 else ""
        _shared("{{Rare drop table|%s%s}}" % (line["rarity"], rolls), "Rare drop table",
                dict(ctx, version=line["version"], path=line["section"].split(" / ") if line["section"] else []))


def _source(section):
    """Where the page's rates come from: Jagex, or an estimate from N kills."""
    got = wiki.templates(section, "DropLogProject")
    if not got:
        return {"from": "not stated"}
    if (got[0].get("jagex") or "").strip():
        return {"from": "Jagex"}
    kills = re.sub(r"\D", "", got[0].get("kills") or "")
    return {"from": "estimate", "kills": int(kills)} if kills else {"from": "not stated"}


def page_model(title, fetch=None):
    """Every drop line on a page, versions and shared tables included; None when it can't be read."""
    fetch = fetch or wiki.wikitext
    text = fetch(title)
    if text is None:
        return None
    text = wiki.uncommented(text)
    _, box = wiki.infobox(text)
    sections = drop_sections(text)
    ctx = {"fetch": fetch, "store": {}, "path": [], "version": "", "inherited": "", "table": None,
           "call": None, "counter": [0], "lines": [], "notRolled": [], "unread": [], "named": {}}
    by_version = {}
    for mode, body in sections:
        ctx["inherited"] = ctx["version"] = _mode_version(mode, body)
        ctx["path"] = []
        _walk(body, ctx)
        if mode:
            by_version[ctx["inherited"]] = _source(body)
    _pointers(ctx)
    count, said = piles(text)
    for line in ctx["lines"]:
        line["piles"] = 1 if _per_kill(line) else count
        line.setdefault("order", None)
    _in_order(ctx["lines"])
    dropguess.fill(title, ctx["lines"])
    return {"page": title, "name": box.get("name") or title, "npcs": npc_versions(box),
            "piles": count, "pilesFrom": said,
            "rates": _source(drops_section(text)), "versionRates": by_version, "lines": ctx["lines"],
            "notRolled": ctx["notRolled"], "unread": sorted(set(ctx["unread"])), "listed": listed(text)}


def rates_for(model, version):
    """Where a version's rates come from; a page split by mode states it per mode."""
    return model.get("versionRates", {}).get(version) or model["rates"]


def choose(model, npc=None, version=None, f2p=False):
    """(version, how it was picked, error). '' is the one table of a page without versions."""
    names = []
    for line in model["lines"]:
        if line["version"] and line["version"] not in names:
            names.append(line["version"])
    if not names:
        return "", "the page has one table", None
    if version:
        hit = [v for v in names if v.lower() == str(version).strip().lower()]
        if not hit:
            return None, None, "no version %r here; the page has %s" % (version, ", ".join(names))
        return hit[0], "asked for", None

    def fits(v):
        return ("f2p" in v.lower()) == bool(f2p)

    if npc is not None:
        mine = model["npcs"].get(int(npc))
        if mine is None:
            ids = ", ".join(str(i) for i in sorted(model["npcs"])) or "none"
            return None, None, "npc %s is not on this page; its ids are %s" % (npc, ids)
        pick = [v for v in mine if v in names and fits(v)] or [v for v in mine if v in names]
        if pick:
            return pick[0], "npc %s" % npc, None
        # the shared table
        if mine and any(not line["version"] for line in model["lines"]):
            return mine[0], "npc %s, on the shared table" % npc, None
    pick = [v for v in names if fits(v)] or names
    return pick[0], "the page's first table, as nothing picked one", None


def lines_for(model, version):
    """The lines a kill of this version rolls: its own and the ones every version shares."""
    return [l for l in model["lines"] if l["version"] in ("", version)]


def npcs_for(model, version):
    """The NPC ids whose kills roll this version. A version with no lines of its own rolls the shared
    ones, as does every id whose versions have none."""
    if not version:
        return sorted(model["npcs"])
    own = {line["version"] for line in model["lines"] if line["version"]}
    if version not in own:
        return sorted(i for i, vs in model["npcs"].items() if not own & set(vs))
    return sorted(i for i, vs in model["npcs"].items() if version in vs or not vs)


def groups(lines):
    """Which lines share a roll, as ({kind, lines}, faults). Kinds: always; preroll, tried in order,
    a hit replacing main and rdt; main, one item off the main table; rdt, one item off the rare
    drop table; table, one item off one shared-table call; single, a roll of its own."""
    out, used, faults = [], set(), []
    rated, top = [], max((line.get("piles", 1) for line in lines), default=1)
    for i, line in enumerate(lines):
        if line["p"] is None:
            continue
        # a guess rolls alone, leaving rated sums whole
        if line.get("guess") or (line.get("piles", 1) < top and line["p"] > 0):
            out.append({"kind": "single", "lines": [i]})
            used.add(i)
            continue
        if line["p"] > 1:
            faults.append("%s's rate %s is over 1" % (line["item"], line["rarity"]))
            continue
        if line["p"] > 0:
            rated.append(i)

    def take(kind, idx, exclusive=True):
        idx = [i for i in idx if i not in used]
        if not idx:
            return
        total = sum(lines[i]["p"] for i in idx)
        if exclusive and len(idx) > 1 and total > 1:
            faults.append("the %s lines add up to %s, past 1, so each is rolled alone" % (kind, float(total)))
            return
        out.append({"kind": kind, "lines": idx})
        used.update(idx)

    take("always", [i for i in rated if lines[i]["rarity"].lower() == "always"], exclusive=False)
    take("preroll", [i for i in rated if PREROLL.search(lines[i]["section"])], exclusive=False)
    for call in sorted({lines[i]["call"] for i in rated if lines[i]["rdt"]}, key=str):
        take("rdt", [i for i in rated if lines[i]["rdt"] and lines[i]["call"] == call])
    # a section adding up to exactly 1 is one roll, whatever its denominators
    sections = {}
    for i in rated:
        line = lines[i]
        if i not in used and line["rolls"] == 1 and not APART.search(line["section"]) \
                and (line["call"] is None or line.get("order") is not None):
            sections.setdefault((line["section"], line["version"]), []).append(i)
    for idx in sections.values():
        if len(idx) > 1 and sum(lines[i]["p"] for i in idx) == 1:
            take("main", idx)
    for call in sorted({lines[i]["call"] for i in rated if lines[i]["call"] is not None}):
        idx = [i for i in rated if lines[i]["call"] == call and i not in used and lines[i]["rolls"] == 1]
        if len(idx) > 1:
            take("table", idx)
    main = [i for i in rated if i not in used and lines[i]["call"] is None and lines[i]["rolls"] == 1
            and lines[i]["den"] is not None and not APART.search(lines[i]["section"])]
    if main:
        dens = [lines[i]["den"] for i in main]
        common = max(dens, key=lambda d: (dens.count(d), -dens.index(d)))
        idx = [i for i in main if lines[i]["den"] == common]
        # shares of a table, not 1 in N
        if len(idx) > 1 and any((numerator(lines[i]["rarity"]) or 1) > 1 for i in idx):
            take("main", idx)
    for i in rated:
        if i not in used:
            out.append({"kind": "single", "lines": [i]})
            used.add(i)
    return out, faults


def per_kill(line, p=None):
    """A line's chance of dropping on one kill, its rolls included."""
    p = float(line["p"]) if p is None else p
    return 1 - (1 - p) ** line["rolls"] if line["rolls"] > 1 else p


def item_chances(lines, grps):
    """Per item, keyed by its name in lower case: the chance one kill drops it at least once.

    Lines in one roll add up; separate rolls combine as 1 minus the product of their misses. A
    pre-roll hit replaces the main and rare drop table rolls, so those are scaled by its miss."""
    pre_miss = 1.0
    for g in grps:
        if g["kind"] == "preroll":
            for i in g["lines"]:
                pre_miss *= 1 - float(lines[i]["p"])
    miss = {}
    for g in grps:
        share, left = {}, 1.0
        for i in g["lines"]:
            p = float(lines[i]["p"])
            if g["kind"] == "preroll":
                p, left = p * left, left * (1 - p)
            elif g["kind"] in ("main", "rdt"):
                p *= pre_miss
            key = lines[i]["item"].lower()
            share[key] = share.get(key, 0.0) + per_kill(lines[i], p)
        n, rewarded = lines[g["lines"][0]].get("piles", 1), lines[g["lines"][0]].get("rewarded", 1.0)
        for key, p in share.items():
            miss[key] = miss.get(key, 1.0) * dropstats.pile_miss(min(p, 1.0), n, rewarded)
    return {key: 1 - m for key, m in miss.items()}
