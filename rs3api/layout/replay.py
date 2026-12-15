"""Turn gc-probe recordings (data/net/recorded/*.jsonl) into replay.lua for plugin_sim.

    python -I replay.py [recorded dir]

Game messages, var changes, inventories, open interfaces and menus, each
kept as recorded. plugin_sim loads replay.lua when it exists
(RS3_SIM_REPLAY=off skips it).
"""
import glob
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "data", "net", "recorded")
MAX_CHAT, MAX_VAR_CHANGES, MAX_INV_SNAPS = 600, 40, 8


def lua(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        out = v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")
        return '"' + out + '"'
    if isinstance(v, list):
        return "{" + ", ".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ", ".join("[%s] = %s" % (lua(k), lua(x)) for k, x in v.items()) + "}"
    return "nil"


def main():
    chat, seen_chat = [], set()
    vars_, invs, ifaces, menus, seen_menu = {}, {}, set(), [], set()
    files = sorted(glob.glob(os.path.join(DIR, "*.jsonl")))
    for path in files:
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    r = json.loads(line)
                except ValueError:
                    continue
                k = r.get("k")
                if k == "chat" and r.get("msg") and r["msg"] not in seen_chat and len(chat) < MAX_CHAT:
                    seen_chat.add(r["msg"])
                    chat.append({"msg": r["msg"], "type": r.get("type")})
                elif k == "var" and r.get("id") is not None:
                    key = "%s:%s" % (r.get("domain"), r["id"])
                    v = vars_.setdefault(key, {"domain": r.get("domain"), "id": r["id"], "name": r.get("name"),
                                               "varbit": r.get("varbit"), "changes": []})
                    if len(v["changes"]) < MAX_VAR_CHANGES:
                        v["changes"].append([r.get("old"), r.get("new")])
                elif k == "inv" and r.get("id") is not None:
                    inv = invs.setdefault(r["id"], {"id": r["id"], "name": r.get("name"), "size": r.get("size"),
                                                    "snaps": []})
                    if len(inv["snaps"]) < MAX_INV_SNAPS:
                        inv["snaps"].append(r.get("items") or [])
                elif k == "iface" and r.get("id") is not None:
                    ifaces.add(r["id"])
                elif k == "menu":
                    sig = json.dumps([(e.get("verb"), e.get("type")) for e in r.get("entries", [])])
                    if sig not in seen_menu:
                        seen_menu.add(sig)
                        menus.append(r.get("entries", []))
    out = {
        "chat": chat,
        "vars": sorted(vars_.values(), key=lambda v: (str(v["domain"]), v["id"])),
        "invs": sorted(invs.values(), key=lambda v: v["id"]),
        "ifaces": sorted(ifaces),
        "menus": menus,
    }
    target = os.path.join(DIR, "replay.lua")
    with open(target, "w", encoding="utf-8") as f:
        f.write("-- made by replay.py from %d recording files\n" % len(files))
        f.write("return " + lua(out) + "\n")
    print("%d files: %d game messages, %d vars, %d inventories, %d interfaces, %d menus -> %s" % (
        len(files), len(chat), len(vars_), len(invs), len(ifaces), len(menus), target))


if __name__ == "__main__":
    main()
