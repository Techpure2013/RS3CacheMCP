"""
Drop rates off the wiki against drops that really happened.

rs3_dropsim rolls a monster's wiki drop table, shared tables, rare drop table and pre-roll included,
and sets it against a Drop Log save. Per item it gives the share of kills that dropped it as a
percentage of the wiki's rate, with an exact interval, and the kill each drop landed on with how
lucky that was. Overall it gives a luck percentage from simulated players with the same kills, and
a multiplier on the rare drops. Given a save and no monster it gives that multiplier for the whole
log. Without a save it simulates N kills.

Every fight is won here. Luck gear, enrage, streaks and the fight itself are later stages.

Tools:
  rs3_dropsim  a monster's drops, simulated or against a Drop Log save
"""

import bisect
import math
import random
import re

from . import droplogsave, dropstats, wikidrops

PLAYERS = 10000
SEED = 1
# rare means rarer than this
RARE = 1 / 50
# kill numbers listed per item
SHOWN = 40
# below this, none seen means not logged
UNSEEN = 1e-6
# gaps fewer than 1 in 100 reach
LONG = 0.01
# a main-table slot that drops nothing
NOTHING = "nothing"
# drop families a tool or the game hides
FAMILIES = [(re.compile(r"\bsalvage$", re.I), "salvage", "a spring cleaner took them", True),
            (re.compile(r"\bseeds?$", re.I), "seeds", "a seedicide took them", True),
            (re.compile(r"\bbones?$", re.I), "bones", "a bonecrusher took them", True),
            (re.compile(r"^grimy ", re.I), "herbs", "a herbicide took them", True),
            (re.compile(r"\bcharm$", re.I), "charms", "a charming imp took them", True),
            (re.compile(r"^sealed clue scroll\b", re.I), "clues", "Charos' clue carrier took them", True),
            # God Wars lore books, scenery per the wiki
            (re.compile(r"^(zilyana's notes|razulei's tale|the glory of general graardor|armadyl's assault|"
                        r"nex's followers)$", re.I), "scenery", "they land as scenery to click, not as "
                                                                 "loot, so Drop Log can't see them", False)]
# deaths this many seconds apart share a fight
ALONGSIDE = 60


def _fig(v):
    return float("%.4g" % v)


def _n(v):
    return "{:,}".format(v)


def _int(v, default, lo=None, hi=None):
    try:
        v = int(v)
    except (TypeError, ValueError):
        return default
    if lo is not None:
        v = max(lo, v)
    if hi is not None:
        v = min(hi, v)
    return v


# --------------------------------------------------------------------------- simulation
def _binomial(rng, n, p):
    if n <= 0 or p <= 0:
        return 0
    if p >= 1:
        return n
    if hasattr(rng, "binomialvariate"):
        return rng.binomialvariate(n, p)
    return _binomial_jumps(rng, n, p)


def _binomial_jumps(rng, n, p):
    """A binomial count by jumping from one success to the next, for Pythons before 3.12."""
    if p > 0.5:
        return n - _binomial_jumps(rng, n, 1 - p)
    step = math.log(1 - p)
    hits, at = 0, 0
    while True:
        at += int(math.log(1 - rng.random()) / step) + 1
        if at > n:
            return hits
        hits += 1


def _multinomial(rng, n, probs):
    """How n kills split over outcomes that exclude each other, whatever is left being nothing."""
    total = sum(probs)
    left = _binomial(rng, n, min(1.0, total))
    out, rest = [], total
    for p in probs:
        if left <= 0 or rest <= 0:
            out.append(0)
            continue
        k = _binomial(rng, left, min(1.0, p / rest))
        out.append(k)
        left -= k
        rest -= p
    return out


def _bands(lines, kills):
    """(first kill, kills) for each stretch over which every pet's chance holds still."""
    cuts = {1}
    for line in lines:
        step = line.get("threshold")
        if step:
            cuts.update(m * step + 1 for m in range(1, dropstats.CAP) if m * step < kills)
    cuts = sorted(cuts)
    return [(a, b - a) for a, b in zip(cuts, cuts[1:] + [kills + 1])]


