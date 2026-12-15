"""Leak report per plugin from the plugin_sim leak run."""
import json, os, re, statistics, sys

ROOT, SUB = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "leaks"
DIR = os.path.join(ROOT, SUB)
rows = json.load(open(os.path.join(ROOT, "manifest.json")))
# control first
if os.path.exists(os.path.join(DIR, "_control.txt")):
    rows = [["empty-menus", "_control", "control", 0, "", ""]] + rows
GROWS_KB = 16


def world_lines(text):
    """Churn, relog, repeated events, dependency reloads and the network, from one report."""
    out = {"churn": [], "repeat": [], "relog": None, "deps": [], "http": None, "writes": []}
    lines = text.splitlines()
    for n, line in enumerate(lines):
        m = re.match(r"^churn (\w+), \d+ a cycle: ([+-][\d.]+) KB, ([+-][\d.]+) kept callbacks a cycle(.*)$", line)
        if m:
            out["churn"].append((m.group(1).replace("Added", ""), float(m.group(2)), float(m.group(3)), m.group(4).strip()))
        m = re.match(r"^repeat (\w+) x\d+: ([+-][\d.]+) KB, ([+-][\d.]+) kept callbacks a fire", line)
        if m:
            grew = [l.strip() for l in lines[n + 1:n + 4] if l.startswith("  grew")]
            out["repeat"].append((m.group(1), float(m.group(2)), float(m.group(3)), grew))
        m = re.match(r"^relog and world hop: ([+-][\d.]+) KB, ([+-][\d.]+) kept", line)
        if m:
            out["relog"] = (float(m.group(1)), float(m.group(2)))
        m = re.match(r"^dependency (\S+) \((\S+)\) reloaded (\d+) times: (\d+) old copies of it kept, ([+-]?\d+) KB a cycle", line)
        if m:
            out["deps"].append((m.group(1), int(m.group(4)), int(m.group(5))))
        m = re.match(r"^http: (\d+) requests \((.*?)\), ([\d.]+) KB in, latency median (\d+) ms, slowest (\d+) ms", line)
        if m:
            out["http"] = (int(m.group(1)), m.group(2), float(m.group(3)), int(m.group(4)), int(m.group(5)))
        m = re.match(r"^  write held (\S+) (\S+): (.*)$", line)
        if m:
            out["writes"].append((m.group(1), m.group(2), m.group(3)))
    return out


def grab(pat, text, default=""):
    m = re.search(pat, text, re.M)
    return m.group(1) if m else default


def block(text, head):
    """The indented lines under a report heading."""
    i = text.find(head)
    if i < 0:
        return []
    out = []
    for line in text[i:].splitlines()[1:]:
        if not line.startswith("  "):
            break
        out.append(line.strip())
    return out


NAMES = {str(r[0]): r[1] for r in rows}


def chain_kind(segs):
    """What holds an old copy: a module's state, a kept callback, or a live component."""
    hows = [s.split(" > ", 1)[0] for s in segs]
    whats = [s.split(" > ", 1)[1] if " > " in s else "" for s in segs]
    if len(hows) > 1 and hows[1] == "[kept]":
        return "callback the client kept on a destroyed component (played on Quest Helper)"
    if len(hows) > 2 and hows[1] == "[plugins]":
        holder = NAMES.get(hows[2].strip("[]"), hows[2])
        return "%s's own Lua state (real in game, pure Lua)" % holder
    if hows[0] == "events" and len(hows) > 2:
        return "a dependency's event handler %s still pointing at it (real in game: the handler is the dependency's)" % hows[2]
    if any(w.startswith("component ") and "(destroyed)" not in w for w in whats):
        return "live component a dependency made (inferred: unload leaves it)"
    return "other: " + " | ".join(segs[:3])


def chain_where(segs, mid):
    """The dependency line and the plugin's own line the chain runs through."""
    dep = own = ""
    for s in segs:
        what = s.split(" > ", 1)[1] if " > " in s else ""
        m = re.match(r"(dependency|\d+) fn (\S+)", what)
        if not m:
            continue
        if m.group(1) == str(mid):
            own = own or m.group(2)
        elif not own:
            dep = m.group(2)
    return dep, own


