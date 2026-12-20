"""Runs the review gate on a Quest_Helper pull request and writes one report.

    python questreview/gate.py <pr number>

Merges the PR onto origin's main in a scratch worktree, then runs the tests, CI's own format
check, lua-language-server on the lines the PR added, review.lua and check.py. The report lands
beside the worktree as pr<N>.txt.
"""

import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent))

from rs3api import lsp, paths  # noqa: E402
from rs3mcp.common import ROOT as DATA  # noqa: E402

QH = Path(os.environ.get("QUEST_HELPER") or paths.QUEST_HELPER)
WORK = Path(os.environ.get("QHREVIEW_DIR") or os.path.join(DATA, "qhreview"))
LUA = os.environ.get("RS3_LUA54") or "lua"
SH = shutil.which("sh") or "C:/Program Files/Git/usr/bin/sh.exe"


def git(*args, cwd=QH, check=True):
    p = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True, errors="replace")
    if check and p.returncode:
        sys.exit(f"git {' '.join(args)}: {p.stderr.strip()}")
    return p.stdout.strip()


def run(cmd, cwd, env=None):
    p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, errors="replace", env=env)
    return p.returncode, (p.stdout or "") + (p.stderr or "")


def link(target, at):
    if os.name == "nt":
        subprocess.run(["cmd", "/c", "mklink", "/J", str(at), str(target)], capture_output=True, check=True)
    else:
        os.symlink(target, at)


def worktree(pr):
    ref = f"refs/tmp/pr{pr}"
    git("fetch", "-q", "origin", "main")
    git("fetch", "-q", "origin", f"+refs/pull/{pr}/head:{ref}")
    work = WORK / f"pr{pr}"
    if work.exists():
        git("merge", "--abort", cwd=work, check=False)
        git("checkout", "-q", "--force", "--detach", "origin/main", cwd=work)
        git("clean", "-fdq", cwd=work)
    else:
        WORK.mkdir(parents=True, exist_ok=True)
        git("worktree", "add", "-q", "--detach", str(work), "origin/main")
    # .luarc.json reads the stubs from ../runescape-api-stubs
    stubs = WORK / "runescape-api-stubs"
    if not stubs.exists() and Path(paths.STUBS).exists():
        link(paths.STUBS, stubs)
    return work, ref


def tests(work, out):
    started = time.time()
    _, text = run([LUA, "tests/run.lua"], work)
    summary = re.findall(r"^\d+ run, \d+ failed$", text, re.M)
    out.append(f"tests      {summary[-1] if summary else 'no summary line, see the log'} ({time.time() - started:.0f}s)")
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if line.startswith("FAIL"):
            detail = lines[i + 1].strip() if i + 1 < len(lines) else ""
            out.append(f"  ! {line[4:].strip()}: {detail[:160]}")
    (WORK / f"{work.name}-tests.txt").write_text(text, encoding="utf-8")


def touched(work, out):
    code, text = run([SH, "scripts/ci/changes.sh"], work)
    out.append(f"changed    {text.strip().splitlines()[-1] if text.strip() else 'nothing'}")
    path = work / "touched.txt"
    return set(path.read_text(encoding="utf-8").split()) if code == 0 and path.exists() else set()


def style(work, out):
    code, text = run([SH, "scripts/ci/stylua.sh"], work, dict(os.environ, STYLUA="stylua"))
    lines = text.strip().splitlines()
    out.append(f"format     {lines[-1] if lines else 'no output'}")
    if code:
        out.extend(f"  ! {line}" for line in lines[:-1][:20])


# lua-ls warnings on the added lines
def types(work, lines_added, out):
    got = lsp.tool_lsp({"path": str(work), "level": "Warning", "limit": 1000000, "refresh": True})
    new = [r for r in got["rows"] if f"{r['file']}:{r['line']}" in lines_added]
    out.append(f"lua-ls     {len(new)} warning(s) on added lines, {got['found']} in the whole workspace")
    for r in new[:30]:
        out.append(f"  ! {r['file']}:{r['line']} [{r['rule']}] {r['message']}")


def quest_folders(work, ref):
    changed = git("diff", "--name-only", f"origin/main...{ref}", cwd=work).splitlines()
    return sorted({"quests/" + p.split("/")[1] for p in changed if p.startswith("quests/") and p.count("/") >= 2})


def spawns_for(work):
    own = work / "tests" / "fake" / "data" / "npc-spawns.csv"
    return str(own) if own.exists() else os.environ.get("QHREVIEW_SPAWNS", "")


def leads(work, folders, out):
    if not folders:
        out.append("review     no quest folders changed")
        return
    facts = WORK / f"{work.name}-facts.json"
    shutil.copy(HERE / "review.lua", work / "scripts" / "review.lua")
    _, text = run([LUA, "scripts/review.lua", "--facts", str(facts), *folders], work)
    (work / "scripts" / "review.lua").unlink()
    out.append("review     review.lua")
    out.extend("  " + line for line in text.strip().splitlines())
    if facts.exists():
        cmd = [sys.executable, str(HERE / "check.py"), str(facts)]
        if spawns_for(work):
            cmd.append(spawns_for(work))
        _, text = run(cmd, HERE)
        out.append("cache      check.py")
        out.extend("  " + line for line in text.strip().splitlines())


def main():
    pr = sys.argv[1].lstrip("#")
    work, ref = worktree(pr)
    out = [f"PR #{pr}  head {git('rev-parse', '--short', ref)} onto main {git('rev-parse', '--short', 'origin/main')}",
           f"worktree   {work}"]
    code, text = run(["git", "merge", "--no-edit", "-q", ref], work)
    if code:
        conflicts = git("diff", "--name-only", "--diff-filter=U", cwd=work, check=False)
        git("merge", "--abort", cwd=work, check=False)
        out.append(f"  ! does not merge onto main: {conflicts or text.strip()}")
    else:
        tests(work, out)
        lines_added = touched(work, out)
        style(work, out)
        types(work, lines_added, out)
        leads(work, quest_folders(work, ref), out)
    report = "\n".join(out) + "\n"
    (WORK / f"pr{pr}.txt").write_text(report, encoding="utf-8", newline="\n")
    print(report)


if __name__ == "__main__":
    main()
