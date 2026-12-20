"""The live client's geometry for a plugin, through quest-dev's relay, saved as the spec to match.

    python rs3api/layout/specdump.py <name> [iface static category dynamic ...]

Each four numbers name a part; quest-dev's ifacefind dump sends back its whole subtree with screen
boxes, ids, text, sprites and colours. With no parts given it takes the three places plugin parts
live: the build layers bottom and top (1477:62, 1477:895) and the Plugins panel content (1477:569).
Saved to data/client/live/spec/<name>.json. The client has to be showing the plugin as wanted.
"""

import json
import os
import sys
import time
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
from rs3mcp.common import ROOT  # noqa: E402

RELAY = os.environ.get("QH_RELAY", "http://127.0.0.1:42069")
PARTS = [(1477, 62, -1, -1), (1477, 895, -1, -1), (1477, 569, -1, -1)]


def call(route, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(RELAY + route, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=10) as r:
        text = r.read().decode("utf-8")
    return json.loads(text) if text else None


def dump(part, wait=180):
    """One part's subtree off the client, or an error string.

    A part dump also scans every interface for roots hosted inside it, which takes a while.
    """
    rid = "spec-%d-%s" % (int(time.time() * 1000), "-".join(str(v) for v in part))
    call("/api/questdev/goto", {"cmd": "ifacefind", "mode": "dump", "quest": " ".join(str(v) for v in part), "id": rid})
    stop = time.time() + wait
    while time.time() < stop:
        time.sleep(1)
        try:
            got = call("/api/questdev/result?id=" + rid)
        except Exception:
            continue
        if got and not got.get("pending"):
            return got
    return "no answer in %ds: is quest-dev loaded and the relay up?" % wait


def main(argv):
    name = argv[0]
    nums = [int(v) for v in argv[1:]]
    parts = [tuple(nums[i:i + 4]) for i in range(0, len(nums), 4)] if nums else PARTS
    out = {"taken": time.strftime("%Y-%m-%d %H:%M:%S"), "parts": {}}
    for part in parts:
        got = dump(part)
        key = ":".join(str(v) for v in part)
        out["parts"][key] = got
        rows = got.get("rows") if isinstance(got, dict) else None
        print(key, len(rows) if rows is not None else got if isinstance(got, str) else got.get("error"))
    path = os.path.join(ROOT, "client", "live", "spec", name + ".json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f)
    print(path)


if __name__ == "__main__":
    main(sys.argv[1:])
