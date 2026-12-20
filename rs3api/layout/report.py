"""A plugin's code report from a trace pass, with the code at every finding.

    python -I report.py <trace.json> [measure.txt | -] [out.html]

trace.json comes from plugin_sim with RS3_SIM_FINDINGS=<file> (its
.lines file sits beside it); measure.txt is an ordinary run's output,
for the leak checks. The report never names the tooling.
"""
import collections
import datetime
import html
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import coverage  # noqa: E402
import why  # noqa: E402

from limits import (CALL_NAME, CALLS_PER_S, CARDS_EACH, FAKE_ONLY, FAULT_BLOCKS, FORCE_CARDS,  # noqa: E402
                    FORCE_QUIET, HANDLER_MS, KB_PER_S, LEAK_CARDS, LET_GO, LIBRARY, MS_PER_S)


def num(v):
    """1,234 style."""
    return "{:,.0f}".format(v)


def call_phrase(name):
    """What a line does into the client, as a sentence start."""
    if name == "index":
        return "Reads fields of a client object"
    if name == "newindex":
        return "Writes fields of a client object"
    return "Calls <code>%s</code>" % esc(name)


class Source:
    """Plugin files, read once, with their functions from luac."""

    def __init__(self, plugins):
        self.plugins = {name: os.path.normpath(d) for name, d in plugins.items()}
        self.text, self.funcs, self.files = {}, {}, {}
        # each plugin's own name, from its manifest
        self.names = {}
        for name, d in self.plugins.items():
            try:
                with open(os.path.join(d, "plugin.json"), encoding="utf-8") as f:
                    self.names[name] = json.load(f).get("name") or name
            except (OSError, ValueError):
                self.names[name] = name

    def name(self, plugin):
        return self.names.get(plugin, plugin)

    def owner(self, path):
        if not path:
            return None
        p = os.path.normcase(os.path.normpath(path))
        best = None
        for name, d in self.plugins.items():
            dd = os.path.normcase(d)
            if p.startswith(dd) and (best is None or len(dd) > len(os.path.normcase(self.plugins[best]))):
                best = name
        return best

    def rel(self, path, main):
        who = self.owner(path)
        if who is None:
            return path
        r = os.path.relpath(os.path.normpath(path), self.plugins[who]).replace("\\", "/")
        return r if who == main else "%s: %s" % (self.name(who), r)

    def brief(self, msg, main):
        """An error as file:line: why, the file as the plugin names it, no call or traceback."""
        first = (msg or "").split("\n", 1)[0].strip()
        first = re.sub(r"^forced call [^:]+: ", "", first)
        m = re.match(r"^(\S*?\.lua):(\d+): (.*)$", first)
        if not m:
            return first
        # chunk name, cut short by Lua
        tail = m.group(1).replace("\\", "/").lstrip(".")
        best = None
        for name, d in self.plugins.items():
            for rel in self._files(d):
                if (rel.endswith(tail.lstrip("/")) or tail.endswith("/" + rel)) and (best is None or len(rel) > len(best[1])):
                    best = (name, rel)
        if best is None:
            # raised by the sim, not the plugin
            return m.group(3)
        where = best[1] if best[0] == main else "%s: %s" % (self.name(best[0]), best[1])
        return "%s:%s: %s" % (where, m.group(2), m.group(3))

    def _files(self, d):
        """A plugin's .lua files, relative to it."""
        if d not in self.files:
            self.files[d] = [os.path.relpath(os.path.join(b, f), d).replace("\\", "/")
                             for b, _, fs in os.walk(d) for f in fs if f.endswith(".lua")]
        return self.files[d]

    def lines(self, path):
        if path not in self.text:
            try:
                with open(path, encoding="utf-8", errors="replace") as f:
                    self.text[path] = f.read().splitlines()
            except OSError:
                self.text[path] = []
        return self.text[path]

    def line(self, path, n):
        src = self.lines(path)
        return src[n - 1].strip() if 0 < n <= len(src) else ""

    def statement_start(self, path, line):
        """The line a statement opens on, when this line only closes it: `end)`, `})`, `)`."""
        src = self.lines(path)
        if not 0 < line <= len(src):
            return line
        if not re.fullmatch(r"\s*(?:end\b|[)}\]])[\s)}\],;]*(?:end\b[\s)}\],;]*)*", strip_lua(src[line - 1])):
            return line
        depth = 0
        for ln in range(line, max(0, line - 400), -1):
            text = strip_lua(src[ln - 1])
            for tok in reversed(re.findall(r"[(){}\[\]]|\b(?:end|function|do|if|elseif|repeat|until|while|for)\b", text)):
                if tok in (")", "}", "]", "end", "until"):
                    depth += 1
                elif tok in ("(", "{", "[", "function", "if", "repeat", "for", "while"):
                    depth -= 1
                elif tok == "do" and not re.search(r"\b(?:for|while)\b.*\bdo\b", text):
                    depth -= 1
            if depth <= 0:
                return ln
        return line

    def statement_text(self, path, line):
        """The statement's opening line, and how many lines it runs to this one."""
        start = self.statement_start(path, line)
        return self.line(path, start), start

    def function_at(self, path, line):
        if path not in self.funcs:
            self.funcs[path] = coverage.functions_of(path) if os.path.exists(path) else []
        around = sorted((fn for fn in self.funcs[path]
                         if fn["kind"] == "function" and fn["first"] <= line <= fn["last"]),
                        key=lambda fn: -fn["first"])
        if not around:
            return "top level"
        names = [coverage.name_at(self.lines(path), fn["first"]) for fn in around]
        if names[0] != "(anonymous)":
            return names[0]
        # inline: name the outer function
        outer = next((n for n in names[1:] if n != "(anonymous)"), None)
        return "a function inside %s" % outer if outer else "an inline function"


def esc(s):
    return html.escape(str(s))


def strip_lua(text):
    """A line without its strings and comment, for counting brackets and blocks."""
    text = re.sub(r'"(?:[^"\\]|\\.)*"|\'(?:[^\'\\]|\\.)*\'', '""', text)
    return text.split("--", 1)[0]


class Page:
    def __init__(self, src, main):
        self.src, self.main = src, main

    def code(self, path, line, before=2, after=2):
        src = self.src.lines(path)
        lo, hi = max(1, line - before), min(len(src), line + after)
        if not src or lo > hi:
            return '<div class="small">source not found</div>'
        width = len(str(hi))
        rows = []
        for n in range(lo, hi + 1):
            cls = ' class="hit"' if n == line else ""
            rows.append('<span%s><span class="ln">%s</span>%s</span>' % (cls, str(n).rjust(width),
                                                                         esc(src[n - 1].rstrip()) or " "))
        return '<pre class="code">' + "".join(rows) + "</pre>"

    def block(self, path, first, last, mark=(), head=34, tail=10):
        """Lines first to last; a long one keeps its start and end and says what it leaves out."""
        src = self.src.lines(path)
        first, last = max(1, first), min(len(src), last)
        if not src or first > last:
            return '<div class="small">source not found</div>'
        width = len(str(last))
        shown = list(range(first, last + 1))
        gap = None
        if len(shown) > head + tail + 4:
            gap = (shown[head], shown[-tail - 1])
            shown = shown[:head] + shown[-tail:]
        rows = []
        for n in shown:
            if gap and n == gap[1] + 1:
                rows.append('<span class="gap">&hellip; lines %d to %d left out (%d lines) &hellip;</span>' % (
                    gap[0], gap[1], gap[1] - gap[0] + 1))
            cls = ' class="hit"' if n in mark else ""
            rows.append('<span%s><span class="ln">%s</span>%s</span>' % (cls, str(n).rjust(width),
                                                                         esc(src[n - 1].rstrip()) or " "))
        return '<pre class="code">' + "".join(rows) + "</pre>"

    def card_html(self, kind, title_html, facts, body):
        return ('<section class="finding"><div class="head"><span class="chip %s">%s</span><h3>%s</h3></div>'
                '<p class="facts">%s</p>%s</section>' % (kind, esc(KIND_LABEL[kind]), title_html, facts, body))

    def where(self, path, line):
        return '<div class="where"><code>%s:%d</code> &middot; <code>%s</code></div>' % (
            esc(self.src.rel(path, self.main)), line, esc(self.src.function_at(path, line)))

    def chain(self, frames):
        if len(frames) <= 1:
            return ""
        items = "".join("<li><code>%s:%d</code> &middot; <code>%s</code></li>" % (
            esc(self.src.rel(p, self.main)), l, esc(self.src.function_at(p, l))) for p, l in frames)
        return '<div class="chain"><span class="label">Called through</span><ol>%s</ol></div>' % items

    def card(self, kind, title, facts, body):
        return ('<section class="finding"><div class="head"><span class="chip %s">%s</span><h3>%s</h3></div>'
                '<p class="facts">%s</p>%s</section>' % (kind, esc(KIND_LABEL[kind]), esc(title), facts, body))

    def at_cell(self, path, line):
        return '<code>%s:%d</code><div class="fn">%s</div>' % (
            esc(self.src.rel(path, self.main)), line, esc(self.src.function_at(path, line)))

    def code_cell(self, path, line):
        text, start = self.src.statement_text(path, line)
        span = '<div class="fn">a statement over lines %d to %d</div>' % (start, line) if start != line else ""
        return "<code>%s</code>%s" % (esc(text), span)


