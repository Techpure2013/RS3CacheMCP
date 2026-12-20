"""Watch a plugin in the sim: its window drawn live with the game's sprites and fonts.

    python rs3api/layout/liveview.py <plugin dir> [--deps <dir>] [--reloads 2] [--port 8797]
    python rs3api/layout/liveview.py --attach <live dir> [--port 8797]

Starts plugin_sim.lua with RS3_SIM_LIVE pointed at data/client/live/<plugin>, then serves
http://localhost:<port>/. --attach only serves a live dir another run writes to, such as a
plugin_report.py run started with RS3_SIM_LIVE set. Pause and the pace per click go back to
the sim through control.json.
"""

import argparse
import html
import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent))
sys.path.insert(0, str(HERE))
import wikiicons  # noqa: E402
from limits import LUA  # noqa: E402
from rs3api import designpage, fonts, stylesheets  # noqa: E402
from rs3mcp.common import ROOT  # noqa: E402

# kinds that put something on screen
DRAWS = {"Sprite", "Text", "Rectangle", "InputField", "ComboField", "Button", "Check", "Slider", "List"}
SCREEN = (2520, 1657)
# kinds the renderer clips, as designpage does
CLIPS = {"Layer", "Canvas", "Panel"}


class Sim:
    """The sim process and the live dir it writes to."""

    def __init__(self, live, cmd=None, env=None):
        self.live, self.cmd, self.env = live, cmd, env
        self.proc = None
        self.lock = threading.Lock()
        self.sprites = designpage.Sprites()
        self.glyphs = designpage.Glyphs(self.sprites)
        self.cache = (None, None)

    def start(self):
        if self.cmd is None:
            return
        if self.proc and self.proc.poll() is None:
            self.proc.kill()
        for name in ("frame.json", "frame.tmp"):
            try:
                os.remove(self.live / name)
            except OSError:
                pass
        out = open(self.live / "sim-stdout.txt", "w", encoding="utf-8")
        err = open(self.live / "sim-stderr.txt", "w", encoding="utf-8")
        self.proc = subprocess.Popen(self.cmd, cwd=HERE, env=self.env, stdout=out, stderr=err)

    def state(self):
        if self.cmd is None:
            return "attached"
        if self.proc is None:
            return "not started"
        code = self.proc.poll()
        return "running" if code is None else ("finished" if code == 0 else "stopped, exit %d" % code)

    def phases(self):
        try:
            lines = (self.live / "sim-stderr.txt").read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            return []
        return [ln for ln in lines if ln.strip()][-8:]

    def frame(self):
        try:
            raw = (self.live / "frame.json").read_text(encoding="utf-8")
            f = json.loads(raw)
        except (OSError, ValueError):
            return self.cache[1]
        with self.lock:
            # redraw when icons land
            key = (f.get("seq"), ICONS.done if ICONS else 0)
            if self.cache[0] == key:
                return self.cache[1]
            out = self.render(f)
            self.cache = (key, out)
            return out

    def render(self, f):
        roots = f.get("roots") or []
        for r in roots:
            tidy(r)
        hosts = [h for h in f.get("hosts") or [] if h["w"] > 0 and h["h"] > 0]
        views = {
            "screen": self.view([r for r in roots if not r.get("panel")], []),
            "panel": self.view([r for r in roots if r.get("panel")], hosts),
        }
        keep = {k: v for k, v in f.items() if k not in ("roots", "hosts")}
        keep.update(views=views, css=self.glyphs.css())
        return keep

    def view(self, roots, hosts):
        """One crop: its parts drawn, and the box round what they draw."""
        boxes = [(h["x"], h["y"], h["x"] + h["w"], h["y"] + h["h"]) for h in hosts]
        for r in roots:
            drawn(r, 0, 0, boxes)
        if not boxes:
            return {"html": "", "box": [0, 0, 0, 0]}
        box = [max(0, min(b[0] for b in boxes) - 12), max(0, min(b[1] for b in boxes) - 12),
               min(SCREEN[0], max(b[2] for b in boxes) + 12), min(SCREEN[1], max(b[3] for b in boxes) + 12)]
        frames = "".join('<div class="host" style="left:%dpx;top:%dpx;width:%dpx;height:%dpx"></div>'
                         % (h["x"], h["y"], h["w"], h["h"]) for h in hosts)
        inner = "".join(designpage._node(r, self.sprites, self.glyphs) for r in roots)
        return {"html": frames + inner, "box": box}


