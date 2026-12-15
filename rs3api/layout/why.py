"""Why each line a run never reached stayed unreached.

Unreached code lines are grouped into blocks, and each block is followed back to the first line
that did run, the line that stopped it:
- in a function that ran: the if that was never true, the else whose if was always true, the
  loop that never had an item, or the return every run left by
- in a function that never ran: Lua 5.4 builds a closure on the function's end line, so that
  line running means the function was made. Made and never called: a callback registered for a
  hook that never fired, a function passed to a call that never called it, a module function
  whose callers (found through the names other files require it under) never ran, or nothing
  calls it at all. Never made: the line that defines it never ran, so its own reason is followed
"""
import re


def innermost(funcs, line):
    """The smallest function holding line."""
    best = None
    for fn in funcs:
        if fn["first"] <= line <= fn["last"]:
            if best is None or fn["last"] - fn["first"] < best["last"] - best["first"]:
                best = fn
    return best


def parent_of(funcs, fn):
    """The function fn is made in; the file's main chunk for a top-level one."""
    best = None
    for p in funcs:
        # same first line: a sibling
        if p is fn or p["kind"] == "main" or p["first"] == fn["first"]:
            continue
        if p["first"] <= fn["first"] and fn["last"] <= p["last"]:
            if best is None or p["last"] - p["first"] < best["last"] - best["first"]:
                best = p
    return best or next((p for p in funcs if p["kind"] == "main"), None)


def blocks(active, done):
    """Runs of unreached code lines, split by any line that ran."""
    out, cur = [], []
    for ln in sorted(active):
        if ln in done:
            if cur:
                out.append(cur)
                cur = []
        else:
            cur.append(ln)
    if cur:
        out.append(cur)
    return out


def indent(s):
    s = s.expandtabs(4)
    return len(s) - len(s.lstrip())


def code(s):
    return s.split("--", 1)[0].strip()


def with_condition(src, ret, stop):
    """A return with the if around it, when there is one: if x == nil then … return."""
    text = code(src[ret - 1])
    if re.match(r"if\b", text):
        return text
    ind = indent(src[ret - 1])
    for ln in range(ret - 1, stop - 1, -1):
        t = code(src[ln - 1])
        if t and indent(src[ln - 1]) < ind:
            return t + " … " + text if re.match(r"(if|elseif)\b", t) else text
    return text


def matching_if(src, start, ind, stop):
    """The if or elseif at indent ind above start: the branch taken every time."""
    for ln in range(start, stop - 1, -1):
        t = code(src[ln - 1])
        if indent(src[ln - 1]) == ind and re.match(r"(if|elseif)\b", t):
            return ln, "condition always true", t
    return None


def guard_of(fn, first, done, src):
    """Why line first never ran in fn, which did run, as (line, kind, text)."""
    ind = indent(src[first - 1])
    head = code(src[first - 1])
    if head.startswith("elseif") or head == "else":
        return matching_if(src, first - 1, ind, max(fn["first"], 1))
    left = None
    for ln in range(first - 1, max(fn["first"], 1) - 1, -1):
        s = src[ln - 1]
        t = code(s)
        if not t:
            continue
        if left is None and ln in done and re.match(r"(return|break|goto)\b", t):
            left = ln
        if indent(s) >= ind:
            continue
        if ln not in done and t != "else":
            # never evaluated either: the reason sits further out
            ind = indent(s)
            continue
        if t == "else":
            return matching_if(src, ln - 1, indent(s), max(fn["first"], 1))
        if re.match(r"(if|elseif)\b", t):
            return ln, "condition never true", t
        if re.match(r"(for|while)\b", t):
            return ln, "loop never had an item", t
        break
    if left is not None:
        return left, "returned before here", with_condition(src, left, max(fn["first"], 1))
    before = [ln for ln in fn["lines"] if ln < first and ln in done]
    if not before:
        return None
    ln = max(before)
    return ln, "stopped after", code(src[ln - 1])