KIND_LABEL = {"err": "Error", "leak": "Leak", "net": "Request", "read": "No data", "hot": "Hot spot",
              "slow": "Slow call", "cold": "Never ran", "fail": "Failed", "held": "Held up"}


def parse_calls(text):
    """The per-call table of an ordinary run: (plugin, call) -> calls, avg and max game ms."""
    out = {}
    row = re.compile(r"^(\S+)\s+(.+?)\s+(\d+)\s+-?[\d.]+\+?\s+[\d.]+\s+[\d.]+\s+([\d.]+)\s+([\d.]+)\s*$")
    for line in text.splitlines():
        m = row.match(line)
        if m:
            out[(m.group(1), m.group(2).strip())] = {"calls": int(m.group(3)), "avg": float(m.group(4)),
                                                     "max": float(m.group(5))}
    return out


def parse_checks(text):
    """The leak checks from an ordinary run's output."""
    rows = []
    for line in text.splitlines():
        m = re.match(r"^old copies kept: (.*)$", line)
        if m:
            rows.append(("Old copies kept after reloads", m.group(1)))
            continue
        m = re.match(r"^(\w+)LayerReady reopened (\d+) times: (.*)$", line)
        if m:
            rows.append(("%s panel reopened %s times" % (m.group(1), m.group(2)), m.group(3)))
            continue
        m = re.match(r"^idle (\S+): (.*)$", line)
        if m:
            rows.append(("Idle " + m.group(1), m.group(2)))
            continue
        m = re.match(r"^churn (\w+?)(?:Entity)?Added, (\d+) a cycle: (.*)$", line)
        if m:
            rows.append(("%s arriving and leaving, %s a cycle" % (m.group(1), m.group(2)), m.group(3)))
            continue
        m = re.match(r"^relog and world hop: (.*)$", line)
        if m:
            rows.append(("Relog and world hop", m.group(1)))
            continue
        m = re.match(r"^repeat (\w+) x(\d+): (.*)$", line)
        if m:
            rows.append(("%s fired %s more times" % (m.group(1), m.group(2)), m.group(3)))
            continue
        m = re.match(r"^dependency (\S+) \(\d+\) reloaded (.*)$", line)
        if m:
            rows.append(("%s reloaded underneath" % m.group(1), m.group(2)))
            continue
        m = re.match(r"^load in game, estimated: ([\d. ]+) ms", line)
        if m:
            loads = m.group(1).split()
            rows.append(("Load, estimated in game", "%s ms first, %s ms a reload" % (loads[0], loads[-1])))
    return rows


NEVER_TITLE = {
    "condition never true": "This condition was never true",
    "condition always true": "This condition was always true, so the branches after it never ran",
    "loop never had an item": "This loop never had anything to go over",
    "returned before here": "Every run returned here, before the code below it",
    "stopped after": "Every run stopped after this line",
    "made, never called": "Made here, never called",
    "handed on, never called": "Handed on here, never called",
    "passed on, never called back": "Passed to {callee}, which never called it",
    "registered, never fired": "Registered for {hook}, which never fired",
    "looked up by name, never this one": "Looked up by name here, never under this name",
    "nothing in the plugin calls it": "Nothing in the plugin calls this",
    "never reached": "No line before this ran",
    "only called from itself": "Called only from inside itself",
}
NEVER_CARDS, NEVER_MIN, NEVER_ROW = 6, 30, 15


def never_title(root):
    title = NEVER_TITLE.get(root["kind"], root["kind"])
    return esc(title).replace("{callee}", "<code>%s</code>" % esc(root.get("callee") or "a call")).replace(
        "{hook}", "<code>%s</code>" % esc(root.get("hook") or "a hook"))


def bare_condition(text):
    m = re.match(r"(?:else)?if\s+(.+?)\s+then\b", text)
    return m.group(1) if m else text


def never_said(root):
    """What happened at the stopping line, in a sentence."""
    c = lambda s: "<code>%s</code>" % esc(s)  # noqa: E731
    k, text, name = root["kind"], root["text"], root.get("name") or "it"
    said = {
        "condition never true": "%s was false every time this line ran, so the code under it never ran." % c(bare_condition(text)),
        "condition always true": "%s was true every time this line ran, so the branches after it never ran." % c(bare_condition(text)),
        "loop never had an item": "Every time this loop ran it had nothing to go over, so its body never ran.",
        "returned before here": "Every run left by this return, so the code after it never ran.",
        "stopped after": "No run went past this line.",
        "made, never called": "%s was made here, and nothing called it in the test runs." % c(name),
        "handed on, never called": "%s was handed on here, stored or passed along, and nothing called it in the test runs." % c(name),
        "passed on, never called back": "This function was passed to %s, which never called it in the test runs." % c(root.get("callee") or "a call"),
        "registered, never fired": "This handler was registered for %s, which never fired for it in the test runs." % c(root.get("hook") or "a hook"),
        "looked up by name, never this one": "Functions are looked up by name here, and %s was never the one asked for." % c(name),
        "nothing in the plugin calls it": "No line in the plugin calls %s, so this code cannot run." % c(name),
        "never reached": "No earlier line of this code ran.",
        "only called from itself": "%s is called only from inside itself." % c(name),
    }
    return said.get(k, esc(k))


def never_step(step, pg, path_of):
    at = "<code>%s:%d</code>" % (esc(step["file"]), step["line"])
    name = "<code>%s</code>" % esc(step.get("name") or "it")
    if step["kind"] == "never made":
        return "%s at %s is never made: the code that defines it never ran" % (name, at)
    if step["kind"] == "called only from code that never ran":
        also = ", ".join("<code>%s:%d</code>" % (esc(a), b) for a, b in step.get("others") or [])
        return "%s is called from %s%s, and that never ran" % (name, at, " (also from %s)" % also if also else "")
    return "%s: %s" % (at, never_title(step))


def never_ran(groups, pg, root_dir, src, main_name, missing):
    """Every line that never ran, under the line that stopped it."""
    path_of = lambda rel: os.path.join(root_dir, rel)  # noqa: E731
    cards, rows, small = [], [], collections.defaultdict(list)
    for i, g in enumerate(groups):
        r = g["root"]
        held = sorted(g["held"], key=lambda h: -h["lines"])
        files = {h["file"] for h in held}
        if i < NEVER_CARDS and g["lines"] >= NEVER_MIN:
            big = held[0]
            first = big.get("functionLine", big["first"])
            last = big.get("functionLast", big["last"])
            if big["file"] == r["file"] and r["line"] <= first <= r["line"] + 30:
                code = pg.block(path_of(r["file"]), r["line"] - 1, last, mark={r["line"]}, head=24, tail=6)
            else:
                code = (pg.block(path_of(r["file"]), r["line"] - 3, r["line"] + 3, mark={r["line"]}) +
                        '<div class="label">Code held back</div>' + pg.block(path_of(big["file"]), first, last, head=22, tail=6))
            steps = ""
            if len(big.get("steps") or []) > 1:
                steps = '<div class="label">How it leads here</div><ol class="steps">%s</ol>' % "".join(
                    "<li>%s</li>" % never_step(s, pg, path_of) for s in big["steps"])
            rest = ""
            if len(held) > 1:
                items = "".join("<li><code>%s:%d</code> to %d &middot; <code>%s</code> &middot; %d lines</li>" % (
                    esc(h["file"]), h.get("functionLine", h["first"]), h.get("functionLast", h["last"]),
                    esc(h.get("function") or src.function_at(path_of(h["file"]), h["first"])), h["lines"])
                    for h in held[1:9])
                more = held[9:]
                if more:
                    items += "<li>and %d more pieces, %d lines</li>" % (len(more), sum(h["lines"] for h in more))
                rest = '<div class="label">Also held back by it</div><ul class="held">%s</ul>' % items
            facts = "%s Holds back %s code lines in %d %s. Stopped at <code>%s:%d</code> &middot; <code>%s</code>." % (
                never_said(r), num(g["lines"]), len(files), "file" if len(files) == 1 else "files", esc(r["file"]),
                r["line"], esc(src.function_at(path_of(r["file"]), r["line"])))
            cards.append(pg.card_html("cold", never_title(r), facts, code + steps + rest))
        elif g["lines"] >= NEVER_ROW:
            rows.append('<tr><td>%s</td><td>%s</td><td><code>%s</code></td><td class="n">%s</td></tr>' % (
                pg.at_cell(path_of(r["file"]), r["line"]), never_title(r), esc(r["text"]), num(g["lines"])))
        else:
            small[r["file"]].append((r["line"], g["lines"]))
    small_rows = ['<tr><td><code>%s</code></td><td class="n">%d</td><td class="n">%d</td><td><code>%s</code></td></tr>' % (
        esc(f), len(v), sum(n for _, n in v), esc(", ".join(str(ln) for ln, _ in sorted(v))))
        for f, v in sorted(small.items(), key=lambda kv: -sum(n for _, n in kv[1]))]
    intro = ("%s code lines never ran. Each is listed under the line that stopped it: going back from it, the "
             "first line that did run. The largest are shown with their code, the table after them lists the "
             "others holding %d or more lines, and the appendix lists the rest by file, so all %s lines are "
             "accounted for.") % (num(missing), NEVER_ROW, num(missing))
    table = ""
    if rows:
        table = ('<h3>Other lines that stopped %d or more lines</h3><table><thead><tr><th>Stopped at</th>'
                 '<th>What happened</th><th>Code</th><th class="n">Lines held</th></tr></thead><tbody>%s</tbody>'
                 '</table>') % (NEVER_ROW, "".join(rows))
    if small_rows:
        table += ('<h2 class="page">Appendix: every other stopping line</h2><p class="small">Lines that stopped fewer than %d lines each, by file: how many such '
                  'lines, the lines they hold back, and where they are.</p><table><thead><tr><th>File</th>'
                  '<th class="n">Stopping lines</th><th class="n">Lines held</th><th>At lines</th></tr></thead>'
                  '<tbody>%s</tbody></table>') % (NEVER_ROW, "".join(small_rows))
    return '<h2 class="page" id="never-ran">Code that never ran</h2><p class="small">%s</p>%s%s' % (intro, "".join(cards), table)