def tidy(n):
    """Lua's empty tables come as lists and its nils as missing keys."""
    if not isinstance(n.get("props"), dict):
        n["props"] = {}
    n.setdefault("kind", "?")
    # one line where the cache widths fit
    p = n["props"]
    text = p.get("content")
    if n["kind"] == "Text" and isinstance(text, str) and text and "<br>" not in text.lower():
        if isinstance(p.get("font"), int) and fonts.width(p["font"], text) <= n.get("w", 0):
            p["maxLines"] = 1
    n["kids"] = n.get("kids") or []
    oid = p.get("associatedObjectID")
    if ICONS is not None and isinstance(oid, int) and oid > 0:
        ICONS.want(oid, p.get("associatedObjectQuantity") or 1)
    if n["kind"] == "Line":
        # a line as a 1px fill
        n["kind"], n["h"] = "Rectangle", max(n.get("h") or 0, 1)
        p["fill"] = True
    elif n["kind"] == "Button":
        native_button(n, p)
    for k in n["kids"]:
        tidy(k)


def native_button(n, p):
    """A ui.Button as its stylesheet draws it: a sliced frame, the label centred and clipped."""
    sheet = stylesheets.named(p["stylesheetID"]) if isinstance(p.get("stylesheetID"), int) else {}
    ops = n.get("ops") or []
    if "sprite" in sheet:
        ops.append({"op": "nine", "sprite": sheet["sprite"], "state": 4 if p.get("isToggled") else 0,
                    "sx": sheet.get("sliceX", 0), "sy": sheet.get("sliceY", 0), "w": n["w"], "h": n["h"]})
    label = p.get("label") or p.get("content")
    if isinstance(label, str) and label:
        font = p.get("textFont") if isinstance(p.get("textFont"), int) else sheet.get("font", 26)
        colour = p.get("textRgba") if isinstance(p.get("textRgba"), int) else (sheet.get("textColour", 0xFFFFFF) << 8) | 0xFF
        ops.append({"op": "label", "text": label, "font": font, "colour": colour, "w": n["w"], "h": n["h"],
                    "shadow": sheet.get("textShadow", 1) == 1})
    n["ops"] = ops
    # clipped like a layer
    n["kind"] = "Canvas"


_OP = designpage._op
_FRAMES = {}


def op(o, sprites, glyphs):
    """designpage's ops, plus a sliced stylesheet frame and a centred label."""
    if o.get("op") == "nine":
        key = (o["sprite"], o["state"])
        if key not in _FRAMES:
            png = stylesheets.frame(o["sprite"], o["state"])
            _FRAMES[key] = designpage._uri("image/png", png) if png else None
        uri = _FRAMES[key]
        if not uri:
            return ""
        sx, sy = o["sx"], o["sy"]
        return ('<div class="n" style="left:0;top:0;width:%dpx;height:%dpx;box-sizing:border-box;'
                'border-style:solid;border-width:%dpx %dpx;border-image:url(%s) %d %d fill stretch"></div>'
                % (o["w"], o["h"], sy, sx, uri, sy, sx))
    if o.get("op") == "label":
        shadow = "text-shadow:1px 1px 0 #000;" if o["shadow"] else ""
        return ('<div class="n t" style="left:0;top:0;width:%dpx;height:%dpx;%s;color:%s;%sjustify-content:center;'
                'align-items:center;text-align:center;white-space:nowrap;overflow:hidden"><span>%s</span></div>'
                % (o["w"], o["h"], designpage._font_css(o["font"]), designpage._rgba(o["colour"]), shadow,
                   html.escape(o["text"])))
    return _OP(o, sprites, glyphs)


designpage._op = op