LOGIC_PER_S, DRAW_PER_S = 50, 1000 / 10.5
ALLOC_US_PER_KB = 2.25


def profile_rows(text, mid=None):
    """Rows of the per-call table, the plugin's own unless mid is None: call, calls, KB/s, game avg, game max."""
    out = []
    head = text.find("game max")
    if head < 0:
        return out
    for line in text[head:].splitlines()[1:]:
        parts = line.split()
        if len(parts) < 8:
            break
        try:
            calls, kbs = int(parts[-6]), float(parts[-5].rstrip("+"))
            gavg, gmax = float(parts[-2]), float(parts[-1])
        except ValueError:
            break
        if mid is None or parts[0] == str(mid):
            out.append((" ".join(parts[1:-6]), calls, kbs, gavg, gmax))
    return out


def perf(text, mid):
    """Load, steady cost a second of play, garbage, slowest call, scans."""
    loads = [float(x) for x in grab(r"^load in game, estimated: ([\d. ]+) ms", text).split()]
    rows = profile_rows(text, mid)
    # run length, sim clock first
    logicCalls = max((r[1] for r in profile_rows(text) if r[0].startswith("Event.Logic")), default=0)
    simulated = grab(r"^simulated: ([\d.]+) s", text)
    seconds = float(simulated) if simulated else (logicCalls / LOGIC_PER_S if logicCalls else None)
    logicCalls = seconds * LOGIC_PER_S if seconds else logicCalls
    # handlers that fire all run long
    steady = [r for r in rows if r[0].startswith("Event.ServerLogic")
              or (r[0].startswith(("Event.Logic", "Event.Draw")) and r[1] >= logicCalls / 2)]
    msps = sum(r[3] * r[1] for r in steady) / seconds if seconds else 0.0
    garbage = sum(r[2] for r in steady)
    # rescale runs from before the fix
    if seconds and "KB/s per simulated second" not in text:
        gap = float(grab(r"reloads, ([\d.]+)s apart", text, "2"))
        count = int(grab(r"^old copies kept: \d+ of (\d+)", text, "0"))
        garbage *= gap * (count + 1) / seconds
    worst = max((r for r in rows if r[0] not in ("load", "shutdown")), key=lambda r: r[4], default=None)
    finds = int(grab(r"^Inventory.Find: (\d+) calls", text, "0"))
    findsPerS = finds / seconds if seconds else None
    return {
        "first": loads[0] if loads else None,
        "reload": statistics.median(loads[1:]) if len(loads) > 1 else None,
        "msps": msps, "garbage": garbage, "gcms": garbage * ALLOC_US_PER_KB / 1000,
        "worst": worst, "finds": finds, "findsPerS": findsPerS,
        "limit": len(re.findall(r"took over \d+ ms|Maximum function execution time of \d+ ms", text)),
    }


def player(text):
    """Reopening the panels and sitting idle, no reload."""
    out = {}
    for ev, kb, kept in re.findall(r"^(\w+)LayerReady reopened \d+ times: ([+-][\d.]+) KB, ([+-][\d.]+) kept", text, re.M):
        out[ev] = "%s KB, %s callbacks" % (kb, kept)
    out["idle"] = grab(r"^idle \S+: [+-][\d.]+ KB \(([+-][\d.]+) KB a minute\)", text)
    return out


