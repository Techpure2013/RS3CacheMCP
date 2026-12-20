"""Checks Quest_Helper quest classes against the cache, for PR reviews.

    python questreview/check.py <facts.json> [npc-spawns.csv]

facts.json is what `lua scripts/review.lua --facts PATH` writes from a checkout. Lines starting
with ! are leads, each needing a look. The wiki's items and kills print beside the class's own
list, to be read rather than matched. The spawn list falls back to QHREVIEW_SPAWNS.
"""

import csv
import json
import os
import re
import sqlite3
import sys
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent))

from rs3mcp.common import DB as LIVE_DB, ROOT as DATA  # noqa: E402
from rs3mcp.quests import tool_quest  # noqa: E402

try:
    from rs3local import questobs
except ImportError:
    questobs = None

WIKI_DB = Path(DATA) / "rs3-wiki.db"
# spawn distance that makes a lead
SPAWN_REACH = 10
# instanced copies of the map start here
INSTANCE_X = 6400
# Skill enum order, as tests/fake/game/types.lua has it
SKILLS = ("Attack", "Defence", "Strength", "Constitution", "Ranged", "Prayer", "Magic", "Cooking",
          "Woodcutting", "Fletching", "Fishing", "Firemaking", "Crafting", "Smithing", "Mining",
          "Herblore", "Agility", "Thieving", "Slayer", "Farming", "Runecrafting", "Hunter",
          "Construction", "Summoning", "Dungeoneering", "Divination", "Invention", "Archaeology",
          "Necromancy")


def lead(out, text):
    out.append("  ! " + text)


def skill_name(n):
    return SKILLS[n] if 0 <= n < len(SKILLS) else f"skill {n}"


class Cache:
    def __init__(self):
        self.db = sqlite3.connect(f"file:{LIVE_DB}?mode=ro", uri=True)
        self.npcs = {}
        for oid, name, data in self.db.execute("select id, name, data from config where type='npcs'"):
            d = json.loads(data or "{}")
            self.npcs[oid] = {"config": name, "name": d.get("name") or name, "combat": d.get("combatLevel"),
                              "kids": self._kids(d)}
        self.parents = {}
        for oid, npc in self.npcs.items():
            npc["kids"] = {k for k in npc["kids"] if k in self.npcs}
            for kid in npc["kids"]:
                self.parents.setdefault(kid, set()).add(oid)

    @staticmethod
    def _kids(data):
        morph = data.get("morphs") or data.get("morphsWide") or {}
        return set(morph.get("ids") or []) | {morph.get("fallback", -1)}

    def npc(self, oid):
        n = self.npcs.get(oid)
        return f"{oid} {n['name']} ({n['config']})" if n else f"{oid} (not in the cache)"

    def loc(self, oid):
        row = self.db.execute("select name, data from config where type='objects' and id=?", (oid,)).fetchone()
        if row is None:
            return None
        d = json.loads(row[1] or "{}")
        return {"config": row[0], "name": d.get("name") or row[0], "multi": bool(d.get("morphs") or d.get("morphsWide"))}


def check_stages(f, quest, out):
    var = quest.get("var") or {}
    start, done = var.get("startsAt"), var.get("completeAt")
    keys = f["stages"]
    if not keys:
        lead(out, "loadSteps returned no numbered keys")
        return
    out.append(f"  stages   {len(keys)} keys {keys[0]}..{keys[-1]}; {var.get('name')} starts at {start}, completes at {done}")
    if start is not None and start not in keys:
        lead(out, f"no step at {start}, the value the var takes when the quest starts")
    if done is not None and [k for k in keys if k >= done]:
        lead(out, f"keys at or past completion ({done}): {[k for k in keys if k >= done]}")
    entry = questobs and questobs._ledger().get(questobs.stem_for(f["name"]) or "")
    if not entry:
        out.append("           middle values unconfirmed: no playthrough in quest-observed.json")
        return
    seen = sorted(set(entry.get("observed") or []))
    unkeyed = [v for v in seen if v not in keys and (done is None or v < done)]
    if unkeyed:
        lead(out, f"values seen in play with no step: {unkeyed}")
    out.append(f"           {len([k for k in keys if k in seen])} of {len(keys)} keys seen in play")


def wiki_skills(blocks):
    found = {}
    for line in blocks.get("requirements", []):
        for name, level in re.findall(r"\{\{Skillreq\|([A-Za-z]+)\|(\d+)", line):
            if name.capitalize() in SKILLS:
                found[SKILLS.index(name.capitalize())] = int(level)
    return found