_FONT_CSS = designpage._font_css
_RATIOS = {}
SAMPLE = "The quick brown fox jumps over the lazy dog 0123456789 Quest Helper"


def font_css(font_id):
    """A vector font sized so text takes the room the client gives it."""
    css = _FONT_CSS(font_id)
    f = fonts.face(font_id) if isinstance(font_id, int) else None
    if f is None or f[0] != "vector":
        return css
    if font_id not in _RATIOS:
        drawn_w = fonts.width(font_id, SAMPLE, "unhinted")
        _RATIOS[font_id] = fonts.width(font_id, SAMPLE, "client") / drawn_w if drawn_w else 1
    return css.replace("font-size:%dpx" % f[2], "font-size:%.2fpx" % (f[2] * _RATIOS[font_id]))


designpage._font_css = font_css

_OBJECT = designpage._object
_NAMES = {}


def obj_name(oid):
    """An item's name, off the cache."""
    if oid not in _NAMES:
        import sqlite3
        from rs3mcp.common import DB
        c = sqlite3.connect("file:" + DB + "?mode=ro", uri=True)
        row = c.execute("select coalesce(display, name) from config where type = 'items' and id = ?", (oid,)).fetchone()
        c.close()
        _NAMES[oid] = row[0] if row else None
    return _NAMES[oid]


def item_row(oid):
    """An item's cache row, or {}."""
    import sqlite3
    from rs3mcp.common import DB
    c = sqlite3.connect("file:" + DB + "?mode=ro", uri=True)
    row = c.execute("select data from config where type = 'items' and id = ?", (oid,)).fetchone()
    c.close()
    return json.loads(row[0]) if row and row[0] else {}


class Icons:
    """Item icons off the wiki under wikiicons' rules: one a second, none twice, a 429 stops it."""

    def __init__(self):
        self.queue, self.tried, self.done = [], set(), 0
        self.stopped = False
        self.lock = threading.Condition()
        threading.Thread(target=self.run, daemon=True).start()

    def want(self, oid, qty):
        """Make the item drawable, and queue its picture when it is not on disk."""
        if oid not in designpage.OBJECTS:
            row = item_row(oid)
            note = row.get("noteTemplate") is not None and row.get("noteLink") is not None
            stacks = [s["count"] for s in (row.get("stack%d" % i) for i in range(1, 10)) if s]
            designpage.OBJECTS[oid] = {"stackable": row.get("stackable"), "note": note,
                                       "noteOf": row.get("noteLink") if note else None,
                                       "stacks": stacks, "dir": wikiicons.OUT}
        obj = designpage.OBJECTS[oid]
        if obj["note"]:
            base = obj["noteOf"]
            file, name = "%d.png" % base, obj_name(base)
        else:
            file = wikiicons.icon_file(oid, obj["stacks"], qty)
            n = wikiicons.picture(obj["stacks"], qty)
            name = obj_name(oid) if n is None else "%s %d" % (obj_name(oid), n)
        if not name or file in self.tried or os.path.exists(os.path.join(wikiicons.OUT, file)):
            return
        with self.lock:
            self.tried.add(file)
            self.queue.append((file, name))
            self.lock.notify()

    def run(self):
        os.makedirs(wikiicons.OUT, exist_ok=True)
        while not self.stopped:
            with self.lock:
                while not self.queue:
                    self.lock.wait()
                file, name = self.queue.pop(0)
            path = os.path.join(wikiicons.OUT, file)
            code = wikiicons.fetch(name, path)
            if code != "200" and os.path.exists(path):
                os.remove(path)
            if code == "429":
                print("429 from the wiki, icon fetching stopped", flush=True)
                self.stopped = True
            elif code == "200":
                self.done += 1
            time.sleep(1)


ICONS = None


def named_object(p, glyphs):
    """No icon on hand yet: an empty slot named on hover, not a bare id."""
    cls, body = _OBJECT(p, glyphs)
    if cls == " obj":
        name = obj_name(p["associatedObjectID"]) or "item %d" % p["associatedObjectID"]
        body = '<i title="%s"></i>' % html.escape(name)
    return cls, body