REQUIRE = re.compile(r"""\blocal\s+(\w+)\s*=\s*require\s*\(?\s*["']([^"']+)["']""")
HOOK = re.compile(r"""Subscribe\(\s*[\w.]*?(\w+)\s*,|subscribe\(\s*\w+\s*,\s*["'](\w+)["']""")
CALLEE = re.compile(r"([\w.:\[\]\"']+)\s*\((?:[^()]|\([^()]*\))*function\s*\(")
STORED = re.compile(r"([\w.\[\]\"']+)\s*=\s*function\s*\(")


class Modules:
    """Each file's module table, and the names other files require it under."""

    def __init__(self, sources):
        self.sources = sources
        self.table, self.aliases = {}, {}
        by_mod = {}
        for rel, src in sources.items():
            for t in reversed(src):
                if code(t):
                    m = re.fullmatch(r"return\s+(\w+)", code(t))
                    if m:
                        self.table[rel] = m.group(1)
                    break
            mod = rel[:-4] if rel.endswith(".lua") else rel
            by_mod[mod] = rel
            by_mod[mod.replace("/", ".")] = rel
        for rel, src in sources.items():
            for t in src:
                for m in REQUIRE.finditer(code(t)):
                    target = by_mod.get(m.group(2))
                    if target:
                        self.aliases.setdefault(target, []).append((rel, m.group(1)))

    def places(self, rel, name, fn, top):
        """[(file, line, call or value)] naming the function, or None when its name can't be
        followed (a method or field of a table made at run time)."""
        parts = re.split(r"[.:]", name)
        local = re.match(r"\s*local\s+function\s+%s\b" % re.escape(name), self.sources[rel][fn["first"] - 1])
        if local:
            wanted = [(rel, r"(?<![\w.:])%s\b" % re.escape(name))]
        elif len(parts) == 2 and top and self.table.get(rel) == parts[0]:
            # by name, or looked up with [ ]
            names = [(rel, parts[0])] + self.aliases.get(rel, [])
            wanted = [(r, r"\b%s(?:[.:]%s\b|\s*\[)" % (re.escape(a), re.escape(parts[1]))) for r, a in names]
        else:
            return None
        out = []
        for r, pat in wanted:
            for i, t in enumerate(self.sources[r], 1):
                if r == rel and fn["first"] <= i <= fn["last"]:
                    continue
                c = code(t)
                if re.fullmatch(r"local\s+[\w,\s]*", c):
                    continue
                hows = []
                for m in re.finditer(pat, c):
                    after = c[m.end():]
                    if m.group(0).endswith("["):
                        hows.append("lookup")
                    elif not re.match(r"\s*=[^=]", after):
                        hows.append("call" if re.match(r"\s*\(", after) else "value")
                if hows:
                    out.append((r, i, next(h for h in ("call", "lookup", "value") if h in hows)))
        return out