def check_skills(f, quest, blocks, out):
    cache = {int(s["skill"]): s["level"] for s in quest.get("preReqSkills") or []}
    mine, ironman = {}, []
    for s in f["skills"]:
        if s.get("ironman"):
            ironman.append(f"{skill_name(s['skill'])} {s['level']}")
        else:
            mine.setdefault(s["skill"], []).append(s["level"])
    before = len(out)
    if cache and not f["ownSkills"]:
        listed = ", ".join(f"{skill_name(k)} {v}" for k, v in sorted(cache.items()))
        lead(out, f"no getSkillRequirements, so the sidebar shows no skills; the cache lists {listed}")
        return
    for k in sorted(set(cache) | set(mine)):
        levels = "/".join(str(v) for v in mine.get(k, []))
        if k not in mine:
            lead(out, f"{skill_name(k)} {cache[k]} is in the cache, not in the class")
        elif k not in cache:
            lead(out, f"{skill_name(k)} {levels} is in the class, not in the cache")
        elif mine[k] != [cache[k]]:
            lead(out, f"{skill_name(k)}: the class says {levels}, the cache {cache[k]}")
    wiki = wiki_skills(blocks)
    for k in sorted(set(wiki) & set(cache)):
        if wiki[k] != cache[k]:
            out.append(f"           the wiki says {skill_name(k)} {wiki[k]}, the cache {cache[k]}")
    if len(out) == before:
        out.append(f"  skills   {len(mine)} match the cache")
    if ironman:
        out.append(f"           ironman only: {', '.join(ironman)}")


def first_texts(steps, oid):
    texts = [s["text"] for s in steps if oid in s["ids"] and s["text"]]
    return f' ("{texts[0][:60]}")' if texts else ""


def check_npc_ids(f, cache, out):
    steps = f["npcSteps"]
    loose = sorted({i for s in steps if not s["exact"] for i in s["ids"]})
    exact = sorted({i for s in steps if s["exact"] for i in s["ids"]})
    # a child whose parent the same step lists
    covered = {i for s in steps if not s["exact"] for i in s["ids"] if cache.parents.get(i, set()) & set(s["ids"])}
    before = len(out)
    for oid in loose:
        if oid not in cache.npcs:
            lead(out, f"npc {oid} is not in the cache{first_texts(steps, oid)}")
        elif oid in cache.parents and not cache.npcs[oid]["kids"] and oid not in covered:
            parents = ", ".join(cache.npc(p) for p in sorted(cache.parents[oid]))
            lead(out, f"npc {cache.npc(oid)} is a multi child of {parents}; NpcStep matches the parent{first_texts(steps, oid)}")
    for oid in exact:
        if cache.npcs.get(oid, {}).get("kids"):
            lead(out, f"exact npc step on multi parent {cache.npc(oid)}; exact matches the shown child{first_texts(steps, oid)}")
    if len(out) == before:
        out.append(f"  npc ids  {len(loose) + len(exact)} distinct, none a multi child or missing")


def check_combat(f, cache, out):
    for c in f["combat"]:
        levels = sorted({cache.npcs[i]["combat"] for i in c["ids"] if i in cache.npcs})
        missing = [i for i in c["ids"] if i not in cache.npcs]
        if missing:
            lead(out, f"combat {c['name']}: ids not in the cache {missing}")
        if c.get("level") is not None and levels and levels != [c["level"]]:
            lead(out, f"combat {c['name']} says level {c['level']}; the cache has {levels}")
        elif levels:
            out.append(f"  combat   {c['name']} level {c.get('level')}, the cache {levels}")


def check_loc_ids(f, cache, out):
    uses = {}
    for s in f["locSteps"]:
        for oid in s["ids"]:
            uses.setdefault((oid, s["parent"]), s["text"])
    before = len(out)
    for (oid, parent), text in sorted(uses.items()):
        loc = cache.loc(oid)
        where = f' ("{text[:60]}")' if text else ""
        if loc is None:
            lead(out, f"loc {oid} is not in the cache{where}")
        elif loc["multi"] and not parent:
            lead(out, f"loc {oid} {loc['name']} ({loc['config']}) is a multi parent under LocStep:new, which matches the shown child{where}")
        elif parent and not loc["multi"]:
            lead(out, f"loc {oid} {loc['name']} ({loc['config']}) is under LocStep:parent but is not a multi{where}")
    if len(out) == before:
        out.append(f"  loc ids  {len(uses)} distinct, multis and parents line up")