PHASE_SAYS = {
    "load": "the plugin loads",
    "first seconds": "its first seconds",
    "settle": "waiting out its own start-up work, such as loading a saved log",
    "event storm": "every event it listens to, three times each",
    "click passes": "every control clicked, typed into, scrolled and dragged",
    "source vocabulary": "game messages, vars and keys named in its source",
    "boss round": "a kill of each boss, one at a time",
    "inventory activity": "loot picked up, food eaten, a potion drunk, coins spent, gear worn, banked, dropped",
    "failures": "each game failure switched on, then off",
    "handlers forced": "every error handler made to fail once",
    "direct calls": "functions nothing calls, called directly",
    "reopen and idle checks": "its panels reopened, then idle",
    "clock jumps": "the clock moved on a minute, two, an hour and a day",
    "panels reopened": "each of its panels closed and opened again",
    "idle": "left alone",
    "world churn": "NPCs, players and ground items arriving and leaving",
    "relog and world hop": "logging out and in, and hopping worlds",
    "event repeats": "each other event it listens to, many times over",
}


def phases_of(t):
    """Each phase with its run-time window: (label, start, end, says)."""
    out, prev = [], 0.0
    for lap in t.get("laps") or []:
        at = lap.get("at") or prev
        label = lap["label"]
        says = PHASE_SAYS.get(label) or ("unloaded and loaded again, then the same checks" if label.startswith("reload")
                                          else label)
        out.append((label, prev, at, says))
        prev = at
    return out


def chart(points, phases, key, title, unit, fmt="%.0f"):
    """A small line chart over run time, phases shaded."""
    pts = [(p["t"], p[key]) for p in points if p.get(key) is not None]
    if len(pts) < 2:
        return ""
    w, h, left, top, bottom = 680, 130, 48, 14, 22
    t1 = max(max(x for x, _ in pts), phases[-1][2] if phases else 0) or 1
    lo, hi = 0, max(v for _, v in pts) * 1.1 or 1
    X = lambda x: left + (w - left - 8) * x / t1  # noqa: E731
    Y = lambda v: top + (h - top - bottom) * (1 - (v - lo) / (hi - lo))  # noqa: E731
    bands = "".join('<rect x="%.1f" y="%d" width="%.1f" height="%d" class="band%d"/>' % (
        X(a), top, max(X(b) - X(a), 0.5), h - top - bottom, i % 2) for i, (_, a, b, _) in enumerate(phases))
    line = " ".join("%.1f,%.1f" % (X(x), Y(v)) for x, v in pts)
    ticks = "".join('<text x="%d" y="%.1f" class="tick" text-anchor="end">%s</text>' % (left - 4, Y(v) + 3, fmt % v)
                    for v in (lo, (lo + hi) / 2, hi))
    xt = "".join('<text x="%.1f" y="%d" class="tick" text-anchor="middle">%.0f s</text>' % (X(x), h - 6, x)
                 for x in (0, t1 / 2, t1))
    last = pts[-1]
    peak = max(pts, key=lambda p: p[1])
    during = next((label for label, a, b, _ in phases if a <= peak[0] <= b), "")
    u = (" " + unit) if unit else ""
    said = "Started at %s%s, highest %s%s at %.0f s%s, ended at %s%s." % (
        fmt % pts[0][1], u, fmt % peak[1], u, peak[0], " (%s)" % during if during else "", fmt % last[1], u)
    return ('<div class="chart"><div class="label">%s</div><svg viewBox="0 0 %d %d" width="100%%">%s'
            '<polyline points="%s" class="series"/>%s%s<circle cx="%.1f" cy="%.1f" r="2.5" class="end"/>'
            '<circle cx="%.1f" cy="%.1f" r="2.5" class="end"/></svg><div class="small">%s</div></div>') % (
        esc(title), w, h, bands, line, ticks, xt, X(last[0]), Y(last[1]), X(peak[0]), Y(peak[1]), esc(said))


def run_section(t, measure_text=""):
    """What the run did, phase by phase, and what the plugin held as it went."""
    phases = phases_of(t)
    if not phases:
        return ""
    rows = "".join('<tr><td class="n">%d</td><td>%s</td><td class="n">%.0f to %.0f s</td><td>%s</td></tr>' % (
        i + 1, esc(label), a, b, esc(says)) for i, (label, a, b, says) in enumerate(phases))
    # plugin's share of the heap
    m = re.search(r"Lua heap before the plugin (\d+) KB", measure_text or "")
    base = int(m.group(1)) if m else 0
    timeline = [dict(p, mb=(p["kb"] - base) / 1024) for p in t.get("timeline") or []]
    charts = (chart(timeline, phases, "mb", "The plugin's memory, after a full collect" + (
        "" if base else " (the whole Lua heap: no baseline in this run)"), "MB", "%.1f")
              + chart(timeline, phases, "kept", "Callbacks held on destroyed components", "")
              + chart(timeline, phases, "live", "Live UI components", ""))
    intro = ("Run time is game time in the test runs; clock jumps that let timers come due are left out. Client calls "
             "are counted up to the end of the inventory phase; the checks after it run without counting. Shading marks the "
             "phases below. Every count in this report says which phase it came from.")
    return ('<h2>The run</h2><p class="small">%s</p>%s<table><thead><tr><th class="n">#</th><th>Phase</th>'
            '<th class="n">Run time</th><th>What happened</th></tr></thead><tbody>%s</tbody></table>') % (
        intro, charts, rows)


def most_in(t, path, line, name):
    """The phase that made the most of these calls: (label, count, seconds)."""
    phases = {label: b - a for label, a, b, _ in phases_of(t)}
    best = None
    for lap in t.get("laps") or []:
        for r in lap.get("api") or []:
            if r["line"] == line and r["name"] == name and r["path"].replace("\\", "/") == path.replace("\\", "/"):
                if best is None or r["n"] > best[1]:
                    best = (lap["label"], r["n"], phases.get(lap["label"], 0))
    return best




def runs_of(lines):
    """Consecutive line numbers grouped: [(first, last, count)]."""
    out = []
    for ln in sorted(set(lines)):
        if out and ln <= out[-1][1] + 3:
            out[-1] = (out[-1][0], ln, out[-1][2] + 1)
        else:
            out.append((ln, ln, 1))
    return out


QUEST_TABLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "rs3mcp", "quests.json")


def quest_titles():
    """Quest titles by config id."""
    try:
        rows = json.load(open(QUEST_TABLE, encoding="utf-8"))["rows"]
    except (OSError, ValueError, KeyError):
        return {}
    return {r["configID"]: r.get("title") or r.get("questConfig") for r in rows}


