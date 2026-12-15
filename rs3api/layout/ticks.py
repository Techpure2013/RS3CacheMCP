"""Read a qd tickprobe run: the client's clocks, and where input and server data fall in them.

    python -m rs3api.layout.ticks        the latest run in data/rec-ticks.jsonl
"""

import collections
import json
import os
import statistics

from rs3mcp.common import ROOT

REC = os.path.join(ROOT, "rec-ticks.jsonl")


def latest(path=REC):
    """The rows of the newest run, parts joined, in sequence order."""
    runs, current = [], None
    for line in open(path, encoding="utf-8"):
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if d.get("part") == 1 or current is None:
            current = []
            runs.append(current)
        current.extend(d.get("rows") or [])
    rows = runs[-1] if runs else []
    return sorted(rows, key=lambda r: r["s"])


def gaps(times):
    return [b - a for a, b in zip(times, times[1:])]


def summary(rows):
    out = {}
    kinds = collections.Counter(r["e"] for r in rows)
    out["counts"] = dict(kinds)
    wall = [r["t"] for r in rows]
    out["seconds"] = round((wall[-1] - wall[0]) / 1000, 2) if wall else 0
    logic = [r for r in rows if r["e"] == "L"]
    server = [r for r in rows if r["e"] == "S"]
    draw = [r for r in rows if r["e"] == "D"]
    if out["seconds"]:
        out["logic_per_s"] = round(len(logic) / out["seconds"], 1)
        out["draw_per_s"] = round(len(draw) / out["seconds"], 1)
    # logic ticks between server ticks, and wall ms between them
    sl = [r["l"] for r in server]
    if len(sl) > 1:
        out["logic_between_server"] = dict(collections.Counter(gaps(sl)))
        st = gaps([r["t"] for r in server])
        out["server_ms"] = {"median": statistics.median(st), "min": min(st), "max": max(st)}
    # logic ticks per draw frame
    per = collections.Counter()
    n = 0
    for r in rows:
        if r["e"] == "D":
            per[n] += 1
            n = 0
        elif r["e"] == "L":
            n += 1
    out["logic_per_frame"] = dict(per)
    return out


def neighbours(rows, kind, before=3, after=3):
    """The events around each of one kind, as a compact string."""
    lines = []
    for i, r in enumerate(rows):
        if r["e"] != kind:
            continue
        seq = rows[max(0, i - before): i + after + 1]
        lines.append(" ".join((x["e"] + ("(" + x["h"] + ")" if x.get("h") else "")) for x in seq))
    return lines


if __name__ == "__main__":
    rows = latest()
    print(json.dumps(summary(rows), indent=1))
