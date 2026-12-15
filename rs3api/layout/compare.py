"""Two report runs of one plugin side by side: what changed between its versions.

usage: python -I compare.py <before out dir> <after out dir> <html out> [--title T] [--before-label L] [--after-label L]
Each out dir is a plugin_report.py output folder (trace.json, coverage.md).
"""
import argparse
import collections
import html
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from limits import CALL_NAME, CALLS_PER_S, HANDLER_MS, LET_GO, LIBRARY, NOISE  # noqa: E402



def esc(s):
    return html.escape(str(s))


def num(v):
    if v is None:
        return "-"
    if isinstance(v, float) and not v.is_integer():
        return "{:,.1f}".format(v)
    return "{:,}".format(int(v))


class Run:
    """One run's trace, with paths made relative to its plugin."""

    def __init__(self, folder):
        self.folder = Path(folder)
        self.t = json.loads((self.folder / "trace.json").read_text(encoding="utf-8"))
        self.dir = self.t["dir"].replace("\\", "/")
        self.deps = {k: v.replace("\\", "/") for k, v in (self.t.get("plugins") or {}).items()}
        cov = (self.folder / "coverage.md").read_text(encoding="utf-8") if (self.folder / "coverage.md").exists() else ""
        self.lines = self._pct(cov, "lines")
        self.funcs = self._pct(cov, "functions")

    @staticmethod
    def _pct(text, what):
        m = re.search(r"%s: (\d+) of (\d+) run \(([\d.]+)%%\)" % what, text)
        return float(m.group(3)) if m else None

    def rel(self, path):
        path = (path or "").replace("\\", "/")
        if path.startswith(self.dir):
            return path[len(self.dir):]
        for name, d in self.deps.items():
            if path.startswith(d):
                return "%s: %s" % ("GEPL" if name.isdigit() else name, path[len(d):])
        return path.rsplit("/", 1)[-1]

    def mine(self, path):
        return (path or "").replace("\\", "/").startswith(self.dir)

    # leaks: file -> (held at most, bytes reached)
    def leaks(self):
        by = collections.defaultdict(lambda: [0, 0])
        for k in self.t.get("kept") or []:
            if self.mine(k.get("path")):
                f = by[self.rel(k["path"])]
                f[0] += k["n"]
                f[1] += k.get("bytes") or 0
        return dict(by)

    def calls(self):
        out = collections.Counter()
        for r in self.t.get("api") or []:
            if self.mine(r["path"]):
                out[(self.rel(r["path"]), r["name"])] += r["n"]
        return out

    def handlers(self):
        out = {}
        for h in self.t.get("handlers") or []:
            if not self.mine(h.get("path")) and h.get("key") != "load":
                continue
            if h.get("plugin") not in (None, self.t.get("plugin")):
                continue
            key = re.sub(r":\d+", "", h["key"])
            prev = out.get(key)
            if prev is None or h["gameMax"] > prev["gameMax"]:
                out[key] = h
        return out

    def errors(self):
        out = collections.Counter()
        for e in self.t.get("errors") or []:
            msg = e.get("message") or ""
            if "forced failure (test)" in msg:
                continue
            msg = msg.replace(self.dir, "")
            out[re.sub(r":\d+:", ":N:", msg)[:200]] += 1
        return out

    def timeline(self):
        tl = self.t.get("timeline") or []
        if not tl:
            return {}
        kb = [p["kb"] / 1024 for p in tl]
        return {"start": kb[0], "peak": max(kb), "end": kb[-1], "kept": max(p.get("kept", 0) for p in tl),
                "live": tl[-1].get("live")}

    def faults(self):
        out = {}
        for f in self.t.get("faults") or []:
            checks = f.get("checks") or []
            vals = []
            for c in checks:
                if isinstance(c, dict):
                    c = [c.get("1"), c.get("2", "skip"), c.get("3")]
                vals.append(c)
            held = sum(1 for c in vals if c[1] is True)
            failed = [c[0] for c in vals if c[1] is False]
            out[f["name"]] = ("not exercised" if not f.get("exercised", True) else
                              ("held all %d" % held if not failed else "failed: " + ", ".join(failed)))
        return out


def calls_of(name):
    """A call kind in the plural: "field reads on game objects", "calls to Find"."""
    if name in CALL_NAME:
        return CALL_NAME[name].replace("a ", "", 1) + "s on game objects"
    return "calls to %s" % name