def walk_section(walks):
    """Each quest moved through its progress values, and what each value cost."""
    quests = [w for w in walks or [] if w.get("quest") is not None]
    flags = [w for w in walks or [] if w.get("quest") is None]
    if not quests and not flags:
        return ""
    titles = quest_titles()
    rows, single = [], []
    for w in quests:
        name = titles.get(w["quest"]) or w.get("var") or "quest %s" % w["quest"]
        vals = [v for v in w.get("values") or [] if len(v) >= 3]
        if not vals:
            continue
        worst = max(vals, key=lambda v: v[1])
        total = sum(v[1] for v in vals)
        rows.append((total, '<tr><td>%s</td><td class="n">%d</td><td class="n">%.1f</td><td class="n">%s</td>'
                            '<td class="n">%.2f</td></tr>'
                     % (esc(name), len(vals), total, num(worst[0]), worst[1])))
        for v in vals:
            single.append((v[1], name, v[0], v[2]))
    rows.sort(key=lambda r: -r[0])
    single.sort(key=lambda r: -r[0])
    out = ['<h2>Quest progress, step by step</h2><p class="small">Each quest the plugin opened was moved through '
           'its progress values: where it starts and completes in the game, and every value its own files name. '
           'Cost is the game time all plugins spent on each value, two frames each, the same measure as the rest '
           'of this report. %d quests stepped through%s.</p>'
           % (len(rows), ", and %d on-off flags the quests read" % len(flags) if flags else "")]
    if rows:
        out.append('<table><thead><tr><th>Quest</th><th class="n">Values</th><th class="n">Game ms, all values</th>'
                   '<th class="n">Costliest value</th><th class="n">Its ms</th></tr></thead>'
                   '<tbody>%s</tbody></table>' % "".join(r[1] for r in rows[:25]))
        if len(rows) > 25:
            out.append('<p class="small">%d more quests, each under %.1f ms in all.</p>' % (len(rows) - 25, rows[24][0]))
    if single:
        out.append('<h3>The costliest single values</h3><table><thead><tr><th>Quest</th><th class="n">Value</th>'
                   '<th class="n">Game ms</th></tr></thead><tbody>%s</tbody></table>'
                   % "".join('<tr><td>%s</td><td class="n">%s</td><td class="n">%.2f</td></tr>'
                             % (esc(n), num(v), ms) for ms, n, v, kb in single[:15]))
    return "\n".join(out)


def fault_section(faults, pg, src, main_name):
    """Each failure: the checks, then the code the plugin ran only while it failed."""
    if not faults:
        return ""
    cards, unused = [], []
    for f in faults:
        # a failure in what it never calls
        if not f.get("exercised", True):
            unused.append(f.get("name", "failure"))
            continue
        # checks: [name, ok or "skip", evidence]
        checks = [[c.get("1"), c.get("2"), c.get("3")] if isinstance(c, dict) else c for c in f.get("checks") or []]
        checks = [[c[0], None if c[1] == "skip" else c[1], c[2]] for c in checks]
        failed = [c for c in checks if c[1] is False]
        exercised = f.get("exercised", True)
        verdict = lambda c: ("skip", "Not exercised") if c[1] is None else (  # noqa: E731
            ("bad", "Failed") if c[1] is False else ("good", "Held"))
        rows = "".join('<tr><td>%s</td><td class="%s">%s</td><td>%s</td></tr>' % (
            esc(c[0]), verdict(c)[0], verdict(c)[1], esc(c[2])) for c in checks)
        table = ('<table><thead><tr><th>Check</th><th>Result</th><th>Evidence</th></tr></thead><tbody>%s</tbody>'
                 '</table>') % rows
        blocks = []
        for source, lines in (f.get("during") or {}).items():
            path = source[1:] if source.startswith("@") else source
            if src.owner(path) is None or not lines:
                continue
            for first, last, n in runs_of(lines):
                blocks.append((n, path, first, last, set(lines)))
        blocks.sort(key=lambda b: -b[0])
        total = sum(b[0] for b in blocks)
        code = ""
        for n, path, first, last, ran in blocks[:FAULT_BLOCKS]:
            code += pg.where(path, first) + pg.block(path, first - 2, last + 1, mark=ran & set(range(first, last + 1)),
                                                     head=18, tail=4)
        if len(blocks) > FAULT_BLOCKS:
            rest = blocks[FAULT_BLOCKS:]
            code += '<ul class="held">%s</ul>' % "".join(
                "<li><code>%s:%d</code> to %d &middot; %d lines</li>" % (esc(src.rel(p, main_name)), a, b, n)
                for n, p, a, b, _ in rest[:10])
        if not blocks:
            code = '<p class="small">No line ran only while it failed: the plugin went down its normal path.</p>'
        msgs = f.get("messages") or {}
        errs = "".join("<li><code>%s</code> &middot; %d times</li>" % (esc(src.brief(m, main_name)), n)
                       for m, n in sorted(msgs.items(), key=lambda kv: -kv[1])[:5])
        errs = ('<div class="label">Errors it raised</div><ul class="held">%s</ul>' % errs) if errs else ""
        facts = "%s. %s ran only while it failed. Failure's shape: %s." % (
            ("Not exercised: the plugin never used what was broken" if not exercised else
             "Held up on every check" if not failed else "%d of %d checks failed" % (len(failed), len(checks))),
            "%s lines" % num(total) if total else "No line", esc(f.get("source") or ""))
        title = esc(f.get("name", "failure")[:1].upper() + f.get("name", "")[1:])
        body = table + errs + '<div class="label">What the plugin ran while it failed</div>' + code
        cards.append(pg.card_html("cold" if not exercised else ("fail" if failed else "held"), title, facts, body))
    if not cards:
        return ""
    intro = ("Each failure the game can produce was switched on for 20 seconds of play and then off again. The checks "
             "say whether the plugin held up; the code is what it ran only while the failure was on, its error path.")
    if unused:
        intro += (" Left out, as the plugin made no call they break while they were on: %s."
                  % esc(", ".join(n.lower() for n in unused)))
    return '<h2 class="page">When things fail</h2><p class="small">%s</p>%s' % (intro, "".join(cards))


def unchecked(text):
    """A pcall written as a statement: its result, and so the failure, is never read."""
    return re.match(r"\s*x?pcall\s*\(", text) is not None


def forced_section(forced, pg, src, main_name):
    """Every error handler made to fail once: what the plugin did next."""
    sites = [s for s in (forced or {}).get("sites") or [] if src.owner(s["source"].lstrip("@")) is not None]
    if not sites:
        return ""
    cards, rows = [], []
    for s in sorted(sites, key=lambda s: (s["source"], s["line"])):
        path, line = s["source"].lstrip("@"), s["line"]
        text = src.line(path, line)
        errs = s.get("errors") or []
        ran = len(s.get("lines") or [])
        if errs:
            first = errs[0]
            body = pg.where(path, line) + pg.block(path, line - 2, max(line + 6, max(s.get("lines") or [line])),
                                                    mark={line}, head=20, tail=4)
            body += '<div class="label">The error that followed</div><p><code>%s</code></p>' % esc(
                src.brief(first, main_name))
            cards.append(pg.card_html("fail", "The plugin failed after its own error handler failed",
                                      "%d error%s within two seconds of the forced failure at <code>%s:%d</code>." % (
                                          len(errs), "" if len(errs) == 1 else "s", esc(src.rel(path, main_name)), line),
                                      body))
        rows.append('<tr><td>%s</td><td><code>%s</code></td><td class="n">%d</td><td class="%s">%s</td><td>%s</td></tr>' % (
            pg.at_cell(path, line), esc(text), ran, "bad" if errs else "good",
            "Error after" if errs else "Held", "Not read" if unchecked(text) else "Read"))
    after = (forced or {}).get("afterErrors") or 0
    intro = ("Every pcall and xpcall in the plugin was made to fail once, the first time it ran, as if the call inside "
             "had raised an error. Lines are what it ran next in the same file; a result that is not read means a "
             "failure there is dropped without a trace. %s") % (
        "Once forcing stopped it ran without errors." if after == 0 else "%d errors came after forcing stopped." % after)
    table = ('<table><thead><tr><th>Handler at</th><th>Code</th><th class="n">Lines after</th><th>Result</th>'
             '<th>Failure read</th></tr></thead><tbody>%s</tbody></table>') % "".join(rows)
    return '<h2 class="page">Error handlers, forced</h2><p class="small">%s</p>%s%s' % (intro, "".join(cards), table)


def lines_of(path):
    """A lines-run file: normalised source -> set of lines."""
    done = collections.defaultdict(set)
    if path and os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            for row in f:
                s, _, nums = row.rstrip("\n").partition("\t")
                if s.startswith("@"):
                    done[coverage.norm(s[1:])] |= {int(n) for n in nums.split(",") if n}
    return done




