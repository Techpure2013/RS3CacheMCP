"""Lines one coverage run reached that another did not, per file."""
import sys
from collections import Counter


def read(path):
    out = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for row in f:
            if not row.startswith("@") or "\t" not in row:
                continue
            src, nums = row[1:].rstrip("\n").split("\t", 1)
            key = src.replace("\\", "/").lower()
            out.setdefault(key, set()).update(int(n) for n in nums.split(",") if n.isdigit())
    return out


def main():
    a, b = read(sys.argv[1]), read(sys.argv[2])
    root = sys.argv[3].replace("\\", "/").lower() if len(sys.argv) > 3 else ""
    only_a, only_b = Counter(), Counter()
    for key in set(a) | set(b):
        if root and not key.startswith(root):
            continue
        name = key[len(root):]
        only_a[name] = len(a.get(key, set()) - b.get(key, set()))
        only_b[name] = len(b.get(key, set()) - a.get(key, set()))
    print(f"only in first: {sum(only_a.values())}   only in second: {sum(only_b.values())}")
    for label, c in (("first", only_a), ("second", only_b)):
        print(f"\nmost lines only in the {label} run")
        for name, n in c.most_common(15):
            if n:
                print(f"  {n:5d}  {name}")


if __name__ == "__main__":
    main()
