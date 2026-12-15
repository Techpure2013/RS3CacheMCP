"""questtargets.build on hand-made steps, against the real cache.

    python rs3api/layout/questtargets_test.py
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import questtargets as qt  # noqa: E402

passed = failed = 0


def ok(cond, label):
    global passed, failed
    if cond:
        passed += 1
    else:
        failed += 1
        print("FAIL " + label)


def run(config, steps, vars_read=()):
    dump = {"quests": [{"path": "quests/x/x", "config": config, "name": "x", "steps": steps,
                        "vars": list(vars_read)}]}
    with open(qt.QUESTS, encoding="utf-8") as handle:
        owners = qt.Owners(json.load(handle)["rows"])
    return qt.build([dump], cache, owners)


cache = qt.Cache()
DOOR = {"kind": "loc", "ids": [109358, 109359], "text": "Pry open the hidden door.",
        "coord": {"x": 3372, "z": 3232, "level": 0}}

# Eye of Het's door
resmap, found = run("DUEL_ARENA_REMOVAL_PART1", [DOOR])
t = resmap["DUEL_ARENA_REMOVAL_PART1"]["targets"][0]
g = t["vars"][0]
ok(g["var"] == "OZAN2_TOMB_ENTRANCE_HET" and g["show"] == [[1, 1]], "door var and value: %r" % g)
ok(g["scope"] == "quest" and g["owner"] == "OZAN2", "door var owned by Diamond in the Rough: %r" % g)
ok(g["setup"] and g["value"] == 1, "setup shows the door at 1")
ok(any(f["check"] == "needs another quest's var" for f in found), "flagged as another quest's var")
ok(not any(f["check"].startswith("loc ") for f in found), "the door is in the cache map at its tile")

# class-read var not set
resmap, _ = run("DUEL_ARENA_REMOVAL_PART1", [DOOR], ["OZAN2_TOMB_ENTRANCE_HET"])
ok(not resmap["DUEL_ARENA_REMOVAL_PART1"]["targets"][0]["vars"][0]["setup"], "a var the class reads is not set")

# own var not set
resmap, _ = run("DUEL_ARENA_REMOVAL_PART1", [{"kind": "loc", "ids": [122546, 122550]}])
gs = resmap["DUEL_ARENA_REMOVAL_PART1"]["targets"][0]["vars"]
ok(all(x["scope"] == "own" and not x["setup"] for x in gs), "a rift's own var is not set: %r" % gs)

# starter npc set
icth = {"kind": "npc", "ids": [28733, 28734], "coord": {"x": 3322, "z": 3237, "level": 0}}
resmap, _ = run("DUEL_ARENA_REMOVAL_PART1", [icth])
g = resmap["DUEL_ARENA_REMOVAL_PART1"]["targets"][0]["vars"][0]
ok(g["setup"] and g["value"] == 1, "the starter npc is shown: %r" % g)

# plain loc
resmap, found = run("DUEL_ARENA_REMOVAL_PART1", [{"kind": "loc", "ids": [1276]}])
ok("DUEL_ARENA_REMOVAL_PART1" not in resmap, "a plain loc is never hidden")

# unknown id
_, found = run("DUEL_ARENA_REMOVAL_PART1", [{"kind": "npc", "ids": [99999999]}])
ok(any(f["check"] == "unknown id" for f in found), "an unknown id is flagged")

# wrong tile
far = dict(DOOR, coord={"x": 3222, "z": 3218, "level": 0})
_, found = run("DUEL_ARENA_REMOVAL_PART1", [far])
ok(any(f["check"] == "loc not near its tile" for f in found), "a wrong tile is flagged")

# twin config's own stem
with open(qt.QUESTS, encoding="utf-8") as handle:
    owners = qt.Owners(json.load(handle)["rows"])
ok(qt.scope_of("Q200_ARRAV", "QUEST_200_COA", owners)[0] == "own", "a subquest's parent stem is its own")
ok(qt.scope_of("QUEST_ZAMORAK_PERM", "QUEST_HOUSE", owners)[0] != "own", "QUEST_ alone is not a stem")

# setup value clashes
a = {"var": "V", "show": [[1, 1]], "setup": True}
b = {"var": "V", "show": [[2, 2]], "setup": True}
clashes = qt.settle([{"vars": [a]}, {"vars": [b]}])
ok(clashes == ["V"] and not a["setup"] and not b["setup"], "disjoint values drop setup")
a = {"var": "V", "show": [[1, 3]], "setup": True}
b = {"var": "V", "show": [[2, 9]], "setup": True}
qt.settle([{"vars": [a]}, {"vars": [b]}])
ok(a["value"] == 2 and b["value"] == 2, "overlapping values meet at the lowest shared one")

print("questtargets: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