def forcing_section(ft, play, pg, src, main_name, plugin_dir):
    """What forcing reached that play did not, and what the code did there."""
    forced_lines = lines_of(ft["_path"] + ".lines")
    gained = 0
    for path in coverage.lua_files(plugin_dir):
        funcs = coverage.functions_of(path)
        active = set().union(*(fn["lines"] for fn in funcs)) if funcs else set()
        key = coverage.norm(path)
        gained += len((forced_lines.get(key, set()) - play.get(key, set())) & active)
    conds = [c for c in ft.get("conditions") or [] if src.owner(c["source"].lstrip("@")) is not None]
    calls = [c for c in ft.get("called") or [] if src.owner(c["source"].lstrip("@")) is not None]
    cards, crows, frows = [], [], []
    for c in conds:
        path, line = c["source"].lstrip("@"), c["line"]
        what = ", ".join("%s%s" % (d["what"], "" if d["set"] else " (could not set)") for d in c.get("done") or [])
        errs = c.get("errors") or []
        if errs:
            body = pg.where(path, line) + pg.block(path, line - 2, line + 8, mark={line}, head=14, tail=2)
            body += '<div class="label">The error that followed</div><p><code>%s</code></p>' % esc(
                src.brief(errs[0], main_name))
            cards.append(pg.card_html("fail", "Forced: the code under this condition raised an error",
                                      "Set %s so <code>%s</code> went the other way." % (esc(what), esc(c.get("text") or "")),
                                      body))
        crows.append('<tr><td>%s</td><td><code>%s</code></td><td><code>%s</code></td><td class="%s">%s</td></tr>' % (
            pg.at_cell(path, line), esc(c.get("text") or ""), esc(what), "bad" if errs else "good",
            "Error after" if errs else "Ran"))
    for c in calls:
        path, line = c["source"].lstrip("@"), c["line"]
        if not c.get("found") and c.get("maker"):
            result, cls = ("Made only while the function at line %d runs; that one was called" % c["maker"]), "skip"
        elif not c.get("found"):
            result, cls = "Not found among the plugin's tables", "skip"
        elif c.get("error"):
            result, cls = src.brief(c["error"], main_name), "bad"
            body = pg.where(path, line) + pg.block(path, line, line + 12, mark={line}, head=14, tail=2)
            body += '<div class="label">The error</div><p><code>%s</code></p>' % esc(result)
            cards.append(pg.card_html("fail", "Forced: a function nothing calls raised an error when called",
                                      "<code>%s</code> called with arguments guessed from its parameter names." % esc(c["name"]),
                                      body))
        else:
            result, cls = "Ran", "good"
        frows.append('<tr><td>%s</td><td><code>%s</code></td><td class="%s">%s</td></tr>' % (
            pg.at_cell(path, line), esc(c["name"]), cls, esc(result)))
    intro = ("These lines did not run in play. The test set the values a condition waits on, just before its line, "
             "or called a function nothing calls, with arguments guessed from its parameter names. %s lines ran "
             "only this way. An error here shows what the code does in that state; it is not proof the game can "
             "produce the state.") % num(gained)
    out = '<h2 class="page">Reached only by forcing</h2><p class="small">%s</p>%s' % (intro, "".join(cards[:FORCE_CARDS]))
    if len(cards) > FORCE_CARDS:
        out += '<p class="small">%d more forced errors, each a row in the tables below.</p>' % (len(cards) - FORCE_CARDS)

    def trimmed(rows):
        bad = [r for r in rows if 'class="bad"' in r]
        rest = [r for r in rows if 'class="bad"' not in r]
        more = len(rest) - FORCE_QUIET
        tail = ('<tr><td colspan="4" class="small">%d more ran without an error</td></tr>' % more) if more > 0 else ""
        return "".join(bad + rest[:FORCE_QUIET]) + tail
    if crows:
        out += ('<h3>Conditions forced</h3><table><thead><tr><th>At</th><th>Condition</th><th>Set</th><th>Result</th>'
                '</tr></thead><tbody>%s</tbody></table>') % trimmed(crows)
    if frows:
        out += ('<h3>Functions called directly</h3><table><thead><tr><th>At</th><th>Function</th><th>Result</th></tr>'
                '</thead><tbody>%s</tbody></table>') % trimmed(frows)
    return out, gained


class Run:
    """One trace pass and what the sections share: the plugin's files, the page builder and the cards found."""

    def __init__(self, t, trace_path, measure_text):
        self.t, self.trace_path, self.measure_text = t, trace_path, measure_text
        self.main_name = t["plugin"]
        self.src = Source(t.get("plugins") or {self.main_name: t["dir"]})
        self.pg = Page(self.src, self.main_name)
        self.secs = max(t.get("seconds") or 1, 1e-6)
        self.sample_ms = None
        if t.get("every") and t.get("perMs"):
            self.sample_ms = t["every"] / t["perMs"] * (t.get("luaFactor") or 1)
        self.title, self.version = self.main_name, "?"
        try:
            with open(os.path.join(t["dir"], "plugin.json"), encoding="utf-8") as f:
                manifest = json.load(f)
                self.version, self.title = manifest.get("version", "?"), manifest.get("name", self.main_name)
        except (OSError, ValueError):
            pass
        self.found = collections.defaultdict(list)
        # file -> what it needs, for the verdict
        self.needs = collections.OrderedDict()

    def need(self, path, what):
        if not self.mine(path):
            return
        kinds = self.needs.setdefault((self.own(path), self.src.rel(path, self.main_name)), [])
        if what not in kinds:
            kinds.append(what)

    def verdict(self):
        def said(files):
            listed = ", ".join("<code>%s</code> (%s)" % (esc(f), esc(", ".join(k))) for (_, f), k in files[:8])
            return listed + (" and %d more files" % (len(files) - 8) if len(files) > 8 else "")
        own = [kv for kv in self.needs.items() if kv[0][0]]
        deps = [kv for kv in self.needs.items() if not kv[0][0]]
        out = "improvements needed at %s" % said(own) if own else "nothing over the thresholds in its own code"
        return out + ("; in its dependencies: %s" % said(deps) if deps else "")

    def mine(self, path):
        return self.src.owner(path) is not None

    def own(self, path):
        return self.src.owner(path) == self.main_name


def error_cards(r):
    """Errors by message and line; the count of play errors."""
    groups = collections.OrderedDict()
    for e in r.t.get("errors") or []:
        frames = [tuple(fr) for fr in e.get("frames") or []]
        # forced errors: not play
        if not frames or "forced failure (test)" in (e.get("message") or "") or "forced call" in (e.get("call") or ""):
            continue
        g = groups.setdefault((e.get("message"), frames[0]), {"n": 0, "call": e.get("call"), "frames": frames})
        g["n"] += 1
    for (msg, top), g in groups.items():
        body = r.pg.where(*top) + r.pg.code(*top) + r.pg.chain(g["frames"])
        r.need(top[0], "error")
        r.found["err"].append(r.pg.card("err", r.src.brief(msg, r.main_name) or "error",
                                        "%d times, in <code>%s</code>" % (g["n"], esc(g["call"])), body))
    return sum(g["n"] for g in groups.values())


def leak_card(r, path, rows, measured, reached):
    src, pg = r.src, r.pg
    by_kind = collections.defaultdict(list)
    for x in sorted(rows, key=lambda x: -x["n"]):
        by_kind[x["kind"]].append(x)
    kinds = sorted(by_kind, key=lambda k: -sum(x["n"] for x in by_kind[k]))
    one_line = len({x["line"] for x in rows}) == 1
    # one row a component kind
    cells = "".join('<tr><td>%s</td><td class="n">%s</td><td>%s</td></tr>' % (
        esc(k), num(sum(x["n"] for x in by_kind[k])), esc(", ".join(
            "%s %s%s" % (x["hook"], num(x["n"]), "" if one_line else " (line %d)" % x["line"]) for x in by_kind[k])))
        for k in kinds)
    top = max(rows, key=lambda x: x["n"])
    start = src.statement_start(path, top["line"])
    body = ('%s%s<table><thead><tr><th>Component</th><th class="n">Held</th><th>Hooks, most held first%s</th></tr>'
            '</thead><tbody>%s</tbody></table>') % (
                pg.where(path, start), pg.block(path, start - 1, max(start + 3, top["line"]), mark={start}, head=6, tail=1),
                "" if not one_line else ", all subscribed at line %d" % top["line"], cells)
    held = sum(x["n"] for x in rows)
    reach = (" They reach about %s KB, shared data counted once for each callback." % num(round(reached(rows) / 1024))
             ) if measured else ""
    facts = ("On %s.%s" % (esc(", ".join(kinds)), reach))
    leak_title = "%s keeps up to %s callbacks on destroyed components" % (src.rel(path, r.main_name), num(held))
    r.need(path, "leak")
    r.found["leak"].append(pg.card("leak", leak_title, facts, body))


def leak_cards(r):
    """Held callbacks, one card a file; (callbacks held, rows for the rest, rows for the let-go ones)."""
    src = r.src
    kept = [k for k in r.t.get("kept") or [] if r.mine(k.get("path"))]
    by_file = collections.defaultdict(list)
    for k in kept:
        by_file[k["path"]].append(k)

    def reached(rows):
        return sum(x.get("bytes") or 0 for x in rows)
    measured = any(x.get("bytes") is not None for x in kept)
    # let go: held, next to nothing behind
    let_go = [(p, rows) for p, rows in by_file.items()
              if measured and reached(rows) < LET_GO * sum(x["n"] for x in rows)]
    leak_files = sorted([(p, rows) for p, rows in by_file.items() if (p, rows) not in let_go],
                        key=lambda kv: -(reached(kv[1]) if measured else sum(x["n"] for x in kv[1])))
    # other leak files, as rows
    rest = ['<tr><td><code>%s</code></td><td class="n">%s</td><td class="n">%d</td><td>%s</td></tr>' % (
        esc(src.rel(path, r.main_name)), num(sum(x["n"] for x in rows)), len(rows),
        esc(", ".join(sorted({x["kind"] for x in rows})))) for path, rows in leak_files[LEAK_CARDS:]]
    let_go_rows = ['<tr><td><code>%s</code></td><td class="n">%s</td><td class="n">%.1f</td></tr>' % (
        esc(src.rel(path, r.main_name)), num(sum(x["n"] for x in rows)), reached(rows) / 1024)
        for path, rows in sorted(let_go, key=lambda kv: -sum(x["n"] for x in kv[1]))]
    for path, rows in leak_files[:LEAK_CARDS]:
        leak_card(r, path, rows, measured, reached)
    for path, _ in leak_files[LEAK_CARDS:]:
        r.need(path, "leak")
    return sum(k["n"] for k in kept), rest, let_go_rows