class Roots:
    def __init__(self, sources, done, funcs, ran, name_at):
        self.sources, self.done, self.funcs, self.ran_fn, self.name_at = sources, done, funcs, ran, name_at
        self.modules = Modules(sources)

    def ran(self, rel, line):
        return line in self.done.get(rel, set())

    def text(self, rel, line):
        src = self.sources.get(rel, [])
        return code(src[line - 1]) if 0 < line <= len(src) else ""

    def step(self, kind, rel, line, text=None, **more):
        out = {"kind": kind, "file": rel, "line": line, "text": self.text(rel, line) if text is None else text}
        out.update(more)
        return out

    def line(self, rel, line, seen, fn=None):
        """Steps explaining why this line of fn (the innermost holding it by default) never ran."""
        fns = self.funcs.get(rel, [])
        fn = fn or innermost(fns, line) or next((f for f in fns if f["kind"] == "main"), None)
        if fn is None:
            return [self.step("never reached", rel, line)]
        if fn["kind"] == "main" or self.ran_fn(fn, self.done.get(rel, set())):
            g = guard_of(fn, line, self.done.get(rel, set()) & fn["lines"], self.sources[rel])
            if g is None:
                return [self.step("never reached", rel, line)]
            return [self.step(g[1], rel, g[0], g[2])]
        return self.function(rel, fn, seen)

    def function(self, rel, fn, seen):
        """Steps explaining why a function that never ran was never called."""
        key = (rel, fn["first"], fn["last"])
        if key in seen:
            return [self.step("only called from itself", rel, fn["first"])]
        seen = seen | {key}
        src = self.sources[rel]
        name = self.name_at(src, fn["first"])
        made = self.ran(rel, fn["last"])
        parent = parent_of(self.funcs.get(rel, []), fn)
        if not made:
            here = self.step("never made", rel, fn["first"], name=name)
            if parent is None:
                return [here]
            return [here] + self.line(rel, fn["first"], seen, fn=parent)
        first = self.text(rel, fn["first"])
        if name == "(anonymous)":
            hook = HOOK.search(first)
            if hook:
                return [self.step("registered, never fired", rel, fn["first"], hook=hook.group(1) or hook.group(2))]
            callee = CALLEE.search(first)
            if callee:
                return [self.step("passed on, never called back", rel, fn["first"], callee=callee.group(1))]
            stored = STORED.search(first)
            return [self.step("made, never called", rel, fn["first"], name=stored.group(1) if stored else None)]
        top = parent is not None and parent["kind"] == "main"
        places = self.modules.places(rel, name, fn, top)
        if places is None:
            return [self.step("made, never called", rel, fn["first"], name=name)]
        if not places:
            return [self.step("nothing in the plugin calls it", rel, fn["first"], name=name)]
        handed = [p for p in places if p[2] == "value" and self.ran(p[0], p[1])]
        if handed:
            r, ln, _ = handed[0]
            return [self.step("handed on, never called", r, ln, name=name)]
        looked = [p for p in places if p[2] == "lookup" and self.ran(p[0], p[1])]
        if looked:
            r, ln, _ = looked[0]
            return [self.step("looked up by name, never this one", r, ln, name=name)]
        waiting = [p for p in places if not self.ran(p[0], p[1])]
        if not waiting:
            # named elsewhere: another function's name
            return [self.step("made, never called", rel, fn["first"], name=name)]
        r, ln, _ = waiting[0]
        here = self.step("called only from code that never ran", r, ln, name=name,
                         others=[(a, b) for a, b, _ in waiting[1:4]])
        return [here] + self.line(r, ln, seen)

    def group(self, rel, items):
        """Fills each item's steps."""
        fns = self.funcs.get(rel, [])
        for it in items:
            fn = innermost(fns, it["first"])
            if fn is not None and fn["kind"] == "function" and not self.ran_fn(fn, self.done.get(rel, set())):
                it["steps"] = self.function(rel, fn, frozenset())
            else:
                it["steps"] = self.line(rel, it["first"], frozenset())


def explain(rel, src, funcs, done, ran, name_at):
    """Every unreached block of one file."""
    active = set().union(*(fn["lines"] for fn in funcs)) if funcs else set()
    out = []
    for blk in blocks(active, done & active):
        item = {"file": rel, "first": blk[0], "last": blk[-1], "lines": len(blk)}
        fn = innermost(funcs, blk[0])
        if fn is not None and fn["kind"] == "function" and not ran(fn, done):
            item["function"] = name_at(src, fn["first"])
            item["functionLine"], item["functionLast"] = fn["first"], fn["last"]
        out.append(item)
    return out


def roots(items):
    """Root line -> its chains and every block it holds back, most lines first."""
    out = {}
    for it in items:
        root = it["steps"][-1]
        g = out.setdefault((root["file"], root["line"], root["kind"]),
                           {"root": root, "chains": [], "held": [], "lines": 0})
        g["held"].append(it)
        g["lines"] += it["lines"]
        if len(it["steps"]) > 1 and len(g["chains"]) < 3:
            g["chains"].append(it["steps"])
    return sorted(out.values(), key=lambda g: -g["lines"])
