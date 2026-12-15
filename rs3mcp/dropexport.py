"""
A monster's drop table for the fake client, with luck profiles beside the wiki's rates.

A profile is a rate for every line of a version, in the order its rolls list them. Each item's lines
are scaled by one factor, solved until the item's chance per kill is exactly its target. An item can
sit on two rolls and a pre-roll holds back the main roll, which is why it is solved and not simply
multiplied. A roll that gives one item can't give more than 1 in all: when the items a profile moves
push it past 1, the roll's other lines give way in proportion, as more of one item means less of the
rest, and the note says by how much. Only when the moved lines alone come past 1 is the roll split
into single rolls.

Profiles, each a variation within reason:
  wiki           the rates as written
  wikiLow/High   only where the wiki's rates are its estimate from N kills: each item at the edge of
                 the wiki's own 95% range
  unlucky/lucky  rare drops at the rare-drop multiplier the bottom or top 5% of simulated players
                 reach after the given kills; common drops barely move between players, so they stay
  log            a Drop Log save's own rates, kills with the item over credited kills; items it never
                 saw keep the wiki's rate and are listed as not measured
  scaled         a chosen factor on one item, or on every rare drop
"""

import random
import re

from . import droplogsave, dropsim, dropstats, droptable, wikidrops

# rolls whose lines exclude each other
EXCLUSIVE = ("main", "rdt", "table")
LUA_WORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
             "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}


def _with(lines, rates):
    return [dict(line, p=rate) for line, rate in zip(lines, rates)]


def _split(grps, which):
    out = []
    for n, g in enumerate(grps):
        if n in which:
            out += [{"kind": "single", "lines": [i]} for i in g["lines"]]
        else:
            out.append(g)
    return out


def _scaled(base, members, factors):
    rates = list(base)
    for key, f in factors.items():
        for i in members[key]:
            rates[i] = min(1.0, base[i] * f)
    return rates


def _rates(base, members, factors, free, room):
    rates = _scaled(base, members, factors)
    for n, s in room.items():
        for i in free[n]:
            rates[i] = base[i] * s
    return rates


def solve(lines, grps, targets, changed=None):
    """Line rates giving each item in targets exactly that chance per kill: (rates, split, room).
    changed names the items a profile moves, all of targets when not given. room maps a roll that
    gives one item to the scale its other lines, those found on that roll alone, take to keep it at 1;
    split lists the rolls broken into single rolls because the moved lines alone came past 1."""
    changed = set(targets) if changed is None else set(changed)
    base = [float(line["p"]) for line in lines]
    members, homes = {}, {}
    for i, line in enumerate(lines):
        members.setdefault(line["item"].lower(), []).append(i)
    for n, g in enumerate(grps):
        for i in g["lines"]:
            homes.setdefault(lines[i]["item"].lower(), set()).add(n)
    free = {n: [i for i in g["lines"]
                if lines[i]["item"].lower() not in changed and homes[lines[i]["item"].lower()] == {n}]
            for n, g in enumerate(grps) if g["kind"] in EXCLUSIVE}
    factors = {key: 1.0 for key in targets}
    split, room = set(), {}
    for _ in range(60):
        rates = _rates(base, members, factors, free, room)
        moved = 0.0
        for n in free:
            if n in split:
                continue
            fixed = sum(rates[i] for i in grps[n]["lines"] if i not in free[n])
            loose = sum(base[i] for i in free[n])
            if fixed > 1 + 1e-12:
                split.add(n)
                room.pop(n, None)
                moved = 1.0
            elif fixed + loose > 1 + 1e-12:
                s = (1 - fixed) / loose
                moved = max(moved, abs(room.get(n, 1.0) - s))
                room[n] = s
            elif n in room:
                del room[n]
                moved = 1.0
        given = {lines[i]["item"].lower() for n in room for i in free[n]}
        grouped = _split(grps, split)
        for key, target in targets.items():
            if key in given:
                continue
            top = 1.0 / max(base[i] for i in members[key])

            def chance(f):
                trial = dict(factors)
                trial[key] = f
                return wikidrops.item_chances(_with(lines, _rates(base, members, trial, free, room)), grouped)[key]

            if target <= chance(0.0):
                f = 0.0
            elif chance(top) <= target:
                f = top
            else:
                f = dropstats._solve(chance, 0.0, top, target, True)
            moved = max(moved, abs(f - factors[key]))
            factors[key] = f
        if moved < 1e-14:
            break
    return _rates(base, members, factors, free, room), sorted(split), dict(room)