def request_cards(r):
    """Requests by url and the whole call path, the plugin's own first."""
    src, pg, main_name = r.src, r.pg, r.main_name
    reqs = collections.OrderedDict()
    for q in r.t.get("requests") or []:
        frames = [tuple(fr) for fr in q.get("frames") or []]
        url = re.sub(r"\?.*$", "", q.get("url") or "")
        g = reqs.setdefault((q.get("method"), url, tuple(frames)),
                            {"n": 0, "in": 0, "fail": 0, "ms": [], "frames": frames, "plugin": q.get("plugin"),
                             "at": []})
        g["n"] += 1
        work = q.get("work")
        if work and (g.get("work") is None or (work.get("passes") or 0) > (g["work"].get("passes") or 0)):
            g["work"] = work
        g["in"] += q.get("bytesIn") or 0
        g["fail"] += 1 if q.get("failed") else 0
        g["at"].append(q.get("at") or 0)
        if q.get("ms"):
            g["ms"].append(q["ms"])
    order_reqs = sorted(reqs.items(), key=lambda kv: not any(src.owner(f[0]) == main_name for f in kv[0][2]))
    for (method, url, chain), g in order_reqs:
        # focus: the plugin's own line
        top = next((f for f in chain if src.owner(f[0]) == main_name), chain[0] if chain else None)
        outer = chain[-1] if chain else None
        ms = sorted(g["ms"])
        facts = "%s %s made by %s, %s KB in%s, at %s s into the run%s" % (
            num(g["n"]), "request" if g["n"] == 1 else "requests", esc(src.name(g["plugin"])), num(g["in"] / 1024),
            ", %.0f to %.0f ms" % (ms[0], ms[-1]) if ms else "", ", ".join("%.0f" % a for a in g["at"][:8]),
            ", <b>%d failed</b>" % g["fail"] if g["fail"] else "")
        if outer and src.owner(outer[0]) != src.owner(chain[0][0]):
            facts += "; started from %s" % esc(src.name(src.owner(outer[0])))
        body = pg.where(*top) + pg.code(*top) + pg.chain(g["frames"]) if top else '<p class="small">made outside plugin code</p>'
        body += callback_work(r, g.get("work"))
        r.found["net"].append(pg.card("net", "%s %s" % (method, url), facts, body))


# a response's frame is heavy past these
WORK_PASSES, WORK_MS = 1000, 16


def callback_work(r, work):
    """The response's callback: what its one frame did, busiest lines first."""
    if not work or not work.get("top"):
        return ""
    src, pg = r.src, r.pg
    ms = (work.get("ms") or 0) * (r.t.get("luaFactor") or 1)
    rows, worst, seen = [], None, set()
    for hit in work["top"]:
        path, _, line = hit["at"].lstrip("@").rpartition(":")
        if src.owner(path) is None or not line.isdigit():
            continue
        # the busiest line of each function
        fn = (path, src.function_at(path, int(line)))
        if fn in seen or len(rows) >= 8:
            continue
        seen.add(fn)
        worst = worst or (path, int(line), hit["n"])
        rows.append('<tr><td>%s</td><td class="n">%s</td><td>%s</td></tr>' % (
            pg.at_cell(path, int(line)), num(hit["n"]), pg.code_cell(path, int(line))))
    if not rows:
        return ""
    heavy = worst[2] >= WORK_PASSES or ms >= WORK_MS
    if heavy:
        r.need(worst[0], "HTTP callback in one frame")
    head = ("Its callback, all in one frame: %s plugin lines run, about %.1f ms in game, %s KB made%s" % (
        num(work.get("passes") or 0), ms, num(work.get("kb") or 0),
        ". Spread the work over frames, a batch each tick" if heavy else ""))
    return ('<div class="label">%s</div><table><thead><tr><th>At</th><th class="n">Passes</th><th>Code</th></tr>'
            '</thead><tbody>%s</tbody></table>') % (esc(head), "".join(rows))


def read_cards(r):
    """Reads with no data, alike ones merged."""
    merged = collections.OrderedDict()
    for u in sorted(r.t.get("unknown") or [], key=lambda x: -x["n"]):
        key = re.sub(r"\d+", "N", u["what"])
        m = merged.setdefault(key, {"what": u["what"], "n": 0, "sites": [], "count": 0})
        m["n"] += u["n"]
        m["count"] += 1
        m["sites"] += u.get("sites") or []
        if m["count"] > 1:
            m["what"] = key.replace("N", "#") + " (%d ids)" % m["count"]
    for u in merged.values():
        if any(s in u["what"] for s in FAKE_ONLY):
            continue
        sites = [s for s in u.get("sites") or [] if r.mine(s["path"])]
        if not sites:
            continue
        sites = list({(x["path"], x["line"]): x for x in sites}.values())
        s = sites[0]
        body = r.pg.where(s["path"], s["line"]) + r.pg.code(s["path"], s["line"], 1, 1)
        if len(sites) > 1:
            body += '<p class="small">Also at %s</p>' % ", ".join(
                "<code>%s:%d</code>" % (esc(r.src.rel(x["path"], r.main_name)), x["line"]) for x in sites[1:6])
        r.found["read"].append(r.pg.card("read", u["what"], "%d times" % u["n"], body))


def hot_cards(r):
    """Own code over the thresholds; the profile rows (api, cpu, cpu total, alloc, handlers)."""
    pg, secs, sample_ms = r.pg, r.secs, r.sample_ms
    api = [x for x in r.t.get("api") or [] if r.mine(x["path"]) and x["name"] not in LIBRARY]
    for x in [y for y in api if r.own(y["path"]) and y["n"] / secs >= CALLS_PER_S][:CARDS_EACH]:
        r.need(x["path"], "busy client calls")
        r.found["hot"].append(pg.card("hot", "Client call on a hot path", "%s %s times, %s a second" % (
            call_phrase(x["name"]), num(x["n"]), num(x["n"] / secs)), pg.where(x["path"], x["line"]) + pg.code(x["path"], x["line"])))
    cpu = [x for x in r.t.get("cpu") or [] if r.mine(x["path"])]
    cpu_total = sum(x["n"] for x in cpu) or 1
    if sample_ms:
        for x in [y for y in cpu if r.own(y["path"]) and y["n"] * sample_ms / secs >= MS_PER_S][:CARDS_EACH]:
            r.need(x["path"], "busy line")
            r.found["hot"].append(pg.card("hot", "Busy line", "about %.2f ms of game time a second, %.0f%% of the Lua sampled" % (
                x["n"] * sample_ms / secs, 100.0 * x["n"] / cpu_total), pg.where(x["path"], x["line"]) + pg.code(x["path"], x["line"])))
    alloc = [x for x in r.t.get("alloc") or [] if r.mine(x["path"])]
    for x in [y for y in alloc if r.own(y["path"]) and y["n"] / secs >= KB_PER_S][:CARDS_EACH]:
        r.need(x["path"], "allocating line")
        r.found["hot"].append(pg.card("hot", "Allocating line", "%.0f KB a second, %.0f KB over the run" % (
            x["n"] / secs, x["n"]), pg.where(x["path"], x["line"]) + pg.code(x["path"], x["line"])))
    # handler times from the ordinary run
    timed = parse_calls(r.measure_text) if r.measure_text else {}
    handlers = []
    for h in r.t.get("handlers") or []:
        if not r.mine(h.get("path")):
            continue
        m = timed.get((h["plugin"][:12], h["key"][:46].strip()))
        if m:
            handlers.append(dict(h, calls=m["calls"], gameAvg=m["avg"], gameMax=m["max"]))
    handlers.sort(key=lambda h: -h["gameMax"])
    for h in [y for y in handlers if r.own(y["path"]) and y["gameMax"] >= HANDLER_MS][:CARDS_EACH]:
        r.need(h["path"], "slow handler")
        r.found["slow"].append(pg.card("slow", "Call longer than a frame", "<code>%s</code>: up to %.1f ms in game, %.3f ms on average over %d calls" % (
            esc(h["key"]), h["gameMax"], h["gameAvg"], h["calls"]), pg.where(h["path"], h["line"]) + pg.code(h["path"], h["line"], 0, 6)))
    return api, cpu, cpu_total, alloc, handlers