def load_spawns(path):
    rows = {}
    if not path or not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as fh:
        for r in csv.DictReader(fh):
            for key in (int(r["id"]), int(r["parent"])):
                rows.setdefault(key, []).append((int(r["x"]), int(r["z"]), int(r["level"]), r["name"]))
    return rows


def check_tiles(f, cache, spawns, out):
    if spawns is None:
        out.append("  tiles    no spawn list (QHREVIEW_SPAWNS), not checked")
        return
    done, unlisted, near = set(), set(), 0
    for s in f["npcSteps"]:
        c = s.get("coord")
        if not c or c["x"] >= INSTANCE_X:
            continue
        key = (tuple(s["ids"]), c["x"], c["z"], c["level"])
        if key in done:
            continue
        done.add(key)
        family = set(s["ids"])
        for oid in s["ids"]:
            family |= cache.npcs.get(oid, {}).get("kids", set())
        found = [r for oid in family for r in spawns.get(oid, []) if r[2] == c["level"]]
        if not found:
            unlisted.add(cache.npc(s["ids"][0]) if s["ids"] else "?")
            continue
        d, x, z, name = min((max(abs(x - c["x"]), abs(z - c["z"])), x, z, n) for x, z, _, n in found)
        if d > SPAWN_REACH:
            lead(out, f"step at {c['x']},{c['z']} is {d} tiles from the nearest {name} spawn at {x},{z} (\"{s['text'][:50]}\")")
        else:
            near += 1
    out.append(f"  tiles    {near} npc steps within {SPAWN_REACH} tiles of a spawn")
    if unlisted:
        out.append(f"           not in the spawn list: {', '.join(sorted(unlisted))}")


def wiki_blocks(titles):
    if not WIKI_DB.exists():
        return {}
    db = sqlite3.connect(f"file:{WIKI_DB}?mode=ro", uri=True)
    for title in titles:
        row = db.execute("select wikitext from page where title=?", (title,)).fetchone()
        if not row or "{{Quest details" not in (row[0] or ""):
            continue
        text = row[0][row[0].find("{{Quest details"):]
        blocks, current = {"title": [title]}, None
        for line in text[:text.find("\n}}")].splitlines():
            m = re.match(r"\|(\w+)\s*=\s*(.*)", line)
            if m:
                current = m.group(1)
                blocks[current] = [m.group(2)] if m.group(2) else []
            elif current:
                blocks[current].append(line)
        return blocks
    return {}


def plain(line):
    line = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", line)
    return re.sub(r"\{\{[^}]*\}\}", "", line).strip()


def print_items(f, blocks, out):
    mine = [f"{i['name']} x{i['qty']}" if i.get("qty", 1) not in (None, 1) else i["name"] for i in f["topItems"]]
    out.append(f"  items    class: {'; '.join(mine) or 'none'}")
    for name in ("items", "kills"):
        for line in blocks.get(name, []):
            if plain(line):
                out.append(f"           wiki {name}: {plain(line).lstrip('* ')}")


def review(f, cache, spawns):
    quest = tool_quest({"name": f["configName"]}) or {}
    if "var" not in quest:
        quest = {}
    blocks = wiki_blocks([f["name"], quest.get("title") or ""])
    out = [f"{f['name']}  {f['configName']}  (wiki: {blocks.get('title', ['none'])[0]})"]
    if quest:
        check_stages(f, quest, out)
        check_skills(f, quest, blocks, out)
    else:
        lead(out, f"no quest {f['configName']} in rs3_quest, so stages and skills are not checked")
    check_npc_ids(f, cache, out)
    check_combat(f, cache, out)
    check_loc_ids(f, cache, out)
    check_tiles(f, cache, spawns, out)
    print_items(f, blocks, out)
    return out


def main():
    facts = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    spawns = load_spawns(sys.argv[2] if len(sys.argv) > 2 else os.environ.get("QHREVIEW_SPAWNS", ""))
    cache = Cache()
    leads = 0
    for f in facts:
        lines = review(f, cache, spawns)
        leads += sum(1 for line in lines if line.startswith("  ! "))
        print("\n".join(lines))
        print()
    print(f"{leads} cache lead(s) in {len(facts)} class(es). Leads, not failures: each needs a look.")


if __name__ == "__main__":
    main()