def _band(lines, grps, chances, kills, players, seed):
    """The rare-drop multiplier the bottom and top 5% of simulated players reach after kills."""
    rares = [k for k, q in chances.items() if 0 < q < dropsim.RARE]
    expected = sum(kills * chances[k] for k in rares)
    if not rares or expected <= 0:
        return None
    rng = random.Random(seed)
    got = sorted(sum(dropsim.roll(lines, grps, kills, rng).get(k, 0) for k in rares) / expected
                 for _ in range(players))
    return got[int(0.05 * (players - 1))], got[int(0.95 * (players - 1))]


def _profile(lines, grps, note, targets, changed):
    rates, split, room = solve(lines, grps, targets, changed)
    prof = {"note": note, "p": rates}
    if room:
        prof["note"] += "; to make room, %s" % ", ".join(
            "the %s roll's other lines at %.3gx" % (grps[n]["kind"], s) for n, s in sorted(room.items()))
    if split:
        prof["split"] = split
        prof["note"] += "; %s rolled one by one, its lines coming to more than 1" % (
            ", ".join(grps[n]["kind"] for n in split))
    return prof


def profiles(stored, version, kills=1000, scales=(), players=2000, seed=1):
    """A stored page's profiles for one version, wiki first."""
    lines, grps = droptable.flat(stored["versions"][version])
    chances = wikidrops.item_chances(lines, grps)
    variable = {k: q for k, q in chances.items() if 0 < q < 1}
    out = {"wiki": {"note": "the wiki's rates"}}

    def add(name, note, changed):
        out[name] = _profile(lines, grps, note, dict(variable, **changed), changed)

    own = stored["skipped"].get("versionRates", {}).get(version)
    rates, n = (own["from"], own.get("kills")) if own else (stored["rates"], stored["kills"])
    if rates == "estimate" and n:
        # a template's formula isn't the page's estimate
        templated = {line["item"].lower() for line in lines if line.get("source")}
        bounds = {k: dropstats.clopper_pearson(round(q * n), n) for k, q in variable.items() if k not in templated}
        add("wikiLow", "each item at the bottom of the wiki's own 95%% range, its rates an estimate from %d "
                       "kills" % n, {k: b[0] for k, b in bounds.items()})
        add("wikiHigh", "each item at the top of the wiki's own 95%% range, its rates an estimate from %d "
                        "kills" % n, {k: b[1] for k, b in bounds.items()})
    band = _band(lines, grps, chances, kills, players, seed)
    if band:
        rares = {k: q for k, q in variable.items() if q < dropsim.RARE}
        for name, m, where in (("unlucky", band[0], "bottom"), ("lucky", band[1], "top")):
            add(name, "rare drops at %.2fx, where the %s 5%% of players sit after %d kills" % (m, where, kills),
                {k: min(1.0, q * m) for k, q in rares.items()})
    if scales:
        changed, notes = {}, []
        for target, factor in scales:
            keys = ([k for k, q in variable.items() if q < dropsim.RARE] if target.lower() == "rares"
                    else [target.lower()])
            missing = [k for k in keys if k not in variable]
            if missing:
                raise ValueError("%s isn't a drop that varies here" % ", ".join(missing))
            changed.update({k: min(1.0, variable[k] * factor) for k in keys})
            notes.append("%s at %gx" % (target, factor))
        add("scaled", "; ".join(notes), changed)
    return out