players, perfs, worlds, worldNotes = [], [], [], []
table, details, reloads = [], [], ""
for mid, slug, ver, *_ in rows:
    path = os.path.join(DIR, slug + ".txt")
    if not os.path.exists(path) and os.path.exists(os.path.join(DIR, slug + chr(0xF00D) + ".txt")):
        path = os.path.join(DIR, slug + chr(0xF00D) + ".txt")
    text = open(path, encoding="utf-8", errors="replace").read() if os.path.exists(path) else ""
    if "old copies kept:" not in text:
        first = next((l for l in text.splitlines() if l.strip()), "no report")
        table.append((slug, ver, "sim failed", "", "", "", "", ""))
        details.append((slug, ["sim failed: " + first[:300]]))
        continue
    old = grab(r"^old copies kept: (\d+) of", text)
    reloads = grab(r"^old copies kept: \d+ of (\d+)", text)
    pins = grab(r"^pinned by a throwing API call: (\d+)", text)
    heap = [float(x) for x in grab(r"after each load: ([\d. -]+) \(", text).split()]
    diffs = [b - a for a, b in zip(heap, heap[1:])]
    # steps after the first reload
    later = diffs[1:] or diffs
    perReload = statistics.median(later) if later else 0.0
    steady = len(later) >= 2 and all(d > 0 for d in later)
    passKB, passLive, passKept = (grab(r"first load, pass 2 to \d+: ([+-]?\d+) KB, ([+-]?\d+) live, ([+-]?\d+) kept", text, ""),
                                  grab(r"first load, pass 2 to \d+: [+-]?\d+ KB, ([+-]?\d+) live", text, "0"),
                                  grab(r"first load, pass 2 to \d+: .*?([+-]?\d+) kept a pass", text, "0"))
    cbs = grab(r"^callbacks kept on destroyed components: (.*)$", text)
    live = grab(r"^live components by maker, end of run: (.*)$", text)

    errors = re.findall(r"^error: (.*)$", text, re.M)
    loadErr = next((e for e in errors if e.startswith("load:")), None)
    if loadErr:
        table.append((slug, ver, "", "", "", "", "", "not measured: did not load in the sim"))
        details.append((slug, ["load error in the sim: " + loadErr[5:].strip()[:260]]))
        continue
    w = world_lines(text)
    churn = max(w["churn"], key=lambda c: c[1], default=None)
    rep = max(w["repeat"], key=lambda r: r[1], default=None)
    http = w["http"]
    worlds.append((
        slug,
        "%s %+.1f KB, %+.0f callbacks%s" % (churn[0], churn[1], churn[2], " " + churn[3] if churn[3] else "")
        if churn else "no entity events",
        "%+.1f KB, %+.0f callbacks" % w["relog"] if w["relog"] else "no game-state handler",
        "%s %+.2f KB, %+.2f callbacks" % (rep[0], rep[1], rep[2]) if rep else "nothing over 0.1 KB",
        "; ".join("%s: %d old, %+d KB" % d for d in w["deps"]) or "no dependencies",
        "%d (%s), %.0f KB, median %d ms" % (http[0], http[1], http[2], http[3]) if http else "none",
    ))
    notes = []
    for c in w["churn"]:
        if c[1] >= 1 or c[2] > 0:
            notes.append("churn %s: %+.1f KB and %+.0f callbacks per 20 arriving and leaving %s" % c)
    for r in w["repeat"]:
        notes.append("repeat %s: %+.2f KB, %+.2f callbacks a fire" % r[:3] + ("; " + "; ".join(r[3]) if r[3] else ""))
    for wr in w["writes"]:
        notes.append("held %s %s, checks: %s" % wr)
    if notes:
        worldNotes.append((slug, notes))
    pl = player(text)
    players.append((slug, pl.get("Settings", "not opened"), pl.get("Content", "not opened"), pl["idle"] or "?"))
    p = perf(text, mid)
    w = p["worst"]
    perfs.append((slug,
                   "%.1f" % p["first"] if p["first"] is not None else "?",
                   "%.1f" % p["reload"] if p["reload"] is not None else "?",
                   "%.2f" % p["msps"], "%.0f" % p["garbage"], "%.2f" % p["gcms"],
                   "%.1f (%s)" % (w[4], w[0][:40]) if w else "",
                   ("%d (%.0f/s)" % (p["finds"], p["findsPerS"]) if p["findsPerS"] else str(p["finds"])) if p["finds"] else "0",
                   str(p["limit"])))
    verdict = []
    if int(old or 0):
        verdict.append("keeps old copies")
    if int(pins or 0):
        verdict.append("pinned")
    if perReload >= GROWS_KB and steady:
        verdict.append("grows per reload")
    if int(passKept) > 0 or (passKB and int(passKB) >= GROWS_KB):
        verdict.append("grows while open")
    table.append((slug, ver, "%s of %s" % (old, reloads), pins, "%+.0f" % perReload + (" steady" if steady else ""),
                  "%s KB, %s kept" % (passKB or "?", passKept), cbs if len(cbs) < 40 else cbs[:37] + "...",
                  ", ".join(verdict) or "no leak seen"))

    notes = ["heap after each load (KB): " + " ".join("%.0f" % h for h in heap)]
    kinds = {}
    for line in block(text, "chains holding them:"):
        segs = re.sub(r"^\d+\.\s*", "", line).split(" | ")
        dep, own = chain_where(segs, mid)
        key = (chain_kind(segs), dep, own)
        kinds[key] = kinds.get(key, 0) + 1
    for (kind, dep, own), n in sorted(kinds.items(), key=lambda kv: -kv[1]):
        via = ", ".join(x for x in ("through " + dep if dep else "", "from " + own if own else "") if x)
        notes.append("held by %s%s (%d chains)" % (kind, ", " + via if via else "", n))
    notes += ["kept callback at " + l for l in block(text, "callbacks kept on destroyed components:")[:4]]
    notes += ["grew last reload: " + l for l in block(text, "grew over the last reload:")[:3]]
    if live and live != "none":
        notes.append("live components at end: " + live)
    if errors:
        notes.append("handler error in the sim, so some of it went unexercised: " + errors[0][:220])
    if verdict or errors:
        details.append((slug, notes))

