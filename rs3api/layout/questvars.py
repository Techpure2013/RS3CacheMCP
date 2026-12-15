"""Each quest's progress var and prerequisites for the test client, from the quest table harvested off the live
client.

config.Quest's masterQuestVars hold the var and the values it starts and completes at, and preReqQuests and
preReqSkills what a quest needs. The config export has none of them, so without this every quest reads as
untracked in test runs.

usage: python -I questvars.py
"""
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
TABLE = HERE.parent.parent / "rs3mcp" / "quests.json"
OUTS = [HERE.parent.parent / "data" / d / "client" / "config" / "QuestVars.lua" for d in (".", "beta")]


def main():
    rows = json.loads(TABLE.read_text(encoding="utf-8"))["rows"]
    by_name = {r["questConfig"]: r["configID"] for r in rows}
    lines = ["-- each quest's progress var and prerequisites by config id, from rs3mcp/quests.json (questvars.py)",
             "return {"]
    tracked = 0
    for r in sorted(rows, key=lambda r: r["configID"]):
        parts = []
        if r.get("varId") is not None and r.get("start") is not None and r.get("complete") is not None:
            parts.append("varId = %d, startState = %d, endState = %d" % (r["varId"], r["start"], r["complete"]))
            tracked += 1
        pre = [by_name[q] for q in r.get("preReqQuests") or [] if q in by_name]
        parts.append("pre = { %s }" % ", ".join(str(i) for i in pre))
        skills = ["{ %d, %d }" % (int(s["skill"]), int(s["level"])) for s in r.get("preReqSkills") or []]
        parts.append("skills = { %s }" % ", ".join(skills))
        lines.append("  [%d] = { %s },  -- %s" % (r["configID"], ", ".join(parts), r.get("questConfig") or ""))
    lines.append("}")
    for out in OUTS:
        if out.parent.is_dir():
            out.write_text("\n".join(lines) + "\n", encoding="utf-8")
            print("%d quests, %d with a progress var -> %s" % (len(rows), tracked, out))


if __name__ == "__main__":
    main()