def log_profile(page, stored, save, players=2000, seed=1, fetch=None):
    """(version, profile, summary) off a Drop Log save: each item at exactly the log's rate."""
    model = wikidrops.page_model(page, fetch)
    version, how, npcs, err = dropsim._from_save(model, save, {})
    if err:
        raise ValueError(err)
    got = dropsim.compare(model, version, how, save, npcs, players, seed)
    lines, grps = droptable.flat(stored["versions"][version])
    variable = {k: q for k, q in wikidrops.item_chances(lines, grps).items() if 0 < q < 1}
    unlogged = {e["item"].lower() for e in got["notLogged"]}
    seen = {r["item"].lower(): r["kills"] for r in got["items"]}
    changed = {k: seen.get(k, 0) / got["kills"] for k in variable if k not in unlogged}
    prof = _profile(lines, grps, "%s's own rates over %d credited kills" % (
        save["character"] or "the log", got["kills"]), dict(variable, **changed), changed)
    if unlogged:
        prof["notMeasured"] = sorted(e["item"] for e in got["notLogged"])
    summary = {"version": version, "kills": got["kills"], "luckPercent": got["luckPercent"],
               "multiplier": got["multiplier"], "anomalies": got.get("anomalies")}
    return version, prof, summary


def _line(line):
    out = {"item": line["item"], "p": float(line["p"]), "rolls": line["rolls"]}
    for key in ("obj", "lo", "hi", "threshold", "order", "guess"):
        if line.get(key) is not None:
            out[key] = line[key]
    if line.get("noted"):
        out["noted"] = True
    only = [n for n in line.get("notes") or () if wikidrops.CONDITION.match(n)]
    if only:
        out["only"] = only[0]
    return out


def export(page, kills=1000, save=None, character=None, scales=(), players=2000, seed=1, db=None, fetch=None):
    """Everything the fake client needs for one page: versions, rolls, profiles, a log's findings."""
    stored = droptable.ensure(page, db, fetch)
    if stored is None:
        raise ValueError("no drop table for %s: no such page, or no drops on it" % page)
    data = {"page": page, "name": stored["name"], "rates": stored["rates"], "kills": stored["kills"],
            "skipped": stored["skipped"], "versions": {}, "profiles": {}}
    for version, groups in stored["versions"].items():
        data["versions"][version] = {
            "npcs": sorted(npc for npc, vs in stored["npcs"].items() if not version or not vs or version in vs),
            "groups": [dict({"kind": g["kind"], "lines": [_line(line) for line in g["lines"]]},
                            **({"piles": g["lines"][0]["piles"]} if g["lines"][0].get("piles", 1) > 1 else {}))
                       for g in groups]}
        data["profiles"][version] = profiles(stored, version, kills, scales, players, seed)
    if save:
        version, prof, summary = log_profile(page, stored, droplogsave.load(save, character), players, seed, fetch)
        data["profiles"][version]["log"] = prof
        data["log"] = summary
    return data


def lua(v):
    """A value as Lua source."""
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        if v != v or v in (float("inf"), float("-inf")):
            raise ValueError("%r has no Lua literal" % v)
        return repr(v)
    if isinstance(v, str):
        return '"%s"' % v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            plain = isinstance(k, str) and re.fullmatch(r"[A-Za-z_]\w*", k) and k not in LUA_WORDS
            parts.append("%s = %s" % (k if plain else "[%s]" % lua(k), lua(x)))
        return "{" + ", ".join(parts) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ", ".join(lua(x) for x in v) + "}"
    raise TypeError("no Lua for a %s" % type(v).__name__)


def write(data, path):
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("-- %s, from rs3cache's drops table, for drops.lua\n" % data["page"])
        fh.write("return " + lua(data) + "\n")