def needs(run, real_leaks):
    """Files of the run over the report's thresholds: (file, why) in order of weight."""
    secs = run.t.get("seconds") or 1
    out = []
    for f, (held, size) in sorted(real_leaks.items(), key=lambda kv: -kv[1][1]):
        out.append((f, "keeps %s callbacks on destroyed window parts that still hold data" % num(held)))
    for key, h in sorted(run.handlers().items(), key=lambda kv: -kv[1]["gameMax"]):
        if h["gameMax"] >= HANDLER_MS:
            out.append((run.rel(h["path"]), "%s takes up to %.1f ms in game, longer than a frame" % (key, h["gameMax"])))
    hot = collections.Counter()
    for r in run.t.get("api") or []:
        if run.mine(r["path"]) and r["name"] not in LIBRARY:
            hot[(run.rel(r["path"]), r["name"])] += r["n"]
    for (f, name), n in hot.most_common():
        if n / secs < CALLS_PER_S or sum(1 for x in out if " a second" in x[1]) >= 5:
            break
        out.append((f, "%s %s, %s a second" % (num(n), calls_of(name), num(round(n / secs)))))
    for msg, n in run.errors().items():
        m = re.search(r"([\w/.-]+\.lua):N:", msg)
        out.append((m.group(1) if m else "(no file)", "error %s times: %s" % (num(n), msg[:120])))
    return out


def verdict(rows):
    """better and worse among (label, before, after, lower_better)."""
    better, worse = [], []
    for label, x, y, lower in rows:
        if x is None or y is None or x == y:
            continue
        base = abs(x) or abs(y)
        if base and abs(y - x) / base < NOISE:
            continue
        (better if (y < x) == lower else worse).append((label, x, y))
    if better and not worse:
        return "Became more efficient", better, worse
    if worse and not better:
        return "Became less efficient", better, worse
    if better and worse:
        return "More efficient in some ways, less in others", better, worse
    return "No change worth naming", better, worse


def change(a, b, lower_better=True, unit=""):
    if a is None or b is None:
        return ""
    if a == b:
        return '<span class="same">same</span>'
    better = (b < a) == lower_better
    pct = ("%+.0f%%" % ((b - a) * 100.0 / a)) if a else ""
    return '<span class="%s">%s%s %s</span>' % ("good" if better else "bad", "+" if b > a else "",
                                               num(b - a) + unit, pct)