def lines_run(trace_path):
    done = collections.defaultdict(set)
    if os.path.exists(trace_path + ".lines"):
        with open(trace_path + ".lines", encoding="utf-8", errors="replace") as f:
            for row in f:
                s, _, nums = row.rstrip("\n").partition("\t")
                if s.startswith("@"):
                    done[coverage.norm(s[1:])] |= {int(n) for n in nums.split(",") if n}
    return done


def coverage_of(r, forced_path):
    """Lines and functions reached, by folder, and the never-ran and forcing sections."""
    t, src, pg, main_name = r.t, r.src, r.pg, r.main_name
    done = lines_run(r.trace_path)
    c = {"active": 0, "run": 0, "funcs": 0, "missed": 0, "folders": collections.defaultdict(lambda: [0, 0])}
    sources, funcs_by, done_by, items = {}, {}, {}, []
    for path in coverage.lua_files(t["dir"]):
        rel = os.path.relpath(path, t["dir"]).replace("\\", "/")
        funcs = coverage.functions_of(path)
        active = set().union(*(fn["lines"] for fn in funcs)) if funcs else set()
        ran = done.get(coverage.norm(path), set())
        c["active"] += len(active)
        c["run"] += len(active & ran)
        folder = os.path.dirname(src.rel(path, main_name)) or "."
        c["folders"][folder][0] += len(active)
        c["folders"][folder][1] += len(active & ran)
        for fn in funcs:
            if fn["kind"] == "function":
                c["funcs"] += 1
                c["missed"] += 0 if coverage.ran(fn, ran) else 1
        sources[rel], funcs_by[rel], done_by[rel] = src.lines(path), funcs, ran
        items += why.explain(rel, sources[rel], funcs, ran & active, coverage.ran, coverage.name_at)
    tracer = why.Roots(sources, done_by, funcs_by, coverage.ran, coverage.name_at)
    for rel in funcs_by:
        tracer.group(rel, [it for it in items if it["file"] == rel])
    never_html = never_ran(why.roots(items), pg, t["dir"], src, main_name, c["active"] - c["run"])
    forcing_html = ""
    if forced_path:
        with open(forced_path, encoding="utf-8") as f:
            ft = json.load(f)
        ft["_path"] = forced_path
        forcing_html, gained = forcing_section(ft, done, pg, src, main_name, t["dir"])
        never_html = never_html.replace("code lines never ran.", "code lines never ran in play; forcing reached %s of them." % num(gained), 1)
    c["never"], c["forcing"] = never_html, forcing_html
    return c


def table(head, rows):
    if not rows:
        return ""
    th = "".join('<th%s>%s</th>' % (' class="n"' if h.startswith("#") else "", esc(h.lstrip("#"))) for h in head)
    return "<table><thead><tr>%s</tr></thead><tbody>%s</tbody></table>" % (th, "".join(rows))


def profile_section(r, api, cpu, cpu_total, alloc, handlers):
    """Where the plugin spends its calls, time and memory."""
    pg, secs, sample_ms = r.pg, r.secs, r.sample_ms

    def when(x):
        m = most_in(r.t, x["path"], x["line"], x["name"])
        if not m:
            return ""
        label, n, span = m
        rate = (" &middot; %s a second" % num(n / span)) if span >= 1 else " &middot; within a second"
        return "%s: %s over %.0f s%s" % (esc(label), num(n), span, rate)
    api_rows = ['<tr><td>%s</td><td>%s</td><td>%s</td><td class="n">%s</td><td>%s</td></tr>' % (
        pg.at_cell(x["path"], x["line"]), pg.code_cell(x["path"], x["line"]),
        CALL_NAME.get(x["name"], "<code>%s</code>" % esc(x["name"])), num(x["n"]), when(x)) for x in api[:20]]
    cpu_rows = ['<tr><td>%s</td><td>%s</td><td class="n">%.0f%%</td><td class="n">%s</td></tr>' % (
        pg.at_cell(x["path"], x["line"]), pg.code_cell(x["path"], x["line"]), 100.0 * x["n"] / cpu_total,
        "%.3f" % (x["n"] * sample_ms / secs) if sample_ms else "") for x in cpu[:15]]
    alloc_rows = ['<tr><td>%s</td><td>%s</td><td class="n">%s</td><td class="n">%.1f</td></tr>' % (
        pg.at_cell(x["path"], x["line"]), pg.code_cell(x["path"], x["line"]), num(x["n"]), x["n"] / secs) for x in alloc[:15]]
    handler_rows = ['<tr><td><code>%s</code></td><td>%s</td><td class="n">%s</td><td class="n">%.3f</td><td class="n">%.2f</td></tr>' % (
        esc(h["key"]), pg.at_cell(h["path"], h["line"]), num(h["calls"]), h["gameAvg"], h["gameMax"]) for h in handlers[:15]]
    return "".join([
        '<h2 class="page">Profile</h2><p class="small">Where the plugin spends its calls, time and memory. Nothing here is a fault by itself.</p>',
        "<h3>Client calls by line</h3>" + table(["Line", "Code", "Call", "#Calls in the run", "Most in"], api_rows) if api_rows else "",
        "<h3>Busiest lines</h3>" + table(["Line", "Code", "#Share", "#Game ms a s"], cpu_rows) if cpu_rows else "",
        "<h3>Allocating lines</h3>" + table(["Line", "Code", "#KB", "#KB a s"], alloc_rows) if alloc_rows else "",
        "<h3>Handlers, slowest call first</h3>" + table(["Handler", "Defined at", "#Calls", "#Avg ms", "#Max ms"], handler_rows) if handler_rows else "",
    ])


def coverage_section(c):
    folder_rows = ['<tr><td><code>%s</code></td><td class="n">%s</td><td class="n">%s</td><td class="n">%.0f%%</td></tr>' % (
        esc(d), num(v[1]), num(v[0]), 100.0 * v[1] / max(v[0], 1))
        for d, v in sorted(c["folders"].items(), key=lambda kv: kv[1][1] / max(kv[1][0], 1))]
    return "".join([
        '<h2 class="page">Code reached</h2><p class="small">%d of %d code lines and %d of %d functions ran.</p>' % (
            c["run"], c["active"], c["funcs"] - c["missed"], c["funcs"]),
        table(["Folder", "#Lines run", "#Of", "#Share"], folder_rows),
        c["never"],
    ])


FINDING_ORDER = [
    ("err", "Errors", "Each error with the line that raised it and the calls that led there."),
    ("leak", "Leaks", "The client keeps a destroyed component's hook callbacks, and everything they reference, "
                      "until the plugin unloads. Unsubscribing each hook before its component is destroyed "
                      "frees it. Held counts are the most seen at once in the run."),
    ("slow", "Slow calls", "Handler calls longer than a frame."),
    ("hot", "Hot spots", "Lines over %d client calls, %.1f ms or %d KB a second." % (CALLS_PER_S, MS_PER_S, KB_PER_S)),
    ("read", "Reads with no data", "Names and fields the plugin read that the client had nothing for."),
    ("net", "Requests", "Every request, grouped by address and the line that made it."),
]


def findings_section(found, leak_rest, leak_let_go):
    """The finding cards in report order; (html, counts for the summary)."""
    out, counts = [], []
    for kind, head, intro in FINDING_ORDER:
        if not (found[kind] or (kind == "leak" and leak_let_go)):
            continue
        out.append('<h2>%s</h2><p class="small">%s</p>' % (head, intro))
        out.extend(found[kind])
        if kind == "leak" and leak_let_go:
            out.append('<h3>Held, but let go</h3><p class="small">The client still holds these callbacks, '
                       'but each one has dropped what it referred to, so they keep next to nothing '
                       'alive.</p><table><thead><tr><th>File</th><th class="n">Held at most</th>'
                       '<th class="n">KB they reach</th></tr></thead><tbody>%s</tbody></table>'
                       % "".join(leak_let_go))
        if kind == "leak" and leak_rest:
            out.append('<h3>The other files that keep callbacks</h3><table><thead><tr><th>File</th>'
                       '<th class="n">Held at most</th><th class="n">Hooks</th><th>On</th></tr></thead>'
                       '<tbody>%s</tbody></table>' % "".join(leak_rest))
        if found[kind]:
            counts.append("%d %s" % (len(found[kind]) + (len(leak_rest) if kind == "leak" else 0), head.lower()))
    return "\n".join(out), counts


