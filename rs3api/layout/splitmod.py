"""Move a section of plugin_sim.lua into its own module under sim/, passing in the main-chunk locals it reads
and handing back the locals it defines that later code uses.

usage: python -I splitmod.py "<first line>" "<line after the section>" <module, e.g. drive/vars.lua> "<what it is>"
       add --dry to print the plan only

Refuses a section that writes a main-chunk local, or reads one assigned again after the section starts: a
module gets copies, so either would go stale. Run regress.py after every move.
"""
import re
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from freenames import free_names_rw  # noqa: E402

SIM = HERE / "plugin_sim.lua"


def top_locals(lines):
    out = []
    for line in lines:
        m = re.match(r"local\s+(?:function\s+)?([A-Za-z_][\w, ]*)", line)
        if m:
            for n in m.group(1).split(","):
                n = n.strip().split(" ")[0]
                if n and n not in out:
                    out.append(n)
    return out


def sub_code(line, pattern, repl):
    """re.sub on the code of one line, leaving strings and the comment alone."""
    out, code, i, quote = [], [], 0, None
    while i < len(line):
        ch = line[i]
        if quote:
            out.append(ch)
            if ch == "\\":
                out.append(line[i + 1:i + 2])
                i += 1
            elif ch == quote:
                quote = None
        elif ch in "\"'":
            out.append(re.sub(pattern, repl, "".join(code)))
            code, quote = [], ch
            out.append(ch)
        elif line.startswith("--", i):
            out.append(re.sub(pattern, repl, "".join(code)))
            return "".join(out) + line[i:]
        else:
            code.append(ch)
        i += 1
    out.append(re.sub(pattern, repl, "".join(code)))
    return "".join(out)


def main():
    argv = sys.argv[1:]
    dry = "--dry" in argv
    live, ok, back = [], [], []
    for flag, bag in (("--live", live), ("--ok", ok), ("--back", back)):
        while flag in argv:
            at = argv.index(flag)
            bag.append(argv[at + 1])
            del argv[at:at + 2]
    getters = []
    args = [a for a in argv if a != "--dry"]
    first, after, module, what = args
    lines = SIM.read_text(encoding="utf-8").split("\n")
    start = next(i for i, l in enumerate(lines) if l.rstrip() == first)
    end = next(i for i in range(start + 1, len(lines)) if lines[i].rstrip() == after)
    section, before, rest = lines[start:end], lines[:start], lines[end:]

    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8") as f:
        f.write("local S = ...\n" + "\n".join(section) + "\n")
        probe = f.name
    reads, writes = free_names_rw(probe)
    Path(probe).unlink()

    main_locals = top_locals(before)
    needed = [n for n in main_locals if n in reads or n in writes]
    written = [n for n in needed if n in writes]
    later = "\n".join(rest)
    # table fields end in a comma
    statements = "\n".join(l for l in rest if not l.rstrip().endswith(","))
    reassigned = [n for n in needed
                  if re.search(r"^\s*(?:[\w.,\s]*,\s*)?%s\s*(?:,[\w.\s,]*)?=[^=]" % re.escape(n), statements, re.M)]
    # assigned inside a function: changes during the run
    indented = "\n".join(l for l in lines if l[:1] in (" ", "\t") and not l.rstrip().endswith(",")
                         and not re.search(r"=\s*m\.\w+", l))
    reassigned += [n for n in needed if n not in reassigned and re.search(
        r"^\s+(?:[\w.,\s]*,\s*)?%s\s*(?:,[\w.\s,]*)?=[^=]" % re.escape(n), indented, re.M)
        and not re.search(r"^\s+local\s+(?:[\w,\s]*,\s*)?%s\b" % re.escape(n), indented, re.M)]
    # --ok: checked by hand, set once at load
    reassigned = [n for n in reassigned if n not in ok]
    defined = top_locals(section)
    code_after = re.sub(r'"[^"\n]*"|\'[^\'\n]*\'', '""', later)
    exports = [n for n in defined if re.search(r"\b%s\b" % re.escape(n), code_after)]
    # --live: read through a getter
    for name in live:
        if name in needed:
            needed.remove(name)
            reassigned = [n for n in reassigned if n != name]
            getter = name + "_live"
            section = [sub_code(l, r"(?<![\w.:])%s\b(?!\s*=[^=])" % re.escape(name), getter + "()") for l in section]
            needed.append(getter)
            getters.append((getter, name))

    # --back: set at load, handed back
    backs = []
    for name in back:
        nested = [l for l in section if l[:1] in (" ", "\t")
                  and re.search(r"^\s+(?:[\w.,\s]*,\s*)?%s\s*(?:,[\w.\s,]*)?=[^=]" % re.escape(name), l)
                  and not l.rstrip().endswith(",")]
        if nested:
            print("REFUSED: %s is assigned inside a function: %s" % (name, nested[0].strip()))
            sys.exit(1)
        if name in needed:
            written = [n for n in written if n != name]
            reassigned = [n for n in reassigned if n != name]
            backs.append(name)

    print("section: lines %d-%d (%d lines) -> sim/%s" % (start + 1, end, end - start, module))
    print("passes in %d: %s" % (len(needed), " ".join(needed)))
    print("hands back %d: %s" % (len(exports) + len(backs), " ".join(exports + backs)))
    if written or reassigned:
        print("REFUSED: writes %s; assigned again later: %s" % (written or "-", reassigned or "-"))
        sys.exit(1)
    if dry:
        return

    head = ["-- " + what, "local S = ..."]
    if needed:
        head.append("local %s =" % ", ".join(needed))
        head.append("    " + ", ".join("S." + n for n in needed))
    body = head + [""] + section
    if exports or backs:
        body += ["", "return { %s }" % ", ".join("%s = %s" % (n, n) for n in exports + backs)]
    out = HERE / "sim" / module
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(body) + "\n", encoding="utf-8", newline="")

    call = ["-- " + what]
    fields = ["%s = %s" % (n, n) for n in needed if n not in dict(getters)]
    fields += ["%s = function() return %s end" % (g, n) for g, n in getters]
    load = 'assert(loadfile(HERE .. "sim/%s"))({ %s })' % (module, ", ".join(fields))
    handed = exports + backs
    if handed:
        if exports:
            call.append("local %s" % ", ".join(exports))
        call.append("do")
        call.append("    local m = " + load)
        call.append("    %s = %s" % (", ".join(handed), ", ".join("m." + n for n in handed)))
        call.append("end")
    else:
        call.append(load)
    SIM.write_text("\n".join(before + call + rest), encoding="utf-8", newline="")
    print("moved; plugin_sim.lua now %d lines" % len(before + call + rest))


if __name__ == "__main__":
    main()
