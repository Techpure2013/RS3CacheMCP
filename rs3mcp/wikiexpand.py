"""
Wiki template expansion, as much of it as a drop table's rates need.

A shared drop table on the RS3 wiki is a template whose rates are formulas.
{{DropsLineEffigy|level=98}} works out floor(45000000/floor(level/2)^2) through #vardefine,
#ifexpr and #expr, and each Rare drop table line goes through {{CalculateRDTNaked}}. This expands
those the way MediaWiki's parser functions would. Any other template call stays as text with its
arguments expanded, so the DropsLine calls inside come out ready for wiki.templates().

A Lua module can't run here. The two drop tables lean on were read and are done natively: MinMax,
behind {{max}} and {{min}}, and CharmSF, which only rounds a charm rate to three figures for
display, so the rate goes through as written. Anything else raises Unworkable, and the caller lists
the table instead of guessing at it.
"""

import math
import re
from functools import lru_cache


class Unworkable(Exception):
    """Something that can't be worked out here; the message says what."""


# templates worth expanding; the rest stay text
EXPAND = re.compile(r"^(DropsLine.+|Calculate.*)$")
DEPTH = 24
CASE = {"lc": str.lower, "uc": str.upper, "lcfirst": lambda s: s[:1].lower() + s[1:],
        "ucfirst": lambda s: s[:1].upper() + s[1:]}
# words Title case keeps lower
SMALL = {"a", "an", "the", "and", "but", "or", "for", "nor", "on", "in", "at", "to", "from", "by", "of"}


def title_case(s):
    """Module:Title case's title: every word lowered, then capitalised unless it is a small word."""
    words = [w.lower() for w in s.strip().split(" ")]
    return " ".join(w[:1].upper() + w[1:] if i == 0 or w not in SMALL else w for i, w in enumerate(words))


class _Text:
    __slots__ = ("s",)

    def __init__(self, s):
        self.s = s


class _Param:
    __slots__ = ("name", "default")

    def __init__(self, name, default):
        self.name = name
        self.default = default


class _Call:
    __slots__ = ("parts",)

    def __init__(self, parts):
        self.parts = parts


def _nodes(s, i, closer, split=True):
    """Read s from i into nodes. With a closer, stop after it, splitting on | at this level, and
    return (parts, index after the closer). Without one, read to the end."""
    parts, cur, buf = [], [], []

    def flush():
        if buf:
            cur.append(_Text("".join(buf)))
            del buf[:]

    n = len(s)
    while i < n:
        if closer and s.startswith(closer, i):
            flush()
            parts.append(cur)
            return parts, i + len(closer)
        if s.startswith("{{", i):
            end = i
            while end < n and s[end] == "{":
                end += 1
            run = end - i
            if run not in (2, 3):
                raise Unworkable("a run of %d braces" % run)
            flush()
            inner, i = _nodes(s, i + run, "}" * run)
            cur.append(_Call(inner) if run == 2 else _Param(inner[0], inner[1] if len(inner) > 1 else None))
            continue
        if s.startswith("[[", i):
            flush()
            inner, i = _nodes(s, i + 2, "]]", split=False)
            cur.append(_Text("[["))
            cur.extend(inner[0])
            cur.append(_Text("]]"))
            continue
        if closer and split and s[i] == "|":
            flush()
            parts.append(cur)
            cur = []
            i += 1
            continue
        buf.append(s[i])
        i += 1
    if closer:
        raise Unworkable("a %s that never closes" % closer.replace("}", "{").replace("]", "["))
    flush()
    return [cur], n


@lru_cache(maxsize=512)
def _parsed(src):
    return _nodes(src, 0, None)[0][0]


def transcluded(src):
    """A template's source as a page that includes it sees it."""
    src = re.sub(r"<!--.*?-->", "", src, flags=re.S)
    if "<onlyinclude>" in src:
        src = "".join(re.findall(r"<onlyinclude>(.*?)</onlyinclude>", src, flags=re.S))
    src = re.sub(r"<noinclude>.*?(?:</noinclude>|$)", "", src, flags=re.S)
    return src.replace("<includeonly>", "").replace("</includeonly>", "")


def title(name):
    """A template name as the wiki files it: no Template: prefix, single spaces, first letter up."""
    name = re.sub(r"[\s_]+", " ", name).strip()
    if name.lower().startswith("template:"):
        name = name[9:].strip()
    return name[:1].upper() + name[1:]


_NUMBER = re.compile(r"^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$")


def _same(a, b):
    """#ifeq and #switch: two numbers compare as numbers, anything else as text."""
    a, b = a.strip(), b.strip()
    if _NUMBER.match(a) and _NUMBER.match(b):
        return float(a) == float(b)
    return a == b


def number_text(v):
    """A number the way #expr prints one: whole numbers bare, others to 14 figures."""
    if math.isnan(v) or math.isinf(v):
        raise Unworkable("a number out of range")
    if v == int(v) and abs(v) < 1e15:
        return str(int(v))
    return "%.14G" % v


