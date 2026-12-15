"""Every sim gap the sweep's reports show: placeholders called, unknowns, handler errors, by plugin."""
import collections
import glob
import os
import re
import sys

DIR = sys.argv[1]
standins, unknowns, errors = (collections.defaultdict(set) for _ in range(3))
for path in glob.glob(os.path.join(DIR, "*.txt")):
    plugin = os.path.basename(path)[:-4].replace(chr(0xF00D), "")
    text = open(path, encoding="utf-8", errors="replace").read()
    for what in re.findall(r"^stand-in called: (.*?) x\d+$", text, re.M):
        standins[what].add(plugin)
    for what in re.findall(r"^unknown: (.*?) x\d+$", text, re.M):
        if "cache box" in what or "heap fell" in what:
            continue
        what = re.sub(r"\d{3,}", "N", what)
        unknowns[what].add(plugin)
    for what in re.findall(r"^error: (.*)$", text, re.M):
        what = re.sub(r"^.*?/byid/\d+/", "", what)
        errors[what[:160]].add(plugin)


def show(title, table):
    print("## %s (%d)" % (title, len(table)))
    for what, plugins in sorted(table.items(), key=lambda kv: (-len(kv[1]), kv[0])):
        print("- %s  [%d: %s]" % (what, len(plugins), ", ".join(sorted(plugins))))
    print()


show("API placeholders called", standins)
show("unknown fields and names", unknowns)
show("handler errors", errors)