out = ["Leak run: plugin_sim, %s reloads 2 s apart, 4 click passes on the first load." % (reloads or "6"),
       "Copies and pins are counts; per reload is the median heap step after the first reload; while open is passes 2-4 of the first load.",
       "",
       "| plugin | ver | old copies kept | pins | KB per reload | while open, a pass | callbacks on destroyed, end | verdict |",
       "| --- | --- | --- | --- | --- | --- | --- | --- |"]
out += ["| " + " | ".join(r) + " |" for r in table]
out += ["",
        "## Leaks a player hits without reloading",
        "",
        "Settings and ribbon panels reopened 5 more times after the first load, then 20 s idle. Per reopen: heap growth after a full collect, and callbacks left on the cleared panel's components.",
        "",
        "| plugin | settings panel, a reopen | ribbon panel, a reopen | idle, KB a minute |",
        "| --- | --- | --- | --- |"]
out += ["| " + " | ".join(r) + " |" for r in players]
out += ["",
        "## Performance",
        "",
        "In-game estimates from the sim's cost model (gc-probe 0.3.0 fit). Per second of play sums the plugin's own Logic (50 a second) and Draw (95 a second) handlers. Garbage is what those handlers allocate a second; GC ms is that at 2.8 us a KB. Slowest call is the worst single call, events and clicks included. Inventory.Find counts calls across the run; a full id scan is 4097 calls, about 1 ms in game.",
        "",
        "| plugin | first load ms | reload ms | ms a second of play | garbage KB/s | GC ms a second | slowest call ms | Inventory.Find | over 1000 ms |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
out += ["| " + " | ".join(r) + " |" for r in perfs]
out.append("")
out += ["## World, events, dependencies and network",
        "",
        "Churn: 3 cycles of 20 fresh entities arriving then leaving, the worst kind shown, growth a cycle after the first. "
        "Relog: log out, log in, hop worlds, 3 cycles. Repeat: every other subscribed event fired 40 more times, the worst shown. "
        "Dependency: each one reloaded 3 times under the plugin, old copies of it kept and heap a cycle. "
        "Network: real requests through netd (live, shared between players within 5 minutes, or held writes).",
        "",
        "| plugin | churn, worst a cycle | relog a cycle | repeat, worst a fire | dependency reloads | network |",
        "| --- | --- | --- | --- | --- | --- |"]
out += ["| " + " | ".join(r) + " |" for r in worlds]
out.append("")
for slug, notes in worldNotes:
    out.append("**%s**" % slug)
    out += ["- " + n for n in notes]
    out.append("")
out += ["## Details", ""]
for slug, notes in details:
    out.append("### " + slug)
    out += ["- " + n for n in notes]
    out.append("")
open(os.path.join(DIR, "leaks.md"), "w", encoding="utf-8").write("\n".join(out))
print("\n".join(out))