# --------------------------------------------------------------------------- #expr
_TOKEN = re.compile(r"\s*(?:(\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)"
                    r"|(<=|>=|<>|!=|[-+*/^()=<>])|([A-Za-z]+))")
# ParserFunctions precedences; unary minus binds at 10
BINARY = {"^": 8, "*": 7, "/": 7, "div": 7, "mod": 7, "+": 6, "-": 6, "round": 5,
          "=": 4, "<>": 4, "!=": 4, "<": 4, ">": 4, "<=": 4, ">=": 4, "and": 3, "or": 2}
UNARY = {"not": lambda v: float(v == 0), "floor": math.floor, "ceil": math.ceil, "abs": abs,
         "trunc": math.trunc, "ln": math.log, "exp": math.exp, "sqrt": math.sqrt, "sin": math.sin,
         "cos": math.cos, "tan": math.tan, "asin": math.asin, "acos": math.acos, "atan": math.atan}


def _tokens(text):
    out, i = [], 0
    text = text.strip()
    while i < len(text):
        m = _TOKEN.match(text, i)
        if not m:
            raise Unworkable("%r is not an expression" % text)
        if m.group(1):
            out.append(float(m.group(1)))
        elif m.group(2):
            out.append(m.group(2))
        else:
            out.append(m.group(3).lower())
        i = m.end()
    return out


def _round(x, places):
    """PHP's round: halves go away from zero."""
    scale = 10.0 ** places
    return math.copysign(math.floor(abs(x) * scale + 0.5) / scale, x)


def _binary(op, a, b, text):
    if op == "+":
        return a + b
    if op == "-":
        return a - b
    if op == "*":
        return a * b
    if op in ("/", "div"):
        if b == 0:
            raise Unworkable("division by zero in %r" % text)
        return a / b
    if op == "mod":
        # PHP truncates both to integers
        a, b = int(a), int(b)
        if b == 0:
            raise Unworkable("division by zero in %r" % text)
        return float(math.fmod(a, b))
    if op == "^":
        try:
            return math.pow(a, b)
        except (ValueError, OverflowError):
            raise Unworkable("a power out of range in %r" % text)
    if op == "round":
        return _round(a, int(b))
    if op == "and":
        return float(a != 0 and b != 0)
    if op == "or":
        return float(a != 0 or b != 0)
    return float({"=": a == b, "<>": a != b, "!=": a != b, "<": a < b, ">": a > b,
                  "<=": a <= b, ">=": a >= b}[op])


def evaluate(text):
    """An #expr expression's value."""
    toks = _tokens(text)
    if not toks:
        raise Unworkable("an empty expression")
    at = [0]

    def peek():
        return toks[at[0]] if at[0] < len(toks) else None

    def take():
        tok = peek()
        at[0] += 1
        return tok

    def operand():
        tok = take()
        if isinstance(tok, float):
            return tok
        if tok == "(":
            v = climb(0)
            if take() != ")":
                raise Unworkable("unbalanced brackets in %r" % text)
            return v
        if tok == "-":
            return -climb(10)
        if tok == "+":
            return climb(10)
        if tok in UNARY:
            try:
                return float(UNARY[tok](climb(9)))
            except (ValueError, OverflowError):
                raise Unworkable("%s out of range in %r" % (tok, text))
        if tok == "pi":
            return math.pi
        if tok == "e":
            return math.e
        raise Unworkable("%r is not an expression" % text)

    def climb(least):
        left = operand()
        while True:
            tok = peek()
            prec = BINARY.get(tok) if isinstance(tok, str) else None
            if prec is None or prec <= least:
                return left
            take()
            left = _binary(tok, left, climb(prec), text)

    value = climb(0)
    if peek() is not None:
        raise Unworkable("%r is not an expression" % text)
    return value


# --------------------------------------------------------------------------- expansion
def _named(nodes):
    """An argument split at its first = into name and value nodes; (None, nodes) without one."""
    for k, node in enumerate(nodes):
        if isinstance(node, _Text) and "=" in node.s:
            before, _, after = node.s.partition("=")
            return nodes[:k] + [_Text(before)], [_Text(after)] + nodes[k + 1:]
    return None, nodes


