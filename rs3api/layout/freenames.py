"""Global names a Lua file reads or writes, from luac's listing, both encodings: GETTABUP/SETTABUP with the
name as an inline constant, and past 255 constants a LOADK of the name next to a read of the _ENV upvalue.
With --locals FILE, only names that are top-level locals there (what a moved section still needs).

usage: python -I freenames.py <file.lua> [--locals <origin.lua>]
"""
import re
import subprocess
import sys

LUAC = r"C:\Users\Techp\lua54\luac54.exe"
STD = set("""_G _ENV _VERSION arg assert collectgarbage coroutine debug dofile error getmetatable io ipairs load
loadfile math next os package pairs pcall print rawequal rawget rawlen rawset require select setmetatable string
table tonumber tostring type utf8 warn xpcall""".split())


def listing(path):
    return subprocess.run([LUAC, "-p", "-l", "-l", "-o", "nul", path], capture_output=True, text=True,
                          errors="replace").stdout


def free_names_rw(path):
    """(read, written) global names."""
    reads, writes = set(), set()
    lines = listing(path).splitlines()
    env_regs = {}
    for i, line in enumerate(lines):
        m = re.search(r"\b([GS])ETTABUP\s.*;\s*_ENV \"([A-Za-z_]\w*)\"", line)
        if m:
            (writes if m.group(1) == "S" else reads).add(m.group(2))
            continue
        m = re.search(r"\bGETUPVAL\s+(\d+)\s+\d+\s*;\s*_ENV", line)
        if m:
            env_regs[m.group(1)] = i
            continue
        m = re.search(r"\bLOADK\s+\d+\s+\d+\s*;\s*\"([A-Za-z_]\w*)\"", line)
        if m and any(i - at <= 3 for at in env_regs.values()):
            nxt = lines[i + 1] if i + 1 < len(lines) else ""
            (writes if re.search(r"\bSETTABLE\b", nxt) else reads).add(m.group(1))
    return reads - STD, writes - STD


def free_names(path):
    reads, writes = free_names_rw(path)
    return reads | writes


def top_locals(path):
    text = open(path, encoding="utf-8").read()
    out = set()
    for m in re.finditer(r"^local\s+(function\s+)?([A-Za-z_][\w, ]*)", text, re.M):
        for n in m.group(2).split(","):
            n = n.strip().split(" ")[0]
            if n:
                out.add(n)
    return out


def main():
    names = free_names(sys.argv[1])
    if "--locals" in sys.argv:
        names &= top_locals(sys.argv[sys.argv.index("--locals") + 1])
    print(" ".join(sorted(names)))


if __name__ == "__main__":
    main()