def main():
    forced_path = None
    if "--forced" in sys.argv:
        at = sys.argv.index("--forced")
        forced_path = sys.argv[at + 1]
        del sys.argv[at:at + 2]
    trace_path = sys.argv[1]
    measure = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] != "-" else None
    measure_text = open(measure, encoding="utf-8", errors="replace").read() if measure else ""
    out_path = sys.argv[3] if len(sys.argv) > 3 else os.path.splitext(trace_path)[0] + "-report.html"
    with open(trace_path, encoding="utf-8") as f:
        t = json.load(f)
    r = Run(t, trace_path, measure_text)
    errors_n = error_cards(r)
    held, leak_rest, leak_let_go = leak_cards(r)
    request_cards(r)
    read_cards(r)
    profile = profile_section(r, *hot_cards(r))
    c = coverage_of(r, forced_path)
    findings_html, counts = findings_section(r.found, leak_rest, leak_let_go)
    check_rows = ["<tr><td>%s</td><td>%s</td></tr>" % (esc(a), esc(b))
                  for a, b in (parse_checks(measure_text) if measure_text else [])]
    cov = 100.0 * c["run"] / max(c["active"], 1)
    fcov = 100.0 * (c["funcs"] - c["missed"]) / max(c["funcs"], 1)
    date = datetime.date.today().strftime("%d %B %Y").lstrip("0")
    summary = ", ".join(counts) if counts else "nothing over the thresholds"
    pg, src, main_name = r.pg, r.src, r.main_name
    page = TEMPLATE.format(
        title=esc(r.title), version=esc(r.version), date=esc(date), seconds="%.0f" % r.secs, errors=errors_n, held=held,
        requests=len(t.get("requests") or []), cov="%.0f" % cov, fcov="%.0f" % fcov, summary=esc(summary), verdict=r.verdict(),
        checks=("<h2>Checks</h2>" + table(["Check", "Result"], check_rows)) if check_rows else "",
        run=run_section(t, measure_text), walks=walk_section(t.get("walks")), findings=findings_html,
        faults=fault_section(t.get("faults"), pg, src, main_name),
        forced=forced_section(t.get("forced"), pg, src, main_name) + c["forcing"], profile=profile,
        coverage=coverage_section(c))
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(page)
    print("%s %s: %s; %.0f%% of lines, %.0f%% of functions ran -> %s" % (r.title, r.version, summary, cov, fcov, out_path))


TEMPLATE = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>{title} {version}: code report</title>
<style>
  :root {{ --ink:#1a2230; --muted:#5a6474; --faint:#8a93a1; --rule:#dde2e8; --panel:#f4f6f8; --accent:#8a6a1f;
    --err:#a3261e; --err-bg:#fbe9e7; --warn:#8a4f0f; --warn-bg:#fbf1e3; --net:#1f5a8a; --net-bg:#e6f0f8;
    --cold:#3f4b5c; --cold-bg:#eef1f5; --hit:#fff1b8; }}
  @page {{ size: Letter; margin: 0.7in 0.65in 0.8in 0.65in;
    @bottom-left {{ content: "{title} {version} \\00B7  code report \\00B7  {date}"; font: 7.5pt "Segoe UI"; color: #8a93a1; }}
    @bottom-right {{ content: "Page " counter(page) " of " counter(pages); font: 7.5pt "Segoe UI"; color: #8a93a1; }} }}
  @page :first {{ @bottom-left {{ content: none; }} }}
  html {{ -webkit-print-color-adjust: exact; print-color-adjust: exact; }}
  body {{ margin: 0; color: var(--ink); font: 9.4pt/1.45 "Segoe UI", sans-serif; }}
  h1, h2, h3, th, .chip, .stat b, .eyebrow, .label {{ font-family: "Bahnschrift", "Segoe UI", sans-serif; }}
  h1 {{ font-size: 28pt; font-weight: 600; margin: 0 0 4pt; line-height: 1.05; }}
  h2 {{ font-size: 14pt; font-weight: 600; margin: 18pt 0 4pt; padding-bottom: 4pt; border-bottom: 1.4pt solid var(--ink);
    break-after: avoid; }}
  h2.page {{ break-before: page; }}
  h3 {{ font-size: 10.5pt; font-weight: 600; margin: 12pt 0 3pt; break-after: avoid; }}
  .finding h3 {{ margin: 0; }}
  p {{ margin: 0 0 6pt; }}
  code, pre {{ font-family: "Cascadia Mono", Consolas, monospace; }}
  code {{ font-size: 8pt; }}
  .eyebrow {{ font-size: 8pt; letter-spacing: .14em; text-transform: uppercase; color: var(--accent); font-weight: 600;
    margin-bottom: 8pt; }}
  .masthead {{ border-top: 3pt solid var(--accent); padding-top: 14pt; }}
  .subtitle {{ font-size: 11pt; color: var(--muted); margin: 0 0 12pt; }}
  .stats {{ display: grid; grid-template-columns: repeat(5, 1fr); gap: 7pt; margin: 6pt 0 8pt; }}
  .stat {{ border: .6pt solid var(--rule); padding: 7pt 8pt; }}
  .stat b {{ display: block; font-size: 15pt; font-weight: 600; font-variant-numeric: tabular-nums; }}
  .stat span {{ display: block; font-size: 7.6pt; color: var(--muted); line-height: 1.3; margin-top: 2pt; }}
  .verdict {{ background: var(--panel); border-left: 3pt solid var(--accent); padding: 7pt 10pt; margin: 4pt 0 10pt; }}
  .small {{ font-size: 8.2pt; color: var(--muted); }}
  .finding {{ border: .6pt solid var(--rule); border-radius: 3pt; padding: 8pt 10pt; margin: 8pt 0; break-inside: avoid; }}
  .head {{ display: flex; align-items: center; gap: 8pt; margin-bottom: 3pt; }}
  .facts {{ color: var(--muted); font-size: 8.6pt; margin-bottom: 4pt; }}
  .chip {{ font-size: 6.8pt; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; padding: 1pt 5pt;
    border-radius: 2pt; white-space: nowrap; }}
  .err {{ background: var(--err-bg); color: var(--err); }} .leak, .hot, .slow {{ background: var(--warn-bg); color: var(--warn); }}
  .net, .held {{ background: var(--net-bg); color: var(--net); }} .read, .cold {{ background: var(--cold-bg); color: var(--cold); }}
  .fail {{ background: var(--err-bg); color: var(--err); }} td.bad {{ color: var(--err); font-weight: 600; }} td.good {{ color: var(--net); }} td.skip {{ color: var(--muted); }}
  pre.code > span.gap {{ color: var(--muted); font-style: italic; padding: 2pt 8pt; }}
  .steps {{ font-size: 8.2pt; margin: 2pt 0 4pt; padding-left: 16pt; }} .steps li {{ margin: 1pt 0; }}
  .held {{ font-size: 8pt; color: var(--muted); margin: 3pt 0 0; padding-left: 14pt; }}
  .where {{ font-size: 8.4pt; margin: 2pt 0 3pt; color: var(--muted); }}
  pre.code {{ background: var(--panel); font-size: 7.8pt; line-height: 1.55; padding: 4pt 0; margin: 0 0 4pt;
    white-space: pre-wrap; word-break: break-all; }}
  pre.code > span {{ display: block; padding: 0 8pt; }}
  pre.code > span.hit {{ background: var(--hit); }}
  .ln {{ color: var(--faint); display: inline-block; min-width: 3.4em; }}
  .chain {{ font-size: 8pt; }} .chain ol {{ margin: 2pt 0 0; padding-left: 16pt; }}
  .label {{ font-size: 7.4pt; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); font-weight: 600; }}
  table {{ width: 100%; border-collapse: collapse; font-size: 8.2pt; margin: 4pt 0 8pt; }}
  th {{ text-align: left; font-size: 7.4pt; letter-spacing: .04em; text-transform: uppercase; color: var(--muted);
    border-bottom: 1pt solid var(--ink); padding: 4pt 5pt 3pt; }}
  td {{ border-bottom: .6pt solid var(--rule); padding: 3pt 5pt; vertical-align: top; }}
  td code {{ font-size: 7.6pt; }}
  td.n, th.n {{ text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }}
  .fn {{ font-size: 7.2pt; color: var(--faint); font-family: "Cascadia Mono", Consolas, monospace; }}
  tr {{ break-inside: avoid; }} thead {{ display: table-header-group; }}
  .chart {{ margin: 6pt 0 8pt; break-inside: avoid; }} .chart svg {{ display: block; }}
  .band0 {{ fill: #f4f6f8; }} .band1 {{ fill: #e9edf1; }} .series {{ fill: none; stroke: var(--accent); stroke-width: 1.6; }}
  .end {{ fill: var(--accent); }} .tick {{ font: 7pt "Segoe UI"; fill: var(--muted); }}
</style></head><body>
<div class="masthead"><div class="eyebrow">Code report</div><h1>{title} {version}</h1>
<p class="subtitle">Every call, line and request followed over a {seconds} s run &middot; {date}</p></div>
<div class="stats">
  <div class="stat"><b>{errors}</b><span>errors</span></div>
  <div class="stat"><b>{held}</b><span>callbacks held on destroyed components, at most</span></div>
  <div class="stat"><b>{requests}</b><span>network requests</span></div>
  <div class="stat"><b>{cov}%</b><span>of code lines ran</span></div>
  <div class="stat"><b>{fcov}%</b><span>of functions ran</span></div>
</div>
<div class="verdict"><b>Verdict:</b> {verdict}.<br>Findings: {summary}.</div>
{run}
{checks}
{findings}
{walks}
{faults}
{forced}
{profile}
{coverage}
</body></html>
"""

if __name__ == "__main__":
    main()
