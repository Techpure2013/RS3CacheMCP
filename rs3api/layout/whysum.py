"""The reasons file from coverage.py, summed by file and by kind."""
import collections
import json
import sys


def main():
    rows = json.load(open(sys.argv[1], encoding="utf-8"))
    kind = sys.argv[2] if len(sys.argv) > 2 else None
    top = int(sys.argv[3]) if len(sys.argv) > 3 else 25
    by_file = collections.Counter()
    for r in rows:
        if kind is None or r["kind"] == kind:
            by_file[r["file"]] += r["lines"]
    print("%d lines%s" % (sum(by_file.values()), " " + kind if kind else ""))
    for f, n in by_file.most_common(top):
        print("  %5d  %s" % (n, f))


if __name__ == "__main__":
    main()