def table(head, rows, cls=""):
    return '<table class="%s"><thead><tr>%s</tr></thead><tbody>%s</tbody></table>' % (
        cls, "".join("<th>%s</th>" % h for h in head), "".join(rows))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("before")
    ap.add_argument("after")
    ap.add_argument("out")
    ap.add_argument("--title", default="Before and after")
    ap.add_argument("--before-label", default="Before")
    ap.add_argument("--after-label", default="After")
    ap.add_argument("--changes", help="a text file, one changed-code note a line")
    a = ap.parse_args()
    b, n = Run(a.before), Run(a.after)
    bl, al = esc(a.before_label), esc(a.after_label)

    lb, la = b.leaks(), n.leaks()

    def leak_split(leaks, run):
        measured = any(k.get("bytes") is not None for k in run.t.get("kept") or [])
        real = {f: v for f, v in leaks.items() if not measured or v[1] >= LET_GO * v[0]}
        return real, {f: v for f, v in leaks.items() if f not in real}
    rb, gb = leak_split(lb, b)
    ra, ga = leak_split(la, n)
    tb, ta = b.timeline(), n.timeline()
    fb, fa = b.faults(), n.faults()
    eb, ea = b.errors(), n.errors()
    cb, ca = b.calls(), n.calls()
    load_b = b.handlers().get("load", {}).get("gameAvg")
    load_a = n.handlers().get("load", {}).get("gameAvg")

    def row(label, x, y, lower_better=True, fmt=num, unit=""):
        return "<tr><td>%s</td><td class='n'>%s</td><td class='n'>%s</td><td>%s</td></tr>" % (
            esc(label), fmt(x), fmt(y), change(x, y, lower_better, unit))
    held_b, held_a = sum(v[0] for v in rb.values()), sum(v[0] for v in ra.values())
    kb_b, kb_a = sum(v[1] for v in lb.values()) / 1024, sum(v[1] for v in la.values()) / 1024
    summary = [
        row("Errors (distinct)", len(eb), len(ea)),
        row("Files keeping callbacks that hold data", len(rb), len(ra)),
        row("Those callbacks, most held at once", held_b, held_a),
        row("KB of data the held callbacks point at (shared data counted per callback)", kb_b, kb_a),
        row("Files whose held callbacks let go of their data", len(gb), len(ga), lower_better=False),
        row("Client calls from its own code", sum(cb.values()), sum(ca.values())),
        row("Load, game ms", load_b, load_a),
        row("Memory at start, MB", tb.get("start"), ta.get("start")),
        row("Memory at its highest, MB", tb.get("peak"), ta.get("peak")),
        row("Memory at the end, MB", tb.get("end"), ta.get("end")),
        row("Callbacks held on destroyed parts, at most", tb.get("kept"), ta.get("kept")),
        row("Lines of code reached, %", b.lines, n.lines, lower_better=False),
        row("Functions reached, %", b.funcs, n.funcs, lower_better=False),
    ]

    leak_rows = []
    for f in sorted(set(lb) | set(la), key=lambda f: (-max(lb.get(f, [0, 0])[1], la.get(f, [0, 0])[1]), f)):
        x, y = lb.get(f, [0, 0]), la.get(f, [0, 0])
        state = ("let go" if f in ga else "holds data") if f in la else "gone"
        leak_rows.append("<tr><td><code>%s</code></td><td class='n'>%s</td><td class='n'>%.1f</td><td class='n'>%s</td>"
                         "<td class='n'>%.1f</td><td>%s</td></tr>" % (esc(f), num(x[0]), x[1] / 1024, num(y[0]),
                                                                      y[1] / 1024, state))

    call_rows = []
    for key in sorted(set(cb) | set(ca), key=lambda k: (-max(cb.get(k, 0), ca.get(k, 0)), k))[:20]:
        call_rows.append("<tr><td><code>%s</code></td><td><code>%s</code></td><td class='n'>%s</td><td class='n'>%s</td>"
                         "<td>%s</td></tr>" % (esc(key[0]), esc(key[1]), num(cb.get(key, 0)), num(ca.get(key, 0)),
                                               change(cb.get(key, 0), ca.get(key, 0))))

    hb, ha = b.handlers(), n.handlers()
    hand_rows = []
    for key in sorted(set(hb) | set(ha), key=lambda k: (-max(hb.get(k, {}).get("gameMax", 0), ha.get(k, {}).get("gameMax", 0)), k))[:15]:
        x, y = hb.get(key, {}), ha.get(key, {})
        hand_rows.append("<tr><td><code>%s</code></td><td class='n'>%s</td><td class='n'>%s</td><td class='n'>%s</td>"
                         "<td class='n'>%s</td><td>%s</td></tr>" % (
                             esc(key), num(x.get("gameAvg")), num(x.get("gameMax")), num(y.get("gameAvg")),
                             num(y.get("gameMax")), change(x.get("gameMax"), y.get("gameMax"))))

    err_rows = []
    for msg in sorted(set(eb) | set(ea)):
        err_rows.append("<tr><td><code>%s</code></td><td class='n'>%s</td><td class='n'>%s</td></tr>" % (
            esc(msg), num(eb.get(msg, 0)), num(ea.get(msg, 0))))

    fault_rows = ["<tr><td>%s</td><td>%s</td><td>%s</td></tr>" % (esc(k), esc(fb.get(k, "-")), esc(fa.get(k, "-")))
                  for k in list(fb) + [k for k in fa if k not in fb]]

    changes = ""
    if a.changes and Path(a.changes).exists():
        items = [line.strip() for line in Path(a.changes).read_text(encoding="utf-8").splitlines() if line.strip()]
        changes = "<h2>What changed in the code</h2><ul>%s</ul>" % "".join("<li>%s</li>" % esc(i) for i in items)

    failed_b = sum(1 for v in fb.values() if v.startswith("failed"))
    failed_a = sum(1 for v in fa.values() if v.startswith("failed"))
    worst_b = max((h["gameMax"] for h in hb.values()), default=None)
    worst_a = max((h["gameMax"] for h in ha.values()), default=None)
    said, better, worse = verdict([
        ("errors", len(eb), len(ea), True),
        ("files keeping callbacks that hold data", len(rb), len(ra), True),
        ("client calls from its own code", sum(cb.values()), sum(ca.values()), True),
        ("load, game ms", load_b, load_a, True),
        ("memory at its highest, MB", tb.get("peak"), ta.get("peak"), True),
        ("slowest handler call, game ms", worst_b, worst_a, True),
        ("failure checks failed", failed_b, failed_a, True),
    ])

    for key in sorted(set(hb) & set(ha)):
        x, y = hb[key]["gameMax"], ha[key]["gameMax"]
        if max(x, y) >= 1 and (y <= x / 2 or y >= x * 2):
            (better if y < x else worse).append(("%s, slowest call in game ms" % key, x, y))
    for key in sorted(k for k in set(cb) & set(ca) if k[1] != "?"):
        x, y = cb[key], ca[key]
        if max(x, y) >= 10000 and (y <= x / 2 or y >= x * 2):
            (better if y < x else worse).append(("%s, %s" % (key[0], calls_of(key[1])), x, y))

    def moved(items):
        return "".join("<li>%s: %s to %s</li>" % (esc(label), num(x), num(y)) for label, x, y in items)
    todo = needs(n, ra)
    for name, v in fa.items():
        if v.startswith("failed"):
            todo.append(("(when %s)" % name, v))
    verdict_html = '<div class="verdict"><b>Verdict: %s.</b></div>' % esc(said)
    if better:
        verdict_html += "<p>Better:</p><ul>%s</ul>" % moved(better)
    if worse:
        verdict_html += "<p>Worse:</p><ul>%s</ul>" % moved(worse)
    if todo:
        verdict_html += ("<p>Improvements needed at:</p><table><thead><tr><th>File</th><th>Why</th></tr></thead>"
                         "<tbody>%s</tbody></table>" % "".join(
                             "<tr><td><code>%s</code></td><td>%s</td></tr>" % (esc(f), esc(w)) for f, w in todo))
    else:
        verdict_html += "<p>Nothing over the report's thresholds in %s.</p>" % al

    page = """<!DOCTYPE html><html><head><meta charset="utf-8"><title>{title}</title><style>
body {{ font: 10pt/1.45 "Segoe UI", Arial, sans-serif; color: #1d232b; margin: 28px 34px; }}
h1 {{ font-size: 19pt; margin: 0 0 4px; }} h2 {{ font-size: 13pt; margin: 22px 0 6px; border-bottom: 1px solid #d5dbe2; }}
p.small, .small {{ color: #56606b; font-size: 8.8pt; }}
table {{ border-collapse: collapse; width: 100%; font-size: 8.6pt; margin: 4px 0 10px; }}
th, td {{ text-align: left; padding: 3px 6px; border-bottom: 1px solid #e6eaef; vertical-align: top; }}
th {{ background: #f1f4f7; }} td.n, th.n {{ text-align: right; font-variant-numeric: tabular-nums; }}
code {{ font: 8.2pt Consolas, monospace; word-break: break-all; }}
.verdict {{ font-size: 12pt; margin: 4px 0 6px; }}
.good {{ color: #1e7a3d; font-weight: 600; }} .bad {{ color: #b3261e; font-weight: 600; }} .same {{ color: #7a838d; }}
</style></head><body>
<h1>{title}</h1>
<p class="small">The same test runs on both versions: the same saved log, the same game data and the same steps, so the
differences come from the code. Game time is the cost model used throughout these reports, not a stopwatch in the
client. {bl} is the version scanned before; {al} is the new one.</p>
<h2>Verdict</h2>{verdict}
<h2>Summary</h2>{summary}
<h2>Callbacks held on destroyed window parts, by file</h2>
<p class="small">The client keeps every hook a destroyed part had until the plugin unloads. "KB reached" is what those
callbacks still point at: a callback that has let go of its data reaches next to nothing. Data two callbacks share is counted for each, and much of it stays alive anyway (the log itself), so it is not memory freed: the memory rows above show that.</p>{leaks}
<h2>Busiest client calls, by file</h2>{calls}
<h2>Costliest handlers, game ms</h2>{hands}
<h2>Errors</h2>{errs}
<h2>When things fail</h2>{faults}
{changes}
</body></html>""".format(
        title=esc(a.title), bl=bl, al=al, verdict=verdict_html,
        summary=table(["", bl, al, "Change"], summary),
        leaks=table(["File", bl + ": held", "KB reached", al + ": held", "KB reached", al], leak_rows),
        calls=table(["File", "Call", bl, al, "Change"], call_rows),
        hands=table(["Handler", bl + " average", "most", al + " average", "most", "Change in most"], hand_rows),
        errs=table(["Error", bl, al], err_rows) if err_rows else "<p>None in either.</p>",
        faults=table(["Failure", bl, al], fault_rows),
        changes=changes)
    Path(a.out).write_text(page, encoding="utf-8")
    print("compared -> %s" % a.out)


if __name__ == "__main__":
    main()
