"""Stopping lines from coverage.py's reasons, sorted by what would make them run."""
import collections
import json
import re
import sys

GAME = re.compile(r"\b[A-Z][A-Z0-9_]{3,}\b|configName|iface|Inventory|ObjStack|NPC|\bnpc|chat|var\b|\.var|loot|kill|"
                  r"death|boss|chest|bank|pouch|casket|skill|xp\b|tick", re.I)
BOSS_FILES = re.compile(r"bosses|amascut|zuk|solak|vorago|barrows|rots|heist|araxxor|matriarch|sanctum|durzag|"
                        r"elite|rewardchest|chest|gather|thiev|skills/|casket|clue|totem|scaveng|stockpile", re.I)
FAIL = re.compile(r"\bnot ok\b|\berr\b|pcall|error|failed|== nil then|~= nil then return|not .* then … return")
UI_HOOK = re.compile(r"^ON[A-Z]+$")


def need(root, held_files):
    k, text, f = root["kind"], root.get("text") or "", root["file"]
    if k == "nothing in the plugin calls it":
        return "never callable (dead code)"
    if k == "registered, never fired":
        hook = root.get("hook") or ""
        return "UI input" if UI_HOOK.match(hook) else "game event"
    ui = f.startswith("engine/ui/") or "viewMode" in text or "settings" in text
    if ui:
        return "UI state (views, windows, widgets)"
    if BOSS_FILES.search(f) or any(BOSS_FILES.search(h) for h in held_files):
        return "game content (bosses, chests, skills)"
    if re.search(r"\blog\b|store|persist|save|load|snap|ledger", f + " " + text, re.I):
        return "saved data"
    if FAIL.search(text):
        return "failure or missing value"
    if GAME.search(text):
        return "game event or state"
    return "other"


def main():
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    by = collections.Counter()
    eg = collections.defaultdict(list)
    for g in d["roots"]:
        n = need(g["root"], {h["file"] for h in g["held"]})
        by[n] += g["lines"]
        if len(eg[n]) < 3:
            eg[n].append("%s:%d %s" % (g["root"]["file"], g["root"]["line"], (g["root"].get("text") or "")[:70]))
    total = sum(by.values())
    for n, v in by.most_common():
        print("%6d  %4.1f%%  %s" % (v, 100.0 * v / total, n))
        for e in eg[n]:
            print("              " + e)


if __name__ == "__main__":
    main()
