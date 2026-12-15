"""Renders the reports from saved runs and checks the HTML against the last saved copy, so a report refactor can be
shown to change nothing.

    python -I report_regress.py           render, compare with the saved copies
    python -I report_regress.py --save    render, save as the new copies
"""
import difflib
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUNS = Path(r"C:\Users\Techp\Downloads\modio-plugins")
OUT = HERE.parent.parent / "data" / "regress" / "reports"


def report(run):
    d = RUNS / run
    return ["report.py", str(d / "trace.json"), str(d / "trace-stdout.txt"), "{out}", "--forced", str(d / "forced.json")]


CASES = {
    "qh": report("quest-helper-report-3"),
    "drop-log": report("drop-log-compare/new-report"),
    "compare": ["compare.py", str(RUNS / "drop-log-compare/old-report"), str(RUNS / "drop-log-compare/new-report"),
                "{out}", "--changes", str(RUNS / "drop-log-compare/changes.txt")],
}


def render(name, argv):
    out = OUT / "now" / (name + ".html")
    out.parent.mkdir(parents=True, exist_ok=True)
    args = [sys.executable, "-I"] + [a.replace("{out}", str(out)) for a in argv]
    r = subprocess.run(args, cwd=HERE, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode != 0:
        return None, (r.stderr or r.stdout).strip().splitlines()[-1:]
    return out, None


def main():
    save = "--save" in sys.argv
    changed = 0
    for name, argv in CASES.items():
        out, err = render(name, argv)
        if out is None:
            changed += 1
            print("%-9s FAILED %s" % (name, err))
            continue
        kept = OUT / "saved" / (name + ".html")
        if save:
            kept.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(out, kept)
            print("%-9s saved" % name)
            continue
        if not kept.exists():
            changed += 1
            print("%-9s no saved copy" % name)
            continue
        a = kept.read_text(encoding="utf-8").splitlines()
        b = out.read_text(encoding="utf-8").splitlines()
        if a == b:
            print("%-9s same" % name)
            continue
        changed += 1
        diff = [l for l in difflib.unified_diff(a, b, lineterm="", n=0) if l[:1] in "+-" and l[:3] not in ("+++", "---")]
        print("%-9s CHANGED, %d lines" % (name, len(diff)))
        for l in diff[:6]:
            print("    " + l[:160])
    if not save:
        print("%d of %d changed" % (changed, len(CASES)))
    sys.exit(1 if changed and not save else 0)


if __name__ == "__main__":
    main()
