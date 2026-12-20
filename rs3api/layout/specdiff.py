"""The sim's parts against the client's, matched by their four ids.

    python rs3api/layout/specdiff.py <client spec.json> <sim rows.json> [--part 1477:62:-1:-1] [--all]

The client side is specdump.py's capture, the sim side plugin_sim.lua's RS3_SIM_SPEC output.
Every field the two share is compared; a part on one side only is listed as missing or extra.
"""

import collections
import json
import sys

FIELDS = ("type", "gx", "gy", "w", "h", "visible", "text", "sprite", "object", "rgba", "tiling", "alignx", "aligny")


def load(path, part=None):
    d = json.load(open(path, encoding="utf-8"))
    if "parts" in d:
        d = d["parts"][part] if part else next(iter(d["parts"].values()))
    cols = d["columns"]
    out = {}
    for r in d["rows"]:
        row = dict(zip(cols, r))
        out[(row["static"], row["category"], row["dynamic"])] = row
    return out


def main(argv):
    part = None
    if "--part" in argv:
        part = argv[argv.index("--part") + 1]
    client, sim = load(argv[0], part), load(argv[1])
    show_all = "--all" in argv
    only_client = sorted(k for k in client if k not in sim)
    only_sim = sorted(k for k in sim if k not in client)
    both = sorted(k for k in client if k in sim)
    by_field = collections.Counter()
    diffs = []
    for k in both:
        a, b = client[k], sim[k]
        bad = [f for f in FIELDS if f in a and f in b and a[f] != b[f]]
        for f in bad:
            by_field[f] += 1
        if bad:
            diffs.append((k, {f: (a[f], b[f]) for f in bad}))
    print("client %d parts, sim %d; %d matched by id, %d agree on every field" % (
        len(client), len(sim), len(both), len(both) - len(diffs)))
    print("only in the client: %d (%d of them visible)" % (len(only_client), sum(client[k]["visible"] for k in only_client)))
    print("only in the sim: %d" % len(only_sim))
    print("fields that differ:", dict(by_field.most_common()))
    limit = None if show_all else 25
    print("\nfirst differences (client -> sim):")
    for k, d in diffs[:limit]:
        print("  %s:%s:%s %s" % (k[0], k[1], k[2], "; ".join("%s %r -> %r" % (f, a, b) for f, (a, b) in d.items())))
    print("\nonly in the client, visible:")
    for k in [k for k in only_client if client[k]["visible"]][:limit]:
        r = client[k]
        print("  %s:%s:%s type %s at %s,%s %sx%s %r sprite %s" % (k[0], k[1], k[2], r["type"], r["gx"], r["gy"], r["w"], r["h"],
                                                              (r["text"] or "")[:30], r["sprite"]))


if __name__ == "__main__":
    main(sys.argv[1:])