designpage._object = named_object


def drawn(n, px, py, boxes, sx=0, sy=0, clip=(0, 0) + SCREEN):
    """Screen boxes of the parts that draw something, cut to what clips them."""
    x, y = px + n["x"] - sx, py + n["y"] - sy
    box = (max(x, clip[0]), max(y, clip[1]), min(x + n["w"], clip[2]), min(y + n["h"], clip[3]))
    if box[2] <= box[0] or box[3] <= box[1]:
        return
    if n["kind"] in DRAWS or n.get("ops"):
        if not (n["w"] >= SCREEN[0] and n["h"] >= SCREEN[1]):
            boxes.append(box)
    inner = box if n["kind"] in CLIPS else clip
    for k in n.get("kids") or []:
        drawn(k, x, y, boxes, n.get("sx") or 0, n.get("sy") or 0, inner)


def page(sim, title):
    css = designpage.TEMPLATE.split("<style>", 1)[1].split("</style>", 1)[0].replace(
        "{{fonts}}", designpage._font_faces())
    return PAGE.replace("{{kit}}", css).replace("{{title}}", html.escape(title))


def serve(sim, port, title):
    body = page(sim, title).encode("utf-8")

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def send(self, code, data, kind="application/json"):
            self.send_response(code)
            self.send_header("Content-Type", kind + "; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path == "/":
                return self.send(200, body, "text/html")
            if self.path.startswith("/frame"):
                f = sim.frame() or {}
                f = dict(f, state=sim.state(), phases=sim.phases())
                return self.send(200, json.dumps(f).encode("utf-8"))
            self.send(404, b"{}")

        def do_POST(self):
            n = int(self.headers.get("Content-Length") or 0)
            data = json.loads(self.rfile.read(n) or b"{}")
            if self.path == "/control":
                pace = max(0, min(5000, int(data.get("pace", 250))))
                paused = bool(data.get("paused"))
                (sim.live / "control.json").write_text(json.dumps({"pace": pace, "paused": paused}), encoding="utf-8")
                return self.send(200, b"{}")
            if self.path == "/restart":
                sim.start()
                return self.send(200, b"{}")
            self.send(404, b"{}")

    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print("live view on http://localhost:%d/" % port, flush=True)
    server.serve_forever()


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("plugin", nargs="?")
    ap.add_argument("--deps")
    ap.add_argument("--reloads", default="2")
    ap.add_argument("--port", type=int, default=8797)
    ap.add_argument("--attach")
    ap.add_argument("--pace", type=int, default=250)
    a = ap.parse_args(argv)
    if a.attach:
        live = Path(a.attach)
        sim = Sim(live)
        title = live.name
    elif a.plugin:
        plugin = a.plugin.replace("\\", "/").rstrip("/") + "/"
        name = plugin.rstrip("/").split("/")[-1]
        live = Path(ROOT) / "client" / "live" / name
        env = dict(os.environ, RS3_SIM_LIVE=str(live), RS3_SIM_PLAYER="live-" + name)
        if a.deps:
            env["RS3_DEV_PLUGINS"] = a.deps
        sim = Sim(live, [LUA, "plugin_sim.lua", plugin, a.reloads, "2"], env)
        title = name
    else:
        ap.error("a plugin dir or --attach")
    global ICONS
    ICONS = Icons()
    live.mkdir(parents=True, exist_ok=True)
    (live / "control.json").write_text(json.dumps({"pace": a.pace, "paused": False}), encoding="utf-8")
    sim.start()
    serve(sim, a.port, title)


PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>{{title}} live</title>
<style>
{{kit}}
</style>
<style id="glyphs"></style>
<style>
body{display:grid;grid-template-columns:1fr 320px;height:100vh;overflow:hidden}
#views{overflow:auto;min-height:0;background:#0d0c0b}
.view{position:relative;overflow:hidden;background:#0d0c0b;min-height:120px;border-bottom:1px solid var(--line)}
.label{position:absolute;left:10px;top:8px;z-index:2;font:600 12px/1 rs2,sans-serif;color:var(--muted);text-transform:uppercase;letter-spacing:.08em}
.empty{position:absolute;inset:0;display:grid;place-items:center;color:var(--muted);font-size:13px}
.stage{position:absolute;left:0;top:0;transform-origin:0 0}
.host{position:absolute;outline:1px dashed #5a4f3f}
.target{position:absolute;outline:2px solid var(--gold);box-shadow:0 0 0 4px #f0bd7933;pointer-events:none}
.target.hit{animation:hit .5s ease-out}
@keyframes hit{from{box-shadow:0 0 0 14px #f0bd7988}to{box-shadow:0 0 0 4px #f0bd7933}}
.cursor{position:absolute;width:18px;height:24px;pointer-events:none;filter:drop-shadow(1px 1px 1px #000)}
aside{border-left:1px solid var(--line);background:var(--panel);padding:16px;overflow-y:auto;display:grid;gap:14px;align-content:start}
aside h1{font:600 18px/1.2 rs4,serif;color:var(--gold);margin:0}
.state{font-size:12px;color:var(--muted)}
dl{display:grid;grid-template-columns:auto 1fr;gap:3px 12px;margin:0;font-size:13px}
dt{color:var(--muted)}dd{margin:0;font-variant-numeric:tabular-nums}
.box{border-top:1px solid var(--line);padding-top:10px}
.box h2{font:600 13px/1.2 rs2,sans-serif;color:var(--muted);margin:0 0 6px;text-transform:uppercase;letter-spacing:.06em}
ol{margin:0;padding-left:18px;font-size:12px;display:grid;gap:2px}
ol li:first-child{color:var(--gold)}
.err{font:11px/1.35 ui-monospace,Consolas,monospace;color:var(--diff);word-break:break-word;margin:0 0 4px}
pre{font:11px/1.35 ui-monospace,Consolas,monospace;color:var(--muted);white-space:pre-wrap;margin:0}
.row{display:flex;gap:8px;align-items:center;margin:0}
button{background:#2a2520;color:var(--ink);border:1px solid var(--line);border-radius:4px;padding:6px 12px;font:13px rs2,sans-serif;cursor:pointer}
button:hover,button:focus-visible{border-color:var(--gold);outline:none}
input[type=range]{flex:1;accent-color:var(--gold)}
</style></head><body>
<div id="views">
<div class="view" id="screen"><div class="label">On screen</div><div class="empty">Waiting for the sim</div><div class="stage"></div></div>
<div class="view" id="panel"><div class="label">Panel</div><div class="empty">Waiting for the sim</div><div class="stage"></div></div>
</div>
<aside>
<div><h1>{{title}}</h1><div class="state" id="state"></div></div>
<dl>
<dt>Phase</dt><dd id="phase"></dd>
<dt>Event</dt><dd id="event"></dd>
<dt>Simulated</dt><dd id="sim"></dd>
<dt>Clicks</dt><dd id="clicks"></dd>
<dt>Lua heap</dt><dd id="heap"></dd>
<dt>Live parts</dt><dd id="parts"></dd>
<dt>Kept callbacks</dt><dd id="kept"></dd>
<dt>Errors</dt><dd id="errors"></dd>
</dl>
<div class="box"><h2>Controls</h2>
<div class="row"><button id="pause">Pause</button><button id="restart">Run again</button></div>
<div class="row" style="margin-top:8px"><span class="state">Hold per click</span><input id="pace" type="range" min="0" max="1500" step="50"><span id="paceLabel" class="state"></span></div>
</div>
<div class="box"><h2>Clicked</h2><ol id="log"></ol></div>
<div class="box"><h2>Last errors</h2><div id="errs"></div></div>
<div class="box"><h2>Sim output</h2><pre id="phases"></pre></div>
</aside>
<script>
const $ = id => document.getElementById(id);
let seq = -1, paused = false, lastAction = null, pace = null;
const CURSOR = '<svg viewBox="0 0 18 24" width="18" height="24"><path d="M1 1v19l5-5 4 8 3-1.5-4-8h7z" fill="#fff" stroke="#000" stroke-width="1.2"/></svg>';
const inside = (b, x, y) => x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3];
function draw(name, v, f, hit) {
  const view = $(name), stage = view.querySelector(".stage"), empty = view.querySelector(".empty");
  const box = v.box, w = box[2] - box[0], h = box[3] - box[1];
  const has = w > 0 && h > 0;
  empty.style.display = has ? "none" : "grid";
  empty.textContent = has ? "" : (name === "panel" ? "No plugin panel open" : "Nothing of the plugin's on screen right now");
  if (!has) { stage.innerHTML = ""; view.style.height = "120px"; return; }
  let extra = "";
  const t = f.target;
  if (t && inside(box, t.x + t.w / 2, t.y + t.h / 2))
    extra += `<div id="target-${name}" class="target${hit ? " hit" : ""}" style="left:${t.x}px;top:${t.y}px;width:${t.w}px;height:${t.h}px"></div>`;
  if (f.cursor && f.cursor.x >= 0 && inside(box, f.cursor.x, f.cursor.y))
    extra += `<div class="cursor" style="left:${f.cursor.x}px;top:${f.cursor.y}px">${CURSOR}</div>`;
  stage.innerHTML = `<div class="screen" style="position:absolute;left:0;top:0">${v.html}</div>` + extra;
  // whole steps when it fits, so pixels stay crisp
  const room = view.clientWidth - 16;
  const k = w > room ? room / w : Math.min(2, Math.floor(room / w));
  view.style.height = (h * k + 32) + "px";
  stage.style.transform = `translate(8px,28px) scale(${k}) translate(${-box[0]}px,${-box[1]}px)`;
  stage.style.width = box[2] + "px";
  stage.style.height = box[3] + "px";
}
function control() {
  fetch("/control", {method: "POST", body: JSON.stringify({pace: +$("pace").value, paused})});
}
$("pause").onclick = () => { paused = !paused; $("pause").textContent = paused ? "Resume" : "Pause"; control(); };
$("pace").oninput = () => { $("paceLabel").textContent = $("pace").value + " ms"; control(); };
$("restart").onclick = () => { seq = -1; fetch("/restart", {method: "POST", body: "{}"}); };
async function poll() {
  try {
    const f = await (await fetch("/frame")).json();
    $("state").textContent = "Sim " + f.state;
    $("phases").textContent = (f.phases || []).join("\\n");
    if (f.seq !== undefined && f.seq !== seq) {
      seq = f.seq;
      if (pace === null) { pace = f.pace; $("pace").value = pace; $("paceLabel").textContent = pace + " ms"; paused = f.paused; $("pause").textContent = paused ? "Resume" : "Pause"; }
      $("glyphs").textContent = f.css || "";
      const hit = f.action && f.clicks !== lastAction;
      if (hit) lastAction = f.clicks;
      const views = f.views || {};
      draw("screen", views.screen || {box: [0, 0, 0, 0]}, f, hit);
      draw("panel", views.panel || {box: [0, 0, 0, 0]}, f, hit);
      $("phase").textContent = f.phase || "";
      $("event").textContent = f.event || "";
      $("sim").textContent = (f.simS || 0).toFixed(1) + " s";
      $("clicks").textContent = f.clicks;
      $("heap").textContent = (f.heapMB || 0).toFixed(1) + " MB";
      $("parts").textContent = f.parts;
      $("kept").textContent = f.kept;
      $("errors").textContent = f.errors;
      $("log").innerHTML = (f.log || []).map(a => `<li>${a.replace(/[&<>]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;"}[c]))}</li>`).join("");
      $("errs").innerHTML = (f.lastErrors || []).slice().reverse().map(e => `<p class="err">${e.replace(/[&<>]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;"}[c]))}</p>`).join("");
    }
  } catch (e) { $("state").textContent = "Live view server gone"; }
  setTimeout(poll, 150);
}
window.onresize = () => { seq = -1; };
poll();
</script></body></html>
"""

if __name__ == "__main__":
    main(sys.argv[1:])
