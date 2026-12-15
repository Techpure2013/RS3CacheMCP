"""Names a Lua file reads or writes as globals while also declaring them local.

Such a name was used above its `local` line, or inside that local's own initializer,
so it binds to the global (nil) and fails only at run time.
usage: python globals_check.py file.lua [more.lua]
"""
import re
import subprocess
import sys

LUAC = r"C:\Users\Techp\lua54\luac54.exe"
# builtins are read on purpose
BUILTINS = {"next", "pairs", "ipairs", "type", "tostring", "tonumber", "select", "error", "assert", "pcall",
            "xpcall", "rawget", "rawset", "rawequal", "rawlen", "setmetatable", "getmetatable", "print",
            "load", "loadfile", "dofile", "require", "string", "table", "math", "os", "io", "debug",
            "coroutine", "utf8", "collectgarbage", "_G", "_VERSION", "arg"}


def check(path):
    listing = subprocess.run([LUAC, "-p", "-l", path], capture_output=True, text=True)
    if listing.returncode != 0:
        return ["%s: %s" % (path, listing.stderr.strip())]
    src = open(path, encoding="utf-8").read()
    # file-level locals only
    declared = set()
    for names in re.findall(r"^local\s+(?!function\b)([\w\t ,]+?)\s*(?:=|$)", src, re.M):
        declared.update(n.strip() for n in names.split(",") if n.strip())
    declared.update(re.findall(r"^local\s+function\s+(\w+)", src, re.M))
    found = []
    for line, op, name in re.findall(r"\[(\d+)\]\s+(GETTABUP|SETTABUP)\b.*?_ENV \"(\w+)\"", listing.stdout):
        if name in declared and name not in BUILTINS:
            found.append("%s:%s %s global %r, but %r is declared local in this file"
                         % (path, line, "reads" if op == "GETTABUP" else "writes", name, name))
    return found


if __name__ == "__main__":
    problems = [p for f in sys.argv[1:] for p in check(f)]
    print("\n".join(problems) or "no global use of a local name")
    sys.exit(1 if problems else 0)