def _at(lines, first):
    """The lines as they roll from kill first on, each pet's chance at its step by then."""
    if not any(line.get("threshold") for line in lines):
        return lines
    return [dict(line, p=line["p"] * min(1 + (first - 1) // line["threshold"], dropstats.CAP))
            if line.get("threshold") else line for line in lines]


def roll(lines, grps, kills, rng):
    """One simulated player's kills: per item, how many of them dropped it.

    Two separate rolls of one item are added, so a kill that got it from both counts twice; that
    changes a count only when both hit on the same kill."""
    counts = {}
    for first, n in _bands(lines, kills):
        _roll(_at(lines, first), grps, n, rng, counts)
    return {k: min(v, kills) for k, v in counts.items()}


def _piled(lines, g, kills, pre_miss, rng, add):
    """A roll made once a pile, several piles a kill: each line's own chance a kill, as a kill
    seldom holds one item from two of its piles."""
    first = lines[g["lines"][0]]
    piles, rewarded, left, hits = first.get("piles", 1), first.get("rewarded", 1.0), 1.0, []
    for i in g["lines"]:
        p = float(lines[i]["p"])
        if g["kind"] == "preroll":
            p, left = p * left, left * (1 - p)
        elif g["kind"] in ("main", "rdt"):
            p *= pre_miss
        q = 1 - dropstats.pile_miss(1.0 if g["kind"] == "always" else wikidrops.per_kill(lines[i], p), piles,
                                    rewarded)
        hits.append(_binomial(rng, kills, q))
    add(g["lines"], hits)


def _roll(lines, grps, kills, rng, counts):
    def add(idx, hits):
        for i, k in zip(idx, hits):
            key = lines[i]["item"].lower()
            counts[key] = counts.get(key, 0) + k

    pre_miss = 1.0
    for g in grps:
        if g["kind"] == "preroll":
            for i in g["lines"]:
                pre_miss *= 1 - float(lines[i]["p"])
    piled = [g for g in grps if lines[g["lines"][0]].get("piles", 1) != 1 or "rewarded" in lines[g["lines"][0]]]
    for g in piled:
        _piled(lines, g, kills, pre_miss, rng, add)
    free = kills
    for g in grps:
        if g in piled:
            continue
        if g["kind"] == "preroll":
            left, probs = 1.0, []
            for i in g["lines"]:
                p = float(lines[i]["p"])
                probs.append(p * left)
                left *= 1 - p
            hits = _multinomial(rng, kills, probs)
            free -= sum(hits)
            add(g["lines"], hits)
    for g in grps:
        kind = g["kind"]
        if kind == "preroll" or g in piled:
            continue
        n = free if kind in ("main", "rdt") else kills
        probs = [wikidrops.per_kill(lines[i]) for i in g["lines"]]
        if kind == "always":
            hits = [n] * len(probs)
        elif kind == "single":
            hits = [_binomial(rng, n, probs[0])]
        else:
            hits = _multinomial(rng, n, probs)
        add(g["lines"], hits)


def luck(lines, grps, chances, seen, kills, players=PLAYERS, seed=SEED):
    """The share of simulated players with the same kills whose drops were less lucky.

    A log scores the sum over items of (kills that dropped it) x ln(1/chance), so a rare drop counts
    for more than a common one. Ties count half."""
    return _luck([(lines, grps, kills)], chances, seen, players, seed)


def _luck(parts, chances, seen, players, seed):
    """luck() over several tables at once, each (lines, groups, kills), as a room's are."""
    weight = {k: -math.log(q) for k, q in chances.items() if 0 < q < 1}
    mine = sum(seen.get(k, 0) * w for k, w in weight.items())
    rng = random.Random(seed)
    below = level = 0
    for _ in range(players):
        got = {}
        for lines, grps, kills in parts:
            for k, v in roll(lines, grps, kills, rng).items():
                got[k] = got.get(k, 0) + v
        score = sum(got.get(k, 0) * w for k, w in weight.items())
        if score < mine - 1e-9:
            below += 1
        elif score <= mine + 1e-9:
            level += 1
    return 100.0 * (below + level / 2) / players


def multiplier(chances, seen, kills, rare=RARE, own=None):
    """One factor on every drop rarer than 1 in 50 that fits what was seen: rare drops seen over
    rare drops expected, with the exact Poisson interval on the count seen. own, when chances are
    pooled over several monsters, is each item's chance at the monsters that drop it."""
    rares = sorted(k for k, q in chances.items() if (own or chances)[k] < rare)
    expected = sum(kills * chances[k] for k in rares)
    out = _factor(sum(seen.get(k, 0) for k in rares), expected, rare)
    if out:
        out["items"] = rares
    return out


def _factor(total, expected, rare=RARE):
    """total seen over expected, with the exact Poisson interval on total."""
    if expected <= 0:
        return None
    lo, hi = dropstats.garwood(total)
    return {"value": round(total / expected, 3), "range": [round(lo / expected, 3), round(hi / expected, 3)],
            "rareDrops": total, "expected": round(expected, 2), "rarerThan": "1/%d" % round(1 / rare)}


# --------------------------------------------------------------------------- answers
def _items(lines, chances):
    """Per item: its name as the wiki writes it, its lines' rarities, quantity range and notes."""
    out = {}
    for line in lines:
        key = line["item"].lower()
        if key not in chances:
            continue
        it = out.setdefault(key, {"item": line["item"], "rarities": [], "low": None, "high": None, "notes": []})
        rarity = line["rarity"]
        if line.get("guess"):
            rarity = "%s, guessed %s %s" % (rarity, line["p"], line["guess"])
        if rarity not in it["rarities"]:
            it["rarities"].append(rarity)
        if line["low"] is not None:
            it["low"] = line["low"] if it["low"] is None else min(it["low"], line["low"])
            it["high"] = line["high"] if it["high"] is None else max(it["high"], line["high"])
        for note in line["notes"]:
            if note not in it["notes"]:
                it["notes"].append(note)
    return out


def _rolls(lines, grps):
    """The grouping used, for the answer: singles and always lines folded into one entry each."""
    out, folded = [], {}
    for g in grps:
        items = [lines[i]["item"] for i in g["lines"]]
        if g["kind"] in ("single", "always"):
            folded.setdefault(g["kind"], []).extend(items)
            continue
        entry = {"roll": g["kind"], "lines": len(items)}
        if len(items) <= 12:
            entry["items"] = items
        out.append(entry)
    for kind, items in folded.items():
        out.append({"roll": kind, "lines": len(items), "items": items})
    return out


def _rates_text(source):
    if source["from"] == "estimate":
        return "estimated from %s kills" % _n(source["kills"])
    return "Jagex's" if source["from"] == "Jagex" else "unstated"


def _base(model, version, how, lines, grps, faults):
    out = {"monster": model["page"], "version": version or None, "versionFrom": how,
           "wikiRates": _rates_text(wikidrops.rates_for(model, version)), "rolls": _rolls(lines, grps)}
    if model["notRolled"]:
        out["notRolled"] = model["notRolled"]
    if model["unread"]:
        out["unreadTemplates"] = model["unread"]
    if faults:
        out["faults"] = faults
    return out


def _rising(lines, key, kills):
    """For a pet whose chance rises with kills: (expected, share with none, half by, 90% by), else None."""
    own = [line for line in lines if line["item"].lower() == key]
    if len(own) != 1 or not own[0].get("threshold"):
        return None
    p, step, piles = float(own[0]["p"]), own[0]["threshold"], own[0].get("piles", 1)
    rewarded = own[0].get("rewarded", 1.0)
    mean = sum(n * (1 - dropstats.pile_miss(min(m * p, 1), piles, rewarded)) for n, m in dropstats._steps(kills, step))
    return (mean, dropstats.rising_none(kills, p, step, piles, rewarded=rewarded),
            dropstats.rising_kills_for(0.5, p, step, piles, rewarded=rewarded),
            dropstats.rising_kills_for(0.9, p, step, piles, rewarded=rewarded))


def simulate(model, version, how, kills, seed=SEED):
    """N kills from the wiki's table: what to expect per item, and one simulated player's run."""
    lines = wikidrops.lines_for(model, version)
    grps, faults = wikidrops.groups(lines)
    chances = wikidrops.item_chances(lines, grps)
    info = _items(lines, chances)
    sample = roll(lines, grps, kills, random.Random(seed))
    rows = []
    for key, q in sorted(chances.items(), key=lambda kv: (kv[1], kv[0])):
        row = {"item": info[key]["item"], "wiki": " + ".join(info[key]["rarities"]), "perKill": _fig(q),
               "expected": round(kills * q, 2),
               "range5to95": [dropstats.binom_quantile(0.05, kills, q), dropstats.binom_quantile(0.95, kills, q)],
               "atLeastOne": _fig(dropstats.share_by(kills, q)), "simulated": sample.get(key, 0)}
        if q < 1:
            row["firstDrop"] = {"median": dropstats.kills_for(0.5, q), "p90": dropstats.kills_for(0.9, q)}
        rising = _rising(lines, key, kills)
        if rising:
            mean, none, half, most = rising
            row.update({"expected": round(mean, 2), "atLeastOne": _fig(1 - none),
                        "range5to95": [dropstats.binom_quantile(0.05, kills, mean / kills),
                                       dropstats.binom_quantile(0.95, kills, mean / kills)],
                        "firstDrop": {"median": half, "p90": most},
                        "threshold": "chance up a step every %s kills, to %d steps" % (
                            _n(next(l["threshold"] for l in lines if l["item"].lower() == key)), dropstats.CAP)})
        rows.append(row)
    out = _base(model, version, how, lines, grps, faults)
    out.update({"kills": kills, "seed": seed, "items": rows})
    return out


def _observed(save, npcs):
    kills, seen, counts, names = 0, {}, {}, {}
    for npc in npcs:
        m = save["monsters"].get(npc)
        if not m:
            continue
        kills += m["kills"]
        for it in m["items"].values():
            key = it["name"].lower()
            seen[key] = seen.get(key, 0) + it["timesSeen"]
            counts[key] = counts.get(key, 0) + it["totalCount"]
            names.setdefault(key, it["name"])
    return kills, seen, counts, names


def _alias(chances, seen, counts, names, sequence):
    """The wiki's Ourg bones (General Graardor) is the Ourg bones the game logs, when the log has the
    short name and the wiki doesn't."""
    for key in list(chances):
        m = re.fullmatch(r"(.+?) \(([^)]*[^\d)][^)]*)\)", key)
        base = m and m.group(1)
        if not base or key in seen or base not in seen or base in chances:
            continue
        seen[key], counts[key], names[key] = seen.pop(base), counts.pop(base, 0), names.pop(base)
        for k in sequence or ():
            if base in k["drops"]:
                k["drops"][key] = k["drops"].pop(base)


def _rolled_off(lines, grps, chances, seen, kills):
    """Pre-roll items never logged where seeing none was all but impossible. A pre-roll hit voids the
    main drop, so one left on that never happens for this player would understate every main item."""
    pre = {lines[i]["item"].lower() for g in grps if g["kind"] == "preroll" for i in g["lines"]}
    return {k for k in pre if k in chances and not seen.get(k) and (1 - chances[k]) ** kills < UNSEEN}


def _blank(lines, grps, shown):
    """The chance one kill drops nothing the log would show, items outside shown counting as nothing."""
    rest, main, pre_blank, miss = 1.0, 1.0, 0.0, 1.0
    for g in grps:
        got = [(lines[i]["item"].lower() in shown, float(wikidrops.per_kill(lines[i]))) for i in g["lines"]]
        if g["kind"] == "preroll":
            for vis, p in got:
                pre_blank += 0 if vis else miss * p
                miss *= 1 - p
        elif g["kind"] in ("main", "rdt"):
            # a pre-roll hit skips these
            main *= 1 - sum(p for vis, p in got if vis)
        elif g["kind"] == "table":
            rest *= 1 - sum(p for vis, p in got if vis)
        else:
            for vis, p in got:
                rest *= 1 - p if vis else 1
    return rest * (pre_blank + miss * main)


def _looted(save, npcs, lines, grps, shown, seen, kills):
    """Kills whose loot reached the log, or None where the log can't tell. It can when every loot row
    names its kill and the rows hold every drop the counts do; kills with nothing showable are put
    back from the table."""
    rows = [r for r in save["loot"] if r.get("m") in npcs]
    if not rows or any(r.get("k") is None for r in rows):
        return None
    if len({(r["k"], r["name"].lower()) for r in rows}) < 0.98 * sum(seen.values()):
        return None
    blank = _blank(lines, grps, shown)
    if blank > 0.5:
        return None
    guess = round(len({r["k"] for r in rows}) / (1 - blank))
    # one main item a kill, so its hits are a floor whatever its rates
    where = {}
    for g in grps:
        for i in g["lines"]:
            where.setdefault(lines[i]["item"].lower(), set()).add(g["kind"])
    hits = sum(seen.get(k, 0) for k, kinds in where.items() if kinds == {"main"})
    guess = max(guess, hits, max(seen.values(), default=0))
    return guess if guess < kills else None


def _timing(key, q, sequence, seen):
    """Which kills dropped it, how lucky the first was, each gap and the dry run since. Partial when the
    log's drops reach further back than its kill log."""
    at = [k["n"] for k in sequence if key in k["drops"]]
    out = {"killNumbers": at[:SHOWN]}
    if len(at) > SHOWN:
        out["killNumbersMore"] = len(at) - SHOWN
    if len(at) < seen:
        out["partial"] = True
    gaps = [{"from": a, "to": b, "kills": b - a, "share": dropstats.gap_share(b - a, q)} for a, b in zip(at, at[1:])]
    if at:
        out["first"] = {"kill": at[0], "shareByThen": _fig(dropstats.share_by(at[0], q))}
        out["gaps"] = [dict(g, share=_fig(g["share"])) for g in gaps[:SHOWN]]
    dry = len(sequence) - (at[-1] if at else 0)
    out["dry"] = {"kills": dry, "share": _fig(dropstats.dry_share(dry, q))}
    out["_gaps"] = gaps
    return out


def _row(it, q, k, total, n, source, sequence, pace=1.0):
    lo, hi = dropstats.clopper_pearson(k, n)
    row = {"item": it["item"], "wiki": " + ".join(it["rarities"]), "perKill": _fig(q),
           "kills": k, "expected": round(n * q, 2), "pctOfWiki": round(100 * k / n / q, 1),
           "range": [round(100 * lo / q, 1), round(100 * hi / q, 1)]}
    if source["from"] == "estimate":
        wlo, whi = dropstats.clopper_pearson(round(q * source["kills"]), source["kills"])
        row["wikiRange"] = [round(100 * wlo / q, 1), round(100 * whi / q, 1)]
    if it["notes"]:
        row["conditions"] = it["notes"]
    if k and it["low"] is not None:
        mean = total / k
        row["quantity"] = {"mean": round(mean, 2), "wiki": [it["low"], it["high"]],
                           "outside": mean < it["low"] or mean > it["high"]}
    if sequence is not None and q < 1:
        row.update(_timing(it["item"].lower(), q * pace, sequence, k))
    return row


def _anomalies(rows, lines, grps, sequence):
    """What a log shows that the table says shouldn't happen or nearly never does: dry gaps fewer than 1
    in 100 reach, and kills holding two items from a roll that gives one."""
    dry, gaps = [], 0
    for r, q in rows:
        if q >= 1 or r.get("partial") or "_gaps" not in r or r.get("flag") == "none logged":
            continue
        gaps += len(r["_gaps"])
        dry += [dict(g, item=r["item"], share=_fig(g["share"])) for g in r["_gaps"] if g["share"] < LONG]
        if r["dry"]["share"] < LONG:
            dry.append({"item": r["item"], "since": len(sequence) - r["dry"]["kills"], "kills": r["dry"]["kills"],
                        "share": r["dry"]["share"], "current": True})
    long_gaps = sum(1 for e in dry if not e.get("current"))
    homes = {}
    for n, g in enumerate(grps):
        for i in g["lines"]:
            homes.setdefault(lines[i]["item"].lower(), set()).add(n)
    rolls = [(g["kind"], {lines[i]["item"].lower() for i in g["lines"] if homes[lines[i]["item"].lower()] == {n}})
             for n, g in enumerate(grps) if g["kind"] in ("preroll", "main", "rdt", "table")]
    two, with_drops = [], 0
    for kill in sequence:
        if not kill["drops"]:
            continue
        with_drops += 1
        for kind, owned in rolls:
            both = sorted(owned & set(kill["drops"]))
            if len(both) > 1:
                two.append({"kill": kill["n"], "roll": kind, "items": both})
    return {"longDry": dry[:50], "twoFromOneRoll": two[:50],
            "counts": {"longDry": len(dry), "gaps": gaps, "twoFromOneRoll": len(two), "killsWithDrops": with_drops},
            "fault": {"dryShare": _fig(long_gaps / gaps) if gaps else None,
                      "twoFromOneRollShare": _fig(len(two) / with_drops) if with_drops else None}}


def _chances(lines, grps, kills):
    """Per item, the chance a kill drops it, each pet's rising chance averaged over the kills."""
    chances = wikidrops.item_chances(lines, grps)
    chances.pop(NOTHING, None)
    for key in list(chances):
        rising = _rising(lines, key, kills)
        if rising and kills:
            chances[key] = rising[0] / kills
    return chances


def _marker(lines, grps, counts, seen, kills, most):
    """The line that counts this player's piles when a kill's piles are shared out: rolled on every
    pile in a roll of its own, at 1/2 or better, always the same amount. Its logged total over that
    amount over its rate is the piles received, give or take a binomial spread. The kills it came
    on say how bunched those piles were."""
    best = None
    for g in grps:
        for i in g["lines"] if g["kind"] in ("single", "always") else ():
            line = lines[i]
            if (line.get("piles", 1) <= 1 or float(line["p"]) < 0.5 or not line["low"]
                    or line["low"] != line["high"] or line.get("threshold") or line.get("guess")
                    or any(wikidrops.CONDITION.match(note) for note in line["notes"])):
                continue
            got = counts.get(line["item"].lower(), 0) / line["low"]
            if got and (best is None or line["p"] > best[0]["p"]):
                best = (line, got)
    if best is None or not kills:
        return None
    line, got = best
    p = float(line["p"])
    piles = got / p
    with_it = seen.get(line["item"].lower(), 0)
    rewarded, each = dropstats.bunching(piles / kills, with_it / kills, p, most)
    return {"item": line["item"], "rarity": line["rarity"], "amount": line["low"], "logged": got * line["low"],
            "piles": piles, "spread": 2 * math.sqrt(piles * (1 - p) / p), "perKill": piles / kills,
            "killsWith": with_it, "rewarded": rewarded, "each": each}


def _judge(rows, kills):
    """Flags each row against its rate, and returns the items left out of luck, none logged where
    seeing none was all but impossible: item -> (family, likely tool) when it went with others of
    its family, else None. A family's unlogged items count together, as a tool set to take them
    takes them all, but not a line the wiki says drops only at times."""
    unlogged = {r["item"].lower(): None for r, q in rows if r["kills"] == 0 and (1 - q) ** kills < UNSEEN}
    for pat, family, likely, odds in FAMILIES:
        own = [(r, q) for r, q in rows if not r["kills"] and pat.search(r["item"])
               and not any(wikidrops.CONDITION.match(n) for n in r.get("conditions", ()))]
        if own and (not odds or math.prod((1 - q) ** kills for _, q in own) < UNSEEN):
            unlogged.update((r["item"].lower(), (family, likely)) for r, _ in own)
    adjusted = dropstats.holm([dropstats.two_sided(r["kills"], kills, q) for r, q in rows])
    for (r, q), adj in zip(rows, adjusted):
        r["pAdjusted"] = _fig(adj)
        if r["item"].lower() in unlogged:
            r["flag"] = "none logged"
        elif adj < 0.05:
            r["flag"] = "high" if r["kills"] > kills * q else "low"
        else:
            need = dropstats.kills_to_tell(r["kills"], kills, q)
            if need:
                r["needsMoreKills"] = need
    return unlogged


def _not_logged(rows, unlogged):
    """The items left out, each family's with the ones of it that were logged."""
    out = []
    for r, _ in rows:
        key = r["item"].lower()
        if key in unlogged:
            e = {"item": r["item"], "wiki": r["wiki"], "expected": r["expected"]}
            if unlogged[key]:
                e["family"], e["likely"] = unlogged[key]
                pat = next(f[0] for f in FAMILIES if f[1] == e["family"])
                e["familyLogged"] = [o["item"] for o, _ in rows if o["kills"] and pat.search(o["item"])]
            out.append(e)
    return out


def _never_seen(rows, unlogged, kills):
    return sorted(({"item": r["item"], "wiki": r["wiki"], "chanceOfNone": _fig((1 - q) ** kills)}
                   for r, q in rows if r["kills"] == 0 and q < 1 and r["item"].lower() not in unlogged),
                  key=lambda e: e["chanceOfNone"])


def _unlisted(seen, chances, names, here, anywhere):
    """Items logged that the compared table gives no rate."""
    out = []
    for key in sorted(seen):
        if key in chances:
            continue
        why = ("on this table without a rate" if key in here
               else "on another version's table" if key in anywhere else "not on the wiki table")
        out.append({"item": names[key], "kills": seen[key], "why": why})
    return out


def _alongside(save, npcs, model):
    """Other monsters dying within a minute of half or more of these deaths: a boss's guards, or a
    mixed pack. Drop Log can put their piles on these kills and these on theirs."""
    own = sorted(r["at"] for r in save["kills"] or () if r["m"] in npcs and r["at"])
    same = {model["name"].lower(), model["page"].lower()}
    others = {}
    for r in save["kills"] or ():
        if r["at"] and r["m"] and r["m"] > 0 and r["m"] not in npcs and r["m"] not in model["npcs"] \
                and r["name"].lower() not in same:
            others.setdefault(r["name"], []).append(r["at"])
    out = []
    for name, times in others.items():
        times.sort()
        near = 0
        for t in own:
            i = bisect.bisect_left(times, t - ALONGSIDE)
            near += i < len(times) and times[i] <= t + ALONGSIDE
        if own and near >= len(own) / 2:
            out.append({"monster": name, "share": round(near / len(own), 2)})
    return sorted(out, key=lambda e: -e["share"])


def _unnumbered(save, npcs):
    """Why no drop here can be put on its kill."""
    if save["kills"] is None:
        return "this save has no kill log; Drop Log 2.0 keeps one"
    if not any(row["m"] in npcs for row in save["kills"]):
        return "the kill log holds none of these kills, most likely as it began after them"
    return ("this save's drops carry neither a kill id nor an exact time, as its times are only kept to "
            "128 seconds, so no drop can be put on its kill")


def compare(model, version, how, save, npcs, players=PLAYERS, seed=SEED):
    """The wiki's table for one version against one character's kills of these NPC ids."""
    lines = wikidrops.lines_for(model, version)
    grps, faults = wikidrops.groups(lines)
    chances = wikidrops.item_chances(lines, grps)
    kills, seen, counts, names = _observed(save, npcs)
    sequence, lost = droplogsave.kill_sequence(save, npcs)
    _alias(chances, seen, counts, names, sequence)
    off = _rolled_off(lines, grps, chances, seen, kills)
    rolled_off = sorted({l["item"] for l in lines if l["item"].lower() in off})
    if off:
        lines = [l for l in lines if l["item"].lower() not in off]
        grps, faults = wikidrops.groups(lines)
    chances = _chances(lines, grps, kills)
    info = _items(lines, chances)
    source = wikidrops.rates_for(model, version)
    credited = kills
    shown = {k for k, q in chances.items() if seen.get(k) or (1 - q) ** kills >= UNSEEN}
    looted = _looted(save, npcs, lines, grps, shown, seen, kills)
    kills = looted or kills
    mark = _marker(lines, grps, counts, seen, kills, model.get("piles", 1))
    if mark:
        lines = [dict(l, piles=mark["each"], rewarded=mark["rewarded"]) if l.get("piles", 1) > 1 else l
                 for l in lines]
        chances = _chances(lines, grps, kills)
    # rates per death when deaths outnumber kills
    pace = kills / len(sequence) if sequence and len(sequence) > kills else 1.0
    rows = []
    for key, q in sorted(chances.items(), key=lambda kv: (kv[1], kv[0])):
        rows.append((_row(info[key], q, seen.get(key, 0), counts.get(key, 0), kills, source, sequence, pace), q))
    unlogged = _judge(rows, kills)
    scored = {k: q for k, q in chances.items() if k not in unlogged}
    extra = _unlisted(seen, chances, names, {l["item"].lower() for l in lines},
                      {l["item"].lower() for l in model["lines"]})
    anomalies = _anomalies(rows, lines, grps, sequence) if sequence is not None else None
    for r, _ in rows:
        r.pop("_gaps", None)
    out = _base(model, version, how, lines, grps, faults)
    out.update({
        "save": {"path": save["path"], "plugin": save["plugin"], "character": save["character"] or "before characters"},
        "npcs": list(npcs), "kills": credited, "rolledOff": rolled_off,
        "luckPercent": round(luck(lines, grps, scored, seen, kills, players, seed), 1) if players else None,
        "luckFrom": "%s simulated players with the same kills, seed %d" % (_n(players), seed),
        "multiplier": multiplier(scored, seen, kills),
        "items": [r for r, _ in rows],
        "notOnWiki": extra,
        "notLogged": _not_logged(rows, unlogged),
        "neverSeen": _never_seen(rows, unlogged, kills),
    })
    along = _alongside(save, npcs, model)
    if along:
        out["diedAlongside"] = along
    logged = save["monsters"]
    left = [i for i in sorted(model["npcs"]) if i not in npcs and i in logged and logged[i]["kills"]]
    if left:
        out["notCompared"] = [{"npc": i, "kills": logged[i]["kills"], "versions": model["npcs"][i]} for i in left]
    if sequence is None:
        out["killNumbers"] = _unnumbered(save, npcs)
    else:
        out["killsNumbered"] = len(sequence)
        out["dropsWithoutKill"] = lost
        out["anomalies"] = anomalies
        if len(sequence) != credited:
            # recordDeath logs a death before it's proven yours
            out["killNumbersNote"] = ("numbered off the kill log's %s deaths, against %s kills credited, so a "
                                      "kill number and the kill count don't line up. Drop Log logs a death before "
                                      "it proves the kill was yours, and some kills are credited without a "
                                      "logged death" % (_n(len(sequence)), _n(credited)))
            if pace < 1:
                out["killNumbersNote"] += ("; gaps and dry runs are counted in deaths, so each rate is taken "
                                           "per death, %.3f of its rate per kill" % pace)
    if looted:
        out["killsLooted"] = looted
        out["lootNote"] = ("the loot of %s of the %s kills credited reached the log, counted off the loot "
                           "rows' kill ids, and every rate here is over those; the rest most likely went to "
                           "someone else or was never seen" % (_n(looted), _n(credited)))
    if mark:
        out["piles"] = {"countedBy": mark["item"], "received": round(mark["piles"]),
                        "giveOrTake": round(mark["spread"]), "perKill": round(mark["perKill"], 3),
                        "killsWithAny": round(mark["rewarded"], 3), "eachTime": round(mark["each"], 2)}
        spread = ("as many kills as evenly spread piles allow" if mark["rewarded"] > 0.999 else
                  "fewer than evenly spread piles would give, so they came bunched: about %d%% of kills got any, "
                  "%.1f piles each time" % (round(100 * mark["rewarded"]), mark["each"]))
        out["pilesNote"] = (
            "%s drops %d piles a kill, shared out among the team, so kills don't say how many piles this player "
            "got. %s rolls %s on every pile, %g at a time: %s logged is about %s piles (give or take %s), %.2f a "
            "kill. It came on %s of %s kills, %s. Every per-pile rate here is over those piles, so %s's own row "
            "matches by design, and a pile that never rolls %s isn't counted" % (
                model["name"], model.get("piles", 1), mark["item"], mark["rarity"], mark["amount"],
                _n(round(mark["logged"])), _n(round(mark["piles"])), _n(round(mark["spread"])), mark["perKill"],
                _n(mark["killsWith"]), _n(kills), spread, mark["item"], mark["item"]))
    if source["from"] == "estimate":
        out["luckNote"] = ("the wiki's rates are its own estimate from %s kills, and luck takes them as exact, "
                           "so it says as much about that estimate as about luck; the wiki's own range is "
                           "beside each item" % _n(source["kills"]))
    return out


def _pool(info, it, name):
    """One member's item folded into the room's, its rarities named by monster."""
    mine = info.setdefault(it["item"].lower(), {"item": it["item"], "rarities": [], "low": None,
                                                 "high": None, "notes": []})
    mine["rarities"].append("%s %s" % (name, " + ".join(it["rarities"])))
    for k, pick in (("low", min), ("high", max)):
        if it[k] is not None:
            mine[k] = it[k] if mine[k] is None else pick(mine[k], it[k])
    mine["notes"] += [n for n in it["notes"] if n not in mine["notes"]]


def compare_room(members, save, players=PLAYERS, seed=SEED):
    """Monsters killed in one fight, a boss and its guards, as one: their kills and tables pooled,
    as Drop Log can put a pile on the wrong one of them. Each member is a dict of model, version,
    how and npcs. Kill numbers aren't worked out for a room."""
    npcs = [i for m in members for i in m["npcs"]]
    total, seen, counts, names = _observed(save, npcs)
    parts, expected, info, rolled_off, faults, rates, room = [], {}, {}, set(), [], set(), []
    droppers = {}
    for m in members:
        model, kills = m["model"], _observed(save, m["npcs"])[0]
        lines = wikidrops.lines_for(model, m["version"])
        grps, fault = wikidrops.groups(lines)
        off = _rolled_off(lines, grps, wikidrops.item_chances(lines, grps), seen, kills)
        if off:
            rolled_off |= {l["item"] for l in lines if l["item"].lower() in off}
            lines = [l for l in lines if l["item"].lower() not in off]
            grps, fault = wikidrops.groups(lines)
        chances = _chances(lines, grps, kills)
        for key, it in _items(lines, chances).items():
            expected[key] = expected.get(key, 0) + kills * chances[key]
            droppers[key] = droppers.get(key, 0) + kills
            _pool(info, it, model["name"])
        parts.append((lines, grps, kills))
        faults += ["%s: %s" % (model["name"], f) for f in fault]
        rates.add(_rates_text(wikidrops.rates_for(model, m["version"])))
        room.append({"monster": model["page"], "version": m["version"] or None, "versionFrom": m["how"],
                     "npcs": list(m["npcs"]), "kills": kills})
    chances = {k: e / total for k, e in expected.items()} if total else {}
    _alias(chances, seen, counts, names, None)
    rows = [(_row(dict(info[k], rarities=["; ".join(info[k]["rarities"])]), q, seen.get(k, 0), counts.get(k, 0),
                  total, {"from": "pooled"}, None), q)
            for k, q in sorted(chances.items(), key=lambda kv: (kv[1], kv[0]))]
    unlogged = _judge(rows, total)
    scored = {k: q for k, q in chances.items() if k not in unlogged}
    # each item's rate at its own monsters
    own = {k: expected[k] / droppers[k] for k in scored if droppers.get(k)}
    out = {"monster": " + ".join(e["monster"] for e in room), "version": None, "versionFrom": "pooled",
           "wikiRates": rates.pop() if len(rates) == 1 else "mixed", "rolls": [], "room": room,
           "save": {"path": save["path"], "plugin": save["plugin"],
                    "character": save["character"] or "before characters"},
           "npcs": npcs, "kills": total, "rolledOff": sorted(rolled_off),
           "luckPercent": round(_luck(parts, own, seen, players, seed), 1) if players else None,
           "luckFrom": "%s simulated players with the same kills of each, seed %d" % (_n(players), seed),
           "multiplier": multiplier(scored, seen, total, own=own),
           "items": [r for r, _ in rows],
           "notOnWiki": _unlisted(seen, chances, names, set(chances),
                                  {l["item"].lower() for m in members for l in m["model"]["lines"]}),
           "notLogged": _not_logged(rows, unlogged),
           "neverSeen": _never_seen(rows, unlogged, total),
           "roomNote": "%s kills of %d monsters with their tables pooled, so a pile put on the wrong one of them "
                       "counts all the same; each rate is its expected drops over every kill here" % (
                           _n(total), len(room))}
    if faults:
        out["faults"] = faults
    return out


def _from_save(model, save, args):
    """(version, how, NPC ids, error) for comparing this page against this log."""
    page_ids = set(model["npcs"])
    logged = {i: m["kills"] for i, m in save["monsters"].items() if i in page_ids and m["kills"] > 0}
    asked = args.get("npc")
    if not logged:
        names = {model["name"].lower(), model["page"].lower()}
        logged = {i: m["kills"] for i, m in save["monsters"].items()
                  if m["name"].lower() in names and m["kills"] > 0}
        if asked in logged:
            logged, asked = {asked: logged[asked]}, None
        elif logged and page_ids:
            # RS3 reuses names: Skeleton, Ancient mage
            return None, None, None, (
                "the log's %s is %s %s, which this page doesn't list (its ids are %s), so most likely another "
                "monster of the same name; pass npc= one of them to compare it anyway" % (
                    model["name"], "npc" if len(logged) == 1 else "npcs", ", ".join(str(i) for i in sorted(logged)),
                    ", ".join(str(i) for i in sorted(page_ids))))
    if not logged:
        top = sorted(save["monsters"].values(), key=lambda m: -m["kills"])[:10]
        return None, None, None, "no kills of %s in this log; its most killed are %s" % (
            model["page"], ", ".join("%s (%s)" % (m["name"], _n(m["kills"])) for m in top) or "nothing")
    npc, version = asked, args.get("version")
    if npc is None and not version and set(logged) & page_ids:
        npc = max(logged, key=logged.get)
    version, how, err = wikidrops.choose(model, npc, version, bool(args.get("f2p")))
    if err:
        return None, None, None, err
    ids = [i for i in wikidrops.npcs_for(model, version) if i in logged] or sorted(logged)
    return version, how, ids, None


def _members(room, save, members):
    """Adds each page named in room to members, its version picked off the log; an error or None."""
    for name in room if isinstance(room, list) else str(room).split(","):
        name = str(name).strip()
        if not name or name.lower() in {m["model"]["page"].lower() for m in members}:
            continue
        model = wikidrops.page_model(name)
        if model is None or not model["lines"]:
            return "%s has %s" % (name, "no wiki page by that title" if model is None else "no drop table")
        version, how, npcs, err = _from_save(model, save, {})
        if err:
            return err
        members.append({"model": model, "version": version, "how": how, "npcs": npcs})
    return None


def _save_members(save):
    """Every monster in the log with a wiki table, as members, and those left out with why."""
    by_name = {}
    for npc, m in save["monsters"].items():
        if npc > 0 and m["kills"] > 0:
            by_name.setdefault(m["name"], []).append(npc)
    members, skipped, used = [], [], set()
    for name, ids in sorted(by_name.items(), key=lambda kv: -sum(save["monsters"][i]["kills"] for i in kv[1])):
        for model, got, why in _pages_for(name, ids):
            if model is None or not model["lines"]:
                skipped.append({"monster": name, "kills": sum(save["monsters"][i]["kills"] for i in got), "why": why})
                continue
            for npc in got:
                if npc in used:
                    continue
                version, how, npcs, err = _from_save(model, save, {"npc": npc})
                if err:
                    used.add(npc)
                    skipped.append({"monster": name, "kills": save["monsters"][npc]["kills"], "why": err})
                    continue
                npcs = [i for i in npcs if i not in used]
                used |= set(npcs)
                if npcs:
                    members.append({"model": model, "version": version, "how": how, "npcs": npcs})
    return members, skipped


def _pages_for(name, ids):
    """(page model, NPC ids, why it can't be read) for a name in the log; a disambiguation page
    hands each id to the page it lists that has it."""
    model = wikidrops.page_model(name)
    if model is None:
        return [(None, ids, "no wiki page by that name")]
    if model["lines"] or not model.get("listed"):
        return [(model, ids, "no drop table")]
    by = {}
    for npc in ids:
        by.setdefault(wikidrops.page_for_npc(model["listed"], npc), []).append(npc)
    out = []
    for page, got in by.items():
        if page is None:
            why = "a disambiguation page, and none of the pages it lists has npc %s" % ", ".join(map(str, got))
            out.append((None, got, why))
        else:
            out.append((wikidrops.page_model(page), got, "%s has no drop table" % page))
    return out


def _rooms(save, members):
    """Members joined into rooms where one dies alongside another, as Drop Log can put a pile on
    the wrong one of them."""
    named = {}
    for n, m in enumerate(members):
        for i in m["npcs"]:
            named.setdefault(save["monsters"][i]["name"], set()).add(n)
    room = list(range(len(members)))

    def top(n):
        while room[n] != n:
            n = room[n]
        return n
    for n, m in enumerate(members):
        for e in _alongside(save, m["npcs"], m["model"]):
            for o in named.get(e["monster"], ()):
                room[top(o)] = top(n)
    out = {}
    for n, m in enumerate(members):
        out.setdefault(top(n), []).append(m)
    return list(out.values())


def overall(save):
    """The whole log's rare drops against the wiki: each monster's at its own rates and kills,
    summed, monsters that die together pooled into a room first."""
    members, skipped = _save_members(save)
    by, every, rooms, left, kills = {}, {}, [], {}, 0
    for room in _rooms(save, members):
        if len(room) > 1:
            out = compare_room(room, save, 0)
            rooms.append({"monsters": [m["model"]["page"] for m in room], "kills": out["kills"]})
        else:
            m = room[0]
            out = compare(m["model"], m["version"], m["how"], save, m["npcs"], 0)
        kills += out["kills"]
        rows = {r["item"].lower(): r for r in out["items"]}
        for k in (out["multiplier"] or {}).get("items", ()):
            e = by.setdefault(k, {"item": rows[k]["item"], "seen": 0, "expected": 0.0})
            e["seen"] += rows[k]["kills"]
            e["expected"] += rows[k]["expected"]
        gone = {e["item"].lower(): e for e in out["notLogged"]}
        for k, e in gone.items():
            heading = _left_as(e.get("family"), rows[k].get("conditions", ()))
            left[heading] = round(left.get(heading, 0) + e["expected"], 2)
        for k, r in rows.items():
            t = every.setdefault(k, {"item": r["item"], "kills": 0, "expected": 0.0, "gone": 0.0, "conditions": [],
                                     "none": 0.0})
            t["kills"] += r["kills"]
            t["expected"] += r["expected"]
            t["gone"] += gone[k]["expected"] if k in gone else 0
            t["conditions"] += [c for c in r.get("conditions", ()) if c not in t["conditions"]]
            # log of the chance of none here
            q = r["perKill"]
            t["none"] += -math.inf if q >= 1 else r["expected"] / q * math.log1p(-q) if q > 0 else 0
    # none logged anywhere in the log
    judged = [(t, -math.expm1(t["none"] / kills)) for t in every.values()] if kills else []
    for k, why in _judge(judged, kills).items():
        t = every[k]
        if t["expected"] > t["gone"]:
            heading = _left_as(why and why[0], t["conditions"])
            left[heading] = round(left.get(heading, 0) + t["expected"] - t["gone"], 2)
        by.pop(k, None)
    below, above = [], []
    for e in by.values():
        lo, hi = dropstats.garwood(e["seen"])
        e["expected"] = round(e["expected"], 2)
        if hi < e["expected"]:
            below.append(e)
        elif lo > e["expected"]:
            above.append(e)
    return {"save": {"path": save["path"], "plugin": save["plugin"],
                     "character": save["character"] or "before characters"},
            "kills": kills, "monsters": len({m["model"]["page"] for m in members}),
            "rareDrops": _factor(sum(e["seen"] for e in by.values()), sum(e["expected"] for e in by.values())),
            "below": sorted(below, key=lambda e: e["seen"] - e["expected"])[:SHOWN // 4],
            "above": sorted(above, key=lambda e: e["expected"] - e["seen"])[:SHOWN // 4],
            "rooms": rooms, "leftOut": left, "skipped": skipped,
            "note": "each monster's drops rarer than 1/%d at its own wiki rates and kills, summed, monsters dying "
                    "within a minute of each other pooled first. Items none logged where seeing none was all but "
                    "impossible are left out, by monster and across the whole log, with the drops expected of "
                    "them under leftOut" % round(1 / RARE)}


def _left_as(family, conditions):
    """The heading an item left out goes under."""
    if family:
        return family
    return "conditional" if any(wikidrops.CONDITION.match(n) for n in conditions) else "other"


def overview():
    saves = [{"path": p, "plugin": plugin, "character": who or "before characters"}
             for p, plugin, who in droplogsave.found()]
    return {"saves": saves,
            "note": "pass save= or character= alone for the whole log's rare-drop rate; add monster= with a "
                    "wiki page to compare that monster, or monster= and kills= to simulate. Saves found in "
                    "the usual places are listed."}


def tool_dropsim(args):
    monster = str(args.get("monster") or "").strip()
    if not monster and not (args.get("save") or args.get("character")):
        return overview()
    if not monster:
        try:
            out = overall(droplogsave.load(args.get("save") or None, args.get("character")))
        except ValueError as e:
            return {"error": str(e)}
        if args.get("report"):
            out["report"] = report(out)
        return out
    model = wikidrops.page_model(monster)
    if model is None:
        return {"monster": monster, "found": False,
                "note": "no such wiki page, or the wiki can't be reached and the page isn't stored yet. "
                        "rs3_wiki search= finds the exact title."}
    if model.get("listed") and not model["lines"]:
        return {"monster": monster, "found": True, "listed": model["listed"],
                "note": "a disambiguation page; pass one of the pages it lists as monster="}
    if not model["lines"]:
        return {"monster": monster, "found": True, "note": "the page has no drop table",
                "notRolled": model["notRolled"]}
    seed = _int(args.get("seed"), SEED)
    if args.get("kills") not in (None, ""):
        version, how, err = wikidrops.choose(model, args.get("npc"), args.get("version"), bool(args.get("f2p")))
        if err:
            return {"monster": monster, "error": err}
        out = simulate(model, version, how, _int(args.get("kills"), 1000, 1, 10 ** 7), seed)
    else:
        try:
            save = droplogsave.load(args.get("save") or None, args.get("character"))
        except ValueError as e:
            return {"monster": monster, "error": str(e), "note": "or pass kills= to simulate without a log"}
        version, how, npcs, err = _from_save(model, save, args)
        if err:
            return {"monster": monster, "error": err}
        players = _int(args.get("players"), PLAYERS, 100, 100000)
        if args.get("room"):
            members = [{"model": model, "version": version, "how": how, "npcs": npcs}]
            err = _members(args["room"], save, members)
            if err:
                return {"monster": monster, "error": "room: " + err}
            out = compare_room(members, save, players, seed)
        else:
            out = compare(model, version, how, save, npcs, players, seed)
    if args.get("report"):
        out["report"] = report(out)
    return out


# --------------------------------------------------------------------------- report
def report(out):
    """The answer as markdown, for a person to read."""
    if "rareDrops" in out:
        return _whole(out)
    md = ["# %s%s" % (out["monster"], " (%s)" % out["version"] if out.get("version") else ""), ""]
    md += _compared(out) if "save" in out else _simulated(out)
    if out.get("room"):
        md += ["", "## Pooled", ""]
        md += ["- %s (%s, %s): %s kills, npc %s" % (
            e["monster"], e["version"] or "the one table", e["versionFrom"], _n(e["kills"]),
            ", ".join(str(i) for i in e["npcs"])) for e in out["room"]]
        md += ["- wiki data fault: %s" % f for f in out.get("faults", [])]
        return "\n".join(md) + "\n"
    md += ["", "## How it was rolled", "",
           "Version: %s (%s). Wiki rates: %s." % (out.get("version") or "the one table", out["versionFrom"],
                                                  out["wikiRates"]), ""]
    for r in out["rolls"]:
        md.append("- %s: %d lines%s" % (r["roll"], r["lines"], ", " + ", ".join(r["items"]) if r.get("items") else ""))
    for t in out.get("notRolled", []):
        md.append("- not rolled: %s, %s" % (t["table"], t["why"]))
    for f in out.get("faults", []):
        md.append("- wiki data fault: %s" % f)
    return "\n".join(md) + "\n"


def _compared(out):
    md = ["%s kills in %s's Drop Log, against the wiki's %s rates." % (
        _n(out["kills"]), out["save"]["character"], out["wikiRates"]), ""]
    if out.get("notCompared"):
        md += ["**Not in this comparison:** %s, as they roll another table; pass npc= for each." % ", ".join(
            "npc %s (%s kills, version %s)" % (e["npc"], _n(e["kills"]), "/".join(e["versions"]) or "none")
            for e in out["notCompared"]), ""]
    if out.get("roomNote"):
        md += ["**Pooled:** %s." % out["roomNote"], ""]
    if out.get("diedAlongside"):
        md += ["**Died alongside:** %s, within a minute of these deaths, so a pile can land on the wrong one; "
               "room= with their pages pools them with this one." % ", ".join(
                   "%s (%d%% of deaths)" % (e["monster"], round(100 * e["share"])) for e in out["diedAlongside"]), ""]
    if out.get("lootNote"):
        md += ["**Kills:** %s." % out["lootNote"], ""]
    if out.get("pilesNote"):
        md += ["**Piles:** %s." % out["pilesNote"], ""]
    md.append("**Luck:** luckier than %.1f%% of %s." % (out["luckPercent"], out["luckFrom"]))
    if out.get("luckNote"):
        md.append("Luck note: %s." % out["luckNote"])
    m = out["multiplier"]
    if m:
        md.append("**Rare drops** (rarer than %s): %s seen where %s were expected, %sx the wiki "
                  "(could really be %sx to %sx)." % (m["rarerThan"], _n(m["rareDrops"]), m["expected"], m["value"],
                                                     m["range"][0], m["range"][1]))
    estimated = any("wikiRange" in r for r in out["items"])
    own = " Wiki's own range |" if estimated else ""
    md += ["", "| Item | Wiki | Kills with it | Expected | % of wiki | Could really be |" + own + " |",
           "|---|---|---|---|---|---|" + ("---|" if estimated else "") + "---|"]
    for r in out["items"]:
        mark = {"high": "**above the wiki**", "low": "**below the wiki**",
                "none logged": "**none logged**"}.get(r.get("flag"), "")
        if not mark and r.get("needsMoreKills"):
            mark = "about %s more kills to tell" % _n(r["needsMoreKills"])
        wiki = " %s%% to %s%% |" % tuple(r["wikiRange"]) if estimated and "wikiRange" in r else (" |" if estimated else "")
        md.append("| %s | %s | %s | %s | %s%% | %s%% to %s%% |%s %s |" % (
            r["item"], r["wiki"], _n(r["kills"]), r["expected"], r["pctOfWiki"], r["range"][0], r["range"][1],
            wiki, mark))
    if out["notLogged"]:
        md += ["", "Left out of luck and the multiplier, none logged where seeing none was all but impossible:", ""]
        families = {}
        for e in out["notLogged"]:
            families.setdefault((e.get("family"), e.get("likely")), []).append(e)
        for (family, likely), got in families.items():
            listed = ", ".join("%s (%s expected)" % (e["item"], e["expected"]) for e in got)
            if family:
                kept = got[0]["familyLogged"]
                md.append("- %s: %s, none logged. Most likely %s%s." % (
                    family.capitalize(), listed, likely,
                    "; other %s were logged: %s" % (family, ", ".join(kept)) if kept else ""))
            else:
                md.append("- %s: most likely picked up or destroyed by a tool before Drop Log saw it, or hidden."
                          % listed)
    if out.get("rolledOff"):
        md += ["", "Rolled as off: %s. A pre-roll never logged where seeing none was all but impossible, most "
               "likely owned already or out of season, and a pre-roll hit voids the main drop." % ", ".join(
                   out["rolledOff"])]
    if out.get("killNumbersNote"):
        md += ["", "Kill numbers: " + out["killNumbersNote"] + "."]
    conditional = [r for r in out["items"] if r.get("flag") and r.get("conditions")]
    if conditional:
        md += ["", "Flagged, with a condition on the wiki worth checking first:", ""]
        md += ["- %s: %s" % (r["item"], " ".join(r["conditions"])) for r in conditional]
    timed = [r for r in out["items"] if r.get("killNumbers")]
    if timed:
        md += ["", "## Kill numbers", ""]
        for r in timed:
            md.append("- %s: kill %s. By kill %d, %.0f%% of players have one. Dry for %s kills since, "
                      "which %.1f%% of players go." % (
                          r["item"], ", ".join(str(k) for k in r["killNumbers"]), r["first"]["kill"],
                          100 * r["first"]["shareByThen"], _n(r["dry"]["kills"]), 100 * r["dry"]["share"]))
    elif isinstance(out.get("killNumbers"), str):
        md += ["", "No kill numbers: " + out["killNumbers"] + "."]
    an = out.get("anomalies")
    if an:
        c = an["counts"]
        md += ["", "## Anomalies", "",
               "%s of %s gaps between drops ran longer than 99 in 100 gaps do, and %s of %s kills with drops held "
               "two items from a roll that gives one." % (_n(c["longDry"]), _n(c["gaps"]), _n(c["twoFromOneRoll"]),
                                                          _n(c["killsWithDrops"])), ""]
        for e in an["longDry"][:10]:
            if e.get("current"):
                md.append("- %s: dry since kill %s, %s kills and counting, which %.3f%% of players go" % (
                    e["item"], _n(e["since"]), _n(e["kills"]), 100 * e["share"]))
            else:
                md.append("- %s: dry from kill %s to %s, %s kills, which %.3f%% of gaps reach" % (
                    e["item"], _n(e["from"]), _n(e["to"]), _n(e["kills"]), 100 * e["share"]))
        for e in an["twoFromOneRoll"][:10]:
            md.append("- kill %s: %s, from one %s roll" % (_n(e["kill"]), " and ".join(e["items"]), e["roll"]))
    if out["notOnWiki"]:
        md += ["", "## Logged, not on the wiki table", ""]
        md += ["- %s, in %s kills (%s)" % (e["item"], _n(e["kills"]), e["why"]) for e in out["notOnWiki"]]
    if out["neverSeen"]:
        odd = [e for e in out["neverSeen"] if e["chanceOfNone"] < 0.5]
        md += ["", "## On the table, never seen", ""]
        md += ["- %s (%s): no drop in this many kills happens to %.1f%% of players" % (
            e["item"], e["wiki"], 100 * e["chanceOfNone"]) for e in odd]
        rest = len(out["neverSeen"]) - len(odd)
        if rest:
            md.append("- %d rarer items, none seen, which most players with these kills wouldn't have seen either"
                      % rest)
    return md


def _whole(out):
    r = out["rareDrops"]
    md = ["# %s's whole log" % out["save"]["character"], ""]
    if not r:
        return "\n".join(md + ["No drop rarer than 1 in 50 was expected from these kills."]) + "\n"
    md += ["**Rare drops** (rarer than %s): %s seen where %s were expected, over %s kills of %d monsters: %sx "
           "the wiki (could really be %sx to %sx)." % (r["rarerThan"], _n(r["rareDrops"]), r["expected"],
                                                       _n(out["kills"]), out["monsters"], r["value"], *r["range"]),
           "", "Each monster's rare drops are counted at its own wiki rates and kills, then summed."]
    if out["rooms"]:
        md.append("Monsters dying within a minute of each other are pooled first, as Drop Log can put one's pile "
                  "on another: %s." % "; ".join("%s (%s kills)" % (", ".join(e["monsters"]), _n(e["kills"]))
                                               for e in out["rooms"]))
    for key, head in (("below", "Furthest below the wiki"), ("above", "Furthest above the wiki")):
        if out[key]:
            md += ["", "%s, each outside its own range:" % head, ""]
            md += ["- %s: %s seen, %s expected" % (e["item"], _n(e["seen"]), e["expected"]) for e in out[key]]
    if out["leftOut"]:
        why = {f: "Most likely " + likely for _, f, likely, _ in FAMILIES}
        why.update(conditional="The wiki says these drop only at times, such as on a quest or task",
                   other="Most likely picked up or destroyed by a tool before Drop Log saw them, or hidden")
        md += ["", "Left out, none logged where seeing none was all but impossible:", ""]
        md += ["- %s: %s drops expected. %s." % (k.capitalize(), _n(round(v)), why[k])
               for k, v in sorted(out["leftOut"].items(), key=lambda kv: -kv[1])]
    if out["skipped"]:
        md += ["", "Not counted: %s." % ", ".join("%s (%s kills, %s)" % (e["monster"], _n(e["kills"]), e["why"])
                                                  for e in out["skipped"])]
    return "\n".join(md) + "\n"


def _simulated(out):
    md = ["%s simulated kills, seed %d." % (_n(out["kills"]), out["seed"]), "",
          "| Item | Wiki | Expected | 90% of players get | At least one | Half have one by | This run |",
          "|---|---|---|---|---|---|---|"]
    for r in out["items"]:
        first = r.get("firstDrop")
        md.append("| %s | %s | %s | %s to %s | %.1f%% | %s | %s |" % (
            r["item"], r["wiki"], r["expected"], r["range5to95"][0], r["range5to95"][1], 100 * r["atLeastOne"],
            "kill %s" % _n(first["median"]) if first else "every kill", _n(r["simulated"])))
    return md


TOOLS = [
    {"name": "rs3_dropsim", "fn": tool_dropsim,
     "examples": [{"monster": "Giant Mole", "kills": 1000}, {"monster": "Abyssal demon", "character": "my name"}],
     "description": "How lucky drops are against the wiki's drop rates: a monster's wiki table rolled "
                    "against a Drop Log save, per item and overall, with the kill each drop landed "
                    "on. A save with no monster gives the whole log's rare-drop rate. kills= simulates "
                    "instead; room= pools a boss with its guards.",
     "inputSchema": {"type": "object", "properties": {
         "monster": {"type": "string", "description": "wiki page, e.g. Giant Mole"},
         "kills": {"type": "integer"},
         "save": {"type": "string", "description": "PluginData.db path"},
         "character": {"type": "string"},
         "npc": {"type": "integer", "description": "picks the version, or a same-name NPC the page doesn't list"},
         "version": {"type": "string", "description": "e.g. Hard Mode"},
         "f2p": {"type": "boolean"},
         "room": {"type": "array", "items": {"type": "string"},
                  "description": "other monsters killed in the same fight, e.g. a boss's guards: their wiki pages, "
                                 "pooled with this one"},
         "players": {"type": "integer", "description": "for the luck %, default 10000"},
         "seed": {"type": "integer"},
         "report": {"type": "boolean", "description": "add markdown"}}}},
]
