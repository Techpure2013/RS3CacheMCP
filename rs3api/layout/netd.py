"""The sims' shared network: many simulated players, one polite client to the outside.

Each sim posts its plugin's request here with X-Sim-* headers. GETs go out for real;
the same GET from any player within SHARE_S is sent once and shared, with the latency
it really took. Writes never leave: they are checked, saved and answered as asked.

usage: python netd.py [port]   (the sims start it themselves)
reply: the upstream header block, then the body; X-Sim-* headers carry the rest
"""
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 47640
SHARE_S = float(os.environ.get("RS3_NET_SHARE_S", "30"))
PARALLEL = int(os.environ.get("RS3_NET_PARALLEL", "6"))
HOST_GAP_S = float(os.environ.get("RS3_NET_HOST_GAP_S", "0.1"))
IDLE_S = float(os.environ.get("RS3_NET_IDLE_S", "600"))
TIMEOUT_S = 30
HERE = os.path.dirname(os.path.abspath(__file__))
LOGDIR = os.environ.get("RS3_NET_LOG") or os.path.join(HERE, "..", "..", "data", "net")
os.makedirs(os.path.join(LOGDIR, "writes"), exist_ok=True)

slots = threading.Semaphore(PARALLEL)
lock = threading.Lock()
# url -> {"at", "result"} for finished GETs; url -> Event for ones in flight
shared, flying, host_last = {}, {}, {}
last_request = [time.time()]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # [inferred] the client does not follow redirects
    def redirect_request(self, *args, **kw):
        return None


opener = urllib.request.build_opener(NoRedirect)


def log(entry):
    entry["t"] = round(time.time(), 3)
    with lock, open(os.path.join(LOGDIR, "requests.jsonl"), "a", encoding="utf-8") as f:
        f.write(json.dumps(entry) + "\n")


def polite(host):
    """Waits out the gap since this host's last request."""
    while True:
        with lock:
            wait = host_last.get(host, 0) + HOST_GAP_S - time.time()
            if wait <= 0:
                host_last[host] = time.time()
                return
        time.sleep(wait)


def fetch(url, headers):
    host = urllib.request.urlparse(url).hostname or ""
    with slots:
        polite(host)
        sent = dict(h.split(": ", 1) for h in headers if ": " in h)
        # the game's default headers
        named = {k.lower() for k in sent}
        for k, v in client_defaults().items():
            if k.lower() not in named:
                sent[k] = v
        if not any(k.lower() == "user-agent" for k in sent):
            sent["User-Agent"] = "rs3-plugin-sim/1.0 (local test harness)"
        # a sim plugin's echo, not the game's
        if host in ("127.0.0.1", "localhost"):
            sent["X-Sim-Fetch"] = "1"
        req = urllib.request.Request(url, headers=sent)
        start = time.perf_counter()
        try:
            with opener.open(req, timeout=TIMEOUT_S) as resp:
                first = time.perf_counter()
                body = resp.read()
                code, head = resp.status, resp.headers.as_string()
            error, timed_out = "", False
        except urllib.error.HTTPError as e:
            first = time.perf_counter()
            body, code, head, error, timed_out = e.read() or b"", e.code, e.headers.as_string(), "", False
        except Exception as e:  # network trouble of any kind
            first = time.perf_counter()
            body, code, head = b"", 0, ""
            error, timed_out = str(e), "timed out" in str(e).lower()
        ms = (time.perf_counter() - start) * 1000
    return {"code": code, "head": head.encode(), "body": body, "ms": ms,
            "first_ms": (first - start) * 1000, "error": error, "timed_out": timed_out}


def get(url, headers):
    """A real GET, sent once per SHARE_S across every player."""
    with lock:
        hit = shared.get(url)
        if hit and time.time() - hit["at"] < SHARE_S:
            return hit["result"], "shared"
        waiting = flying.get(url)
        if waiting is None:
            flying[url] = threading.Event()
    if waiting is not None:
        waiting.wait(TIMEOUT_S + 5)
        with lock:
            hit = shared.get(url)
        if hit:
            return hit["result"], "shared"
        return fetch(url, headers), "live"
    try:
        result = fetch(url, headers)
        with lock:
            if not result["error"]:
                shared[url] = {"at": time.time(), "result": result}
        return result, "live"
    finally:
        with lock:
            flying.pop(url).set()


# write checks by host: (body, player) -> list of problems
def check_wikisync(body, player):
    problems = []
    try:
        sub = json.loads(body)
    except ValueError as e:
        return ["not JSON: %s" % e]
    for key, kind in (("username", str), ("profile", str), ("data", dict)):
        if not isinstance(sub.get(key), kind):
            problems.append("%s missing or not %s" % (key, kind.__name__))
    manifest = shared.get("https://sync.runescape.wiki/runescape/manifest")
    data = sub.get("data") if isinstance(sub.get("data"), dict) else {}
    if manifest:
        try:
            m = json.loads(manifest["result"]["body"])
            for part, ids in (("varp", m.get("varps", [])), ("varbit", m.get("varbits", []))):
                wanted = {str(i) for i in ids}
                extra = [k for k in (data.get(part) or {}) if k not in wanted]
                if extra:
                    problems.append("%s ids the manifest does not ask for: %s" % (part, ", ".join(extra[:10])))
        except (ValueError, KeyError) as e:
            problems.append("manifest unreadable: %s" % e)
    else:
        problems.append("no manifest fetched yet to check against")
    for part, values in data.items():
        if isinstance(values, dict):
            bad = [k for k, v in values.items() if not isinstance(v, (int, float))]
            if bad:
                problems.append("%s values that are not numbers: %s" % (part, ", ".join(bad[:10])))
    return problems


