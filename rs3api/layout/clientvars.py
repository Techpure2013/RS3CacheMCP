"""Var values off the running client, through quest-dev's readvars.

    python rs3api/layout/clientvars.py NAME [NAME ...]

Prints name = value for each. The relay keys state by account; the live one is looked up and used
without being printed.
"""

import json
import sys
import time
import urllib.parse
import urllib.request

RELAY = "http://127.0.0.1:42069"


def call(route, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(RELAY + route, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=10) as r:
        text = r.read().decode("utf-8")
    return json.loads(text) if text else None


def read(names, wait=15):
    """{name: value} for the vars the client answered."""
    accounts = call("/api/questdev/accounts") or []
    if not accounts:
        return {}
    account = urllib.parse.quote(accounts[0]["account"])
    call("/api/questdev/goto?account=" + account, {"cmd": "readvars", "names": names})
    stop = time.time() + wait
    got = {}
    while time.time() < stop:
        time.sleep(1)
        state = (call("/api/questdev/state?account=" + account) or {}).get("state") or {}
        vars_ = state.get("vars") or {}
        got = {n: vars_[n] for n in names if n in vars_}
        if len(got) == len(names):
            break
    return got


def quest_vars(out):
    """Every quest's progress var off the client, written as a RS3_SIM_VARS file: {[var id] = value}."""
    import csv
    import os
    import re
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.join(here, "..", "..", "data")
    with open(os.path.join(root, "beta", "client", "config", "QuestVars.lua"), encoding="utf-8") as f:
        wanted = {int(v) for v in re.findall(r"varId\s*=\s*(-?\d+)", f.read())}
    names = {}
    for file in ("Vars - VarPlayer.csv", "Vars - VarPlayer (1).csv"):
        path = os.path.join(root, "beta", "names", file)
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                for row in csv.reader(f):
                    if row and row[0].lstrip("-").isdigit() and int(row[0]) in wanted:
                        names[row[1]] = int(row[0])
    got = {}
    batch = sorted(names)
    for i in range(0, len(batch), 60):
        got.update(read(batch[i:i + 60], wait=20))
    with open(out, "w", encoding="utf-8") as f:
        f.write("-- quest vars off the client\nreturn {\n")
        for name in sorted(got):
            if isinstance(got[name], (int, float)):
                f.write("    [%d] = %d, -- %s\n" % (names[name], got[name], name))
        f.write("}\n")
    print("%d of %d quest vars read to %s" % (len(got), len(names), out))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--quests"]:
        quest_vars(sys.argv[2])
    else:
        for name, value in read(sys.argv[1:]).items():
            print(name, "=", json.dumps(value))