class _Frame:
    """One template being expanded: its arguments, read when first needed in the caller's frame."""

    def __init__(self, args, fetch, store, depth):
        self.args = args
        self.fetch = fetch
        self.store = store
        self.depth = depth
        self.read = {}

    def arg(self, name):
        if name in self.read:
            return self.read[name]
        got = self.args.get(name)
        if got is None:
            return None
        if isinstance(got, str):
            value = got
        else:
            nodes, frame, named = got
            value = frame.text(nodes)
            # only named arguments get trimmed
            if named:
                value = value.strip()
        self.read[name] = value
        return value

    def text(self, nodes):
        return "".join(self.node(n) for n in nodes)

    def node(self, n):
        if isinstance(n, _Text):
            return n.s
        if isinstance(n, _Param):
            name = self.text(n.name).strip()
            value = self.arg(name)
            if value is not None:
                return value
            if n.default is not None:
                return self.text(n.default)
            return "{{{%s}}}" % name
        return self.call(n.parts)

    def call(self, parts):
        head = self.text(parts[0])
        bare = head.strip()
        if bare.startswith("#") and ":" in bare:
            fn, _, first = bare.partition(":")
            return self.function(fn.strip().lower(), first.strip(), parts[1:])
        word, colon, rest = bare.partition(":")
        if colon and word.strip().lower() in CASE:
            return CASE[word.strip().lower()](rest.strip())
        name = title(bare)
        if name in ("Max", "Min"):
            return self.minmax(name, parts[1:])
        if name == "Title case":
            return title_case(self.text(parts[1])) if len(parts) > 1 else ""
        if EXPAND.match(name):
            return self.transclude(name, parts[1:])
        return "{{" + head + "".join("|" + self.text(p) for p in parts[1:]) + "}}"

    def bind(self, parts):
        args, pos = {}, 0
        for p in parts:
            key, value = _named(p)
            if key is None:
                pos += 1
                args[str(pos)] = (p, self, False)
            else:
                args[self.text(key).strip()] = (value, self, True)
        return args

    def transclude(self, name, parts, hops=0):
        if self.depth >= DEPTH or hops > 3:
            raise Unworkable("Template:%s nests too deep" % name)
        src = self.fetch("Template:" + name) if self.fetch else None
        if src is None:
            raise Unworkable("Template:%s could not be read" % name)
        moved = re.match(r"\s*#REDIRECT\s*\[\[([^\]|#]+)", src, re.I)
        if moved:
            return self.transclude(title(moved.group(1)), parts, hops + 1)
        frame = _Frame(self.bind(parts), self.fetch, self.store, self.depth + 1)
        return frame.text(_parsed(transcluded(src)))

    def function(self, fn, first, rest):
        if fn == "#if":
            return self.branch(rest, 0 if first else 1)
        if fn == "#ifeq":
            other = self.text(rest[0]) if rest else ""
            return self.branch(rest[1:], 0 if _same(first, other) else 1)
        if fn == "#ifexpr":
            return self.branch(rest, 0 if first and evaluate(first) != 0 else 1)
        if fn == "#expr":
            return number_text(evaluate(first)) if first else ""
        if fn == "#switch":
            return self.switch(first, rest)
        if fn == "#var":
            value = self.store.get(first, "")
            if value == "" and rest:
                return self.text(rest[0]).strip()
            return value
        if fn == "#vardefine":
            # one store per page, like Variables
            self.store[first] = self.text(rest[0]).strip() if rest else ""
            return ""
        if fn == "#invoke":
            return self.invoke(first, rest)
        raise Unworkable("the parser function %s" % fn)

    def branch(self, parts, k):
        return self.text(parts[k]).strip() if len(parts) > k else ""

    def switch(self, value, parts):
        hit, fallback = False, None
        for p in parts:
            key, result = _named(p)
            if key is None:
                if _same(value, self.text(p)):
                    hit = True
                continue
            case = self.text(key).strip()
            if hit or _same(value, case):
                return self.text(result).strip()
            if case == "#default":
                fallback = result
        if parts and _named(parts[-1])[0] is None:
            return self.text(parts[-1]).strip()
        return self.text(fallback).strip() if fallback is not None else ""

    def minmax(self, name, parts):
        """{{max}} and {{min}} as Module:MinMax does them: each numbered argument as a number with
        its commas dropped, or as an #expr, and one that is neither skipped."""
        nums = []
        for p in parts:
            if _named(p)[0] is not None:
                continue
            raw = self.text(p).strip()
            try:
                nums.append(float(raw.replace(",", "")))
                continue
            except ValueError:
                pass
            try:
                nums.append(evaluate(raw))
            except Unworkable:
                pass
        if not nums:
            return ""
        return number_text(max(nums) if name == "Max" else min(nums))

    def invoke(self, module, parts):
        func = self.text(parts[0]).strip() if parts else ""
        if title(module) == "CharmSF" and func in ("main", "_main"):
            # CharmSF only rounds for display
            return self.text(parts[1]).strip() if len(parts) > 1 else ""
        if title(module) == "Title case" and func == "title":
            return title_case(self.text(parts[1])) if len(parts) > 1 else ""
        raise Unworkable("the Lua module %s (%s)" % (title(module), func))


def expand(text, args=None, fetch=None, store=None):
    """text with its {{{parameters}}}, parser functions and drop-table templates worked out.

    args fills the parameters, fetch(title) returns a page's source, and store is the #vardefine
    store, which the wiki shares across a whole page, so pass one per page."""
    frame = _Frame(dict(args or {}), fetch, {} if store is None else store, 0)
    return frame.text(_parsed(text))


def expand_call(call, fetch, store=None):
    """One {{Template|...}} call off a page: its template's source expanded with its arguments,
    whatever the template is called."""
    nodes = _parsed(call.strip())
    if len(nodes) != 1 or not isinstance(nodes[0], _Call):
        raise Unworkable("%r is not one template call" % call[:60])
    frame = _Frame({}, fetch, {} if store is None else store, 0)
    parts = nodes[0].parts
    return frame.transclude(title(frame.text(parts[0])), parts[1:])
