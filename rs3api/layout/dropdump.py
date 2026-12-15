"""A monster's drop table for the fake client, from rs3-cache.db's drops table (filled on demand), with
its luck profiles and, given a Drop Log save, the log's own rates and anomalies.

usage: python -I dropdump.py <out dir> <page> [--kills N] [--save <PluginData.db> [--character NAME]]
                             [--scale "Dragon 2h sword=1.5"] [--scale rares=0.8]
Writes <out dir>/<page>.lua for drops.lua.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..")))

from rs3mcp import dropexport  # noqa: E402


def _scale(text):
    name, _, factor = text.rpartition("=")
    if not name:
        raise argparse.ArgumentTypeError("a scale is <item or rares>=<factor>")
    return name.strip(), float(factor)


def main(argv=None):
    ap = argparse.ArgumentParser(description="a monster's drop table for the fake client")
    ap.add_argument("out")
    ap.add_argument("page")
    ap.add_argument("--kills", type=int, default=1000, help="kills the lucky and unlucky bands are measured after")
    ap.add_argument("--save", help="a PluginData.db holding a Drop Log save")
    ap.add_argument("--character", help="whose log, when the save holds several")
    ap.add_argument("--scale", type=_scale, action="append", default=[], help="<item or rares>=<factor>")
    args = ap.parse_args(argv)
    try:
        data = dropexport.export(args.page, args.kills, args.save, args.character, args.scale)
    except ValueError as e:
        print(e, file=sys.stderr)
        return 1
    os.makedirs(args.out, exist_ok=True)
    path = os.path.join(args.out, args.page + ".lua")
    dropexport.write(data, path)
    names = sorted({name for profs in data["profiles"].values() for name in profs})
    print("wrote %s: %d version(s), profiles %s" % (path, len(data["versions"]), ", ".join(names)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
