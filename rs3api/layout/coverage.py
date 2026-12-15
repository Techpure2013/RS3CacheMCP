"""Which lines and functions of a plugin a plugin_sim run reached.

    python -I coverage.py <plugin dir> <lines-run file> [report.md]

The lines-run file comes from plugin_sim with RS3_SIM_COVERAGE=<file>.
Lines that hold code come from luac -l, per function, so a function
that never ran shows by name. Test folders are left out: the client
never loads them.
"""
import collections
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import why  # noqa: E402

LUAC = r"C:\Users\Techp\lua54\luac54.exe"
HEADER = re.compile(r"^(main|function) <(.+):(\d+),(\d+)> \(")
INSTR = re.compile(r"^\t\d+\t\[(\d+)\]\t")
NAMED = [
    re.compile(r"local\s+function\s+([\w.:]+)"),
    re.compile(r"function\s+([\w.:]+)\s*\("),
    re.compile(r"([\w.\[\]\"']+)\s*=\s*function\b"),
]
SKIP_DIRS = {"test", "tests", ".git"}


def norm(path):
    return path.replace("\\", "/").lower()


def lua_files(root):
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d.lower() not in SKIP_DIRS]
        for name in files:
            if name.endswith(".lua"):
                yield os.path.join(dirpath, name)


def functions_of(path):
    """Each function's first line, last line and the lines its own code sits on."""
    out = subprocess.run([LUAC, "-l", "-p", path], capture_output=True, text=True, errors="replace")
    funcs, cur = [], None
    for line in out.stdout.splitlines():
        m = HEADER.match(line)
        if m:
            cur = {"kind": m.group(1), "first": int(m.group(3)), "last": int(m.group(4)), "lines": set()}
            funcs.append(cur)
            continue
        m = INSTR.match(line)
        if m and cur is not None:
            cur["lines"].add(int(m.group(1)))
    return funcs


def name_at(src_lines, first):
    text = src_lines[first - 1] if 0 < first <= len(src_lines) else ""
    for pat in NAMED:
        m = pat.search(text)
        if m:
            return m.group(1)
    return "(anonymous)"


def ran(func, done):
    """A function ran if a line of its own body ran. Its first and last lines are shared with
    the parent, which makes the closure on the end line, so they count only when there is
    nothing else."""
    body = func["lines"] - {func["first"], func["last"]} if func["kind"] == "function" else func["lines"]
    if not body:
        body = func["lines"]
    return bool(body & done)


def main():
    root, dump = sys.argv[1], sys.argv[2]
    report = sys.argv[3] if len(sys.argv) > 3 else None
    done_by_file = collections.defaultdict(set)
    with open(dump, encoding="utf-8", errors="replace") as f:
        for row in f:
            src, _, nums = row.rstrip("\n").partition("\t")
            if src.startswith("@"):
                done_by_file[norm(src[1:])] |= {int(n) for n in nums.split(",") if n}

    rows, never, reasons = [], [], []
    sources = {}
    for path in sorted(lua_files(root)):
        with open(path, encoding="utf-8", errors="replace") as f:
            sources[os.path.relpath(path, root).replace("\\", "/")] = f.read().splitlines()
    done_by_rel, funcs_by_rel = {}, {}
    for path in sorted(lua_files(root)):
        rel = os.path.relpath(path, root).replace("\\", "/")
        funcs = functions_of(path)
        active = set().union(*(fn["lines"] for fn in funcs)) if funcs else set()
        done = done_by_file.get(norm(path), set()) & active
        done_by_rel[rel] = done_by_file.get(norm(path), set())
        funcs_by_rel[rel] = funcs
        src_lines = sources[rel]
        reasons += why.explain(rel, src_lines, funcs, done, ran, name_at)
        missed = [fn for fn in funcs if fn["kind"] == "function" and not ran(fn, done_by_file.get(norm(path), set()))]
        for fn in missed:
            never.append((rel, fn["first"], name_at(src_lines, fn["first"]), len(fn["lines"])))
        nfuncs = sum(1 for fn in funcs if fn["kind"] == "function")
        rows.append((rel, len(active), len(done), nfuncs, len(missed)))

    total_active = sum(r[1] for r in rows)
    total_done = sum(r[2] for r in rows)
    total_funcs = sum(r[3] for r in rows)
    total_missed = sum(r[4] for r in rows)
    untouched = [r for r in rows if r[2] == 0]

    out = []
    out.append("Coverage of %s" % root)
    out.append("")
    out.append("lines: %d of %d run (%.1f%%)" % (total_done, total_active, 100.0 * total_done / max(total_active, 1)))
    out.append("functions: %d of %d run (%.1f%%)" % (total_funcs - total_missed, total_funcs,
                                                     100.0 * (total_funcs - total_missed) / max(total_funcs, 1)))
    out.append("files never entered: %d of %d" % (len(untouched), len(rows)))
    out.append("")
    by_dir = collections.defaultdict(lambda: [0, 0])
    for rel, act, dn, _, _ in rows:
        d = rel.rsplit("/", 1)[0] if "/" in rel else "."
        by_dir[d][0] += act
        by_dir[d][1] += dn
    out.append("| folder | lines run | of | % |")
    out.append("| --- | ---: | ---: | ---: |")
    for d, (act, dn) in sorted(by_dir.items(), key=lambda kv: kv[1][1] / max(kv[1][0], 1)):
        out.append("| %s | %d | %d | %.0f%% |" % (d, dn, act, 100.0 * dn / max(act, 1)))
    out.append("")
    out.append("| file | lines run | of | % | functions never run |")
    out.append("| --- | ---: | ---: | ---: | ---: |")
    for rel, act, dn, nf, nm in sorted(rows, key=lambda r: r[1] - r[2], reverse=True):
        out.append("| %s | %d | %d | %.0f%% | %d of %d |" % (rel, dn, act, 100.0 * dn / max(act, 1), nm, nf))
    out.append("")
    out.append("Functions never run, largest first:")
    for rel, first, name, size in sorted(never, key=lambda r: r[3], reverse=True):
        out.append("  %s:%d  %s  (%d lines of code)" % (rel, first, name, size))
    tracer = why.Roots(sources, done_by_rel, funcs_by_rel, ran, name_at)
    for rel in funcs_by_rel:
        tracer.group(rel, [r for r in reasons if r["file"] == rel])
    groups = why.roots(reasons)
    kinds = collections.Counter()
    for g in groups:
        kinds[g["root"]["kind"]] += g["lines"]
    out.append("")
    out.append("What stopped the lines that never ran, by lines held back (%d stopping lines):" % len(groups))
    for kind, n in kinds.most_common():
        out.append("  %6d  %s" % (n, kind))
    out.append("")
    out.append("Largest:")
    for g in groups[:40]:
        r = g["root"]
        out.append("  %5d  %s:%d  %s  %s" % (g["lines"], r["file"], r["line"], r["kind"], r["text"][:90]))
    text = "\n".join(out)
    if report:
        with open(report, "w", encoding="utf-8") as f:
            f.write(text + "\n")
        with open(report + ".why.json", "w", encoding="utf-8") as f:
            json.dump({"items": reasons, "roots": groups}, f, indent=0)
    print("\n".join(out[:6]))
    if report:
        print("full report: " + report)


if __name__ == "__main__":
    main()