CHECKS = {"sync.runescape.wiki": check_wikisync}


def write(method, url, headers, body, player, plugin, reply):
    """A write, kept here: checked, saved, answered."""
    host = urllib.request.urlparse(url).hostname or ""
    problems = CHECKS[host](body, player) if host in CHECKS else ["no checker for %s" % host]
    stamp = "%d-%s-%s" % (time.time() * 1000, player, plugin)
    with open(os.path.join(LOGDIR, "writes", stamp + ".json"), "w", encoding="utf-8") as f:
        json.dump({"player": player, "plugin": plugin, "method": method, "url": url, "headers": headers,
                   "body": body.decode("utf-8", "replace"), "problems": problems}, f, indent=1)
    # the reply the sim asked for: ok, error, timeout
    if reply == "timeout":
        return {"code": 0, "head": b"", "body": b"", "ms": TIMEOUT_S * 1000, "first_ms": 0,
                "error": "timed out", "timed_out": True}, problems
    code = 500 if reply == "error" else 200
    return {"code": code, "head": b"HTTP/1.1 %d\r\n\r\n" % code, "body": b"", "ms": 250.0, "first_ms": 250.0,
            "error": "", "timed_out": False}, problems


CLIENT_HEADERS = os.path.join(LOGDIR, "client-headers.json")
SKIP_ECHOED = {"host", "content-length", "connection"}


def client_defaults():
    """Headers the game client sent to /echo, once a probe has called it."""
    try:
        with open(CLIENT_HEADERS, encoding="utf-8") as f:
            seen = json.load(f)["headers"]
    except (OSError, ValueError, KeyError):
        return {}
    return {k: v for k, v in seen if k.lower() not in SKIP_ECHOED and k.lower() != "accept-encoding"}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        """The game client's own request, recorded as sent."""
        last_request[0] = time.time()
        if not self.path.startswith("/echo"):
            self.send_response(404)
            self.end_headers()
            return
        seen = {"line": self.requestline, "headers": list(self.headers.items()), "at": time.time()}
        if not self.headers.get("X-Sim-Fetch"):
            with lock, open(CLIENT_HEADERS, "w", encoding="utf-8") as f:
                json.dump(seen, f, indent=1)
        out = json.dumps(seen).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def record(self):
        """Game events gc-probe recorded, one JSON object a line, kept by day."""
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        now = time.time()
        kept = 0
        os.makedirs(os.path.join(LOGDIR, "recorded"), exist_ok=True)
        path = os.path.join(LOGDIR, "recorded", time.strftime("%Y-%m-%d", time.localtime(now)) + ".jsonl")
        with lock, open(path, "a", encoding="utf-8") as f:
            for line in body.splitlines():
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                rec["at"] = round(now, 3)
                f.write(json.dumps(rec) + "\n")
                kept += 1
        out = json.dumps({"kept": kept}).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def do_POST(self):
        last_request[0] = time.time()
        if self.path.startswith("/record"):
            return self.record()
        h = self.headers
        player, plugin = h.get("X-Sim-Player", "?"), h.get("X-Sim-Plugin", "?")
        method, url = h.get("X-Sim-Method", "GET"), h.get("X-Sim-Url", "")
        headers = [v for k, v in h.items() if k.lower().startswith("x-sim-header")]
        body = self.rfile.read(int(h.get("Content-Length") or 0))
        problems = None
        if method == "GET":
            result, source = get(url, headers)
        else:
            result, problems = write(method, url, headers, body, player, plugin, h.get("X-Sim-Write-Reply", "ok"))
            source = "held write"
        log({"player": player, "plugin": plugin, "method": method, "url": url, "code": result["code"],
             "ms": round(result["ms"], 1), "bytes": len(result["body"]), "source": source,
             "error": result["error"], "problems": problems})
        out = result["head"] + result["body"]
        self.send_response(200)
        self.send_header("X-Sim-Code", str(result["code"]))
        self.send_header("X-Sim-Ms", "%.1f" % result["ms"])
        self.send_header("X-Sim-First-Ms", "%.1f" % result["first_ms"])
        self.send_header("X-Sim-Source", source)
        self.send_header("X-Sim-Timed-Out", "1" if result["timed_out"] else "0")
        self.send_header("X-Sim-Error", result["error"].replace("\n", " ")[:300])
        self.send_header("X-Sim-Head-Bytes", str(len(result["head"])))
        if problems:
            self.send_header("X-Sim-Problems", " | ".join(problems)[:1000])
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


def idle_exit(server):
    while True:
        time.sleep(30)
        if time.time() - last_request[0] > IDLE_S:
            server.shutdown()
            return


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    threading.Thread(target=idle_exit, args=(server,), daemon=True).start()
    server.serve_forever()
