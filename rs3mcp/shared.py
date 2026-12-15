"""One rs3cache server for every session on this machine.

An app starting `python rs3-mcp.py` gets a relay: it finds the shared server on a localhost port,
starts one if there is none, and passes lines both ways. The server loads the tools once for each
set of settings it meets, live and beta alike, each in a subinterpreter of its own: the tool modules
fix their data paths when imported, so two settings cannot share one copy.

The server exits ten minutes after its last session closes. A relay that finds a server older than
the code on disk replaces it, and every relay reconnects on its own, replaying the app's initialize,
so a restart costs a session nothing but a call that was running at the time.

RS3MCP_SHARED=off brings back one whole server per session, as does a Python without
_xxsubinterpreters, which 3.13 renamed.
"""

import hashlib
import importlib.util
import itertools
import json
import os
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
BASE = os.path.dirname(HERE)
IDLE = float(os.environ.get("RS3MCP_IDLE") or 600)
# relay wait for a new server, seconds
WAIT = 30
REPLAY = "rs3-replay"
# env that changes what the tools answer
KEYED = ("RS3", "QUESTDEV")
# env that shapes the server instead
SERVER = ("RS3MCP_IDLE", "RS3MCP_SHARED")
NT = os.name == "nt"


def wanted():
    if (os.environ.get("RS3MCP_SHARED") or "").lower() in ("off", "0", "no", "false"):
        return False
    return importlib.util.find_spec("_xxsubinterpreters") is not None


def port(script):
    """One port per script and idle time."""
    key = json.dumps([os.path.normcase(os.path.abspath(script)), os.environ.get("RS3MCP_IDLE") or ""])
    return 47000 + int(hashlib.sha1(key.encode()).hexdigest(), 16) % 1000


def settings():
    """The env that picks this session's world inside the server."""
    return {k: v for k, v in os.environ.items() if k.upper().startswith(KEYED) and k.upper() not in SERVER}


def stamp():
    """Newest code file the server loads."""
    newest = os.path.getmtime(os.path.join(BASE, "rs3-mcp.py"))
    for d in os.listdir(BASE):
        if not (d.startswith("rs3") and os.path.isdir(os.path.join(BASE, d))):
            continue
        for root, dirs, files in os.walk(os.path.join(BASE, d)):
            dirs[:] = [x for x in dirs if x not in ("__pycache__", "test", "data")]
            for f in files:
                if f.endswith(".py"):
                    newest = max(newest, os.path.getmtime(os.path.join(root, f)))
    return newest


def log_path(p):
    folder = os.environ.get("RS3MCP_DATA") or os.path.join(BASE, "data")
    return os.path.join(folder, "shared-%d.log" % p)


# launcher that starts the server and exits
LAUNCH = ("import subprocess, sys; subprocess.Popen(sys.argv[2:], creationflags=int(sys.argv[1]), "
          "stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, start_new_session=True)")


def _start(script, p):
    """The server in its own hidden console, through a launcher that exits."""
    path = log_path(p)
    small = os.path.exists(path) and os.path.getsize(path) < 1 << 20
    flags = subprocess.CREATE_NO_WINDOW | subprocess.CREATE_NEW_PROCESS_GROUP if NT else 0
    cmd = [sys.executable, "-c", LAUNCH, str(flags), sys.executable, os.path.abspath(script), "--shared"]
    with open(path, "ab" if small else "wb") as err:
        subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=err, cwd=BASE,
                         creationflags=flags)


def _connect(script, p):
    """A socket to the server, starting one when nobody answers. None if none came up."""
    end, started = time.time() + WAIT, False
    while time.time() < end:
        try:
            s = socket.create_connection(("127.0.0.1", p), timeout=2)
            s.settimeout(None)
            return s
        except OSError:
            if not started:
                _start(script, p)
                started = True
            time.sleep(0.1)
    return None


class _Link:
    """The relay's side: app on stdin and stdout, server on a socket."""

    def __init__(self, script):
        self.script, self.port = script, port(script)
        self.lock = threading.Lock()
        self.out_lock = threading.Lock()
        self.sock = self.rfile = None
        self.hello = None
        self.waiting = set()

    def open(self, replace=True):
        s = _connect(self.script, self.port)
        if s is None:
            return False
        rfile = s.makefile("rb")
        try:
            head = json.loads(rfile.readline() or b"{}")
        except (OSError, ValueError):
            head = {}
        if replace and head.get("stamp", 0) < stamp():
            s.sendall(b'{"rs3": "replace"}\n')
            # wait for the old server to hang up
            rfile.read()
            s.close()
            return self.open(replace=False)
        s.sendall(json.dumps({"rs3": "session", "cwd": os.getcwd(), "env": settings()}).encode() + b"\n")
        self.sock, self.rfile = s, rfile
        return True

    def say(self, line):
        with self.out_lock:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()

    def fail(self, key, why):
        self.say(json.dumps({"jsonrpc": "2.0", "id": json.loads(key),
                             "error": {"code": -32603, "message": why}}).encode() + b"\n")

    def reopen(self):
        """After the server went away: a new one, the app's initialize again, errors for lost calls."""
        with self.lock:
            if self.sock:
                self.sock.close()
            self.sock = self.rfile = None
            lost, self.waiting = self.waiting, set()
            if self.open() and self.hello:
                try:
                    self.sock.sendall(self.hello)
                except OSError:
                    pass
        why = "rs3cache restarted during this call, call it again" if self.sock else \
            "the shared rs3cache server did not start, see " + log_path(self.port)
        for key in lost:
            self.fail(key, why)

    def app_to_server(self):
        for line in sys.stdin.buffer:
            if not line.strip():
                continue
            try:
                req = json.loads(line)
            except ValueError:
                req = {}
            if req.get("method") == "initialize":
                self.hello = json.dumps(dict(req, id=REPLAY)).encode() + b"\n"
            with self.lock:
                if "id" in req:
                    self.waiting.add(json.dumps(req["id"]))
                try:
                    self.sock.sendall(line if line.endswith(b"\n") else line + b"\n")
                except (OSError, AttributeError):
                    pass
        # answer what was asked before stdin closed
        end = time.time() + WAIT
        while self.waiting and time.time() < end:
            time.sleep(0.05)
        os._exit(0)

    def server_to_app(self):
        while True:
            try:
                line = self.rfile.readline() if self.rfile else b""
            except OSError:
                line = b""
            if not line:
                self.reopen()
                if not self.sock:
                    time.sleep(2)
                continue
            try:
                got = json.loads(line).get("id")
            except (ValueError, AttributeError):
                got = None
            if got == REPLAY:
                continue
            with self.lock:
                self.waiting.discard(json.dumps(got))
            self.say(line)


def relay(script):
    """Serve this app through the shared server. Returns only when there is none to be had."""
    if not wanted():
        return
    link = _Link(script)
    if not link.open():
        return
    threading.Thread(target=link.app_to_server, name="app-to-server", daemon=True).start()
    link.server_to_app()


# a world's start, settings kept to itself
BOOT = """
import json, os, runpy, subprocess, sys
import _xxinterpchannels as channels
sys.stdout = sys.stderr
for k, v in json.loads(env).items():
    os.environ._data[os.environ.encodekey(k)] = os.environ.encodevalue(v)
_popen = subprocess.Popen.__init__
def _with_env(self, *args, env=None, **kw):
    _popen(self, *args, env=dict(os.environ) if env is None else env, **kw)
subprocess.Popen.__init__ = _with_env
G = runpy.run_path(script, run_name="rs3_world")
G["background"]()
SESSIONS = {}
"""
ANSWER = 'channels.send(chan, SESSIONS.setdefault(sid, G["Session"]()).answer(line) or "")'
CLOSE = "SESSIONS.pop(sid, None)"


class _World:
    """One set of settings: the tools loaded in a subinterpreter of their own."""

    def __init__(self, script, env):
        import _xxinterpchannels as channels
        import _xxsubinterpreters as interps
        self.interps, self.channels = interps, channels
        self.id = interps.create(isolated=False)
        try:
            interps.run_string(self.id, BOOT, shared={"script": script, "env": json.dumps(env)})
        except Exception:
            interps.destroy(self.id)
            raise
        self.chan = channels.create()

    def answer(self, sid, line):
        self.interps.run_string(self.id, ANSWER, shared={"sid": sid, "line": line, "chan": self.chan})
        return self.channels.recv(self.chan)

    def close(self, sid):
        self.interps.run_string(self.id, CLOSE, shared={"sid": sid})


class _Server:
    """The shared side. One worker runs every call, in the caller's world."""

    def __init__(self, script, listener):
        import concurrent.futures
        self.script, self.listener = script, listener
        self.made = stamp()
        self.pool = concurrent.futures.ThreadPoolExecutor(1, thread_name_prefix="calls")
        self.lock = threading.Lock()
        self.loading = threading.Lock()
        self.worlds = {}
        self.ids = itertools.count(1)
        self.live = 0
        self.quiet_since = time.time()

    def replace(self):
        """Take no new sessions, finish the queued calls, then exit."""
        self.listener.close()
        self.pool.submit(os._exit, 0)

    def watch(self):
        while True:
            time.sleep(min(30, IDLE))
            with self.lock:
                if not self.live and time.time() - self.quiet_since > IDLE:
                    os._exit(0)

    def world(self, env):
        """The world for these settings, loaded on first use."""
        key = json.dumps(sorted(env.items()))
        with self.loading:
            if key not in self.worlds:
                self.worlds[key] = self.pool.submit(_World, self.script, env).result()
            return self.worlds[key]

    def session(self, conn):
        rf = conn.makefile("r", encoding="utf-8", newline="\n")
        wf = conn.makefile("w", encoding="utf-8", newline="\n")

        def write(text):
            wf.write(text)
            wf.flush()

        with self.lock:
            self.live += 1
        world, sid = None, next(self.ids)
        try:
            write(json.dumps({"rs3": "server", "stamp": self.made, "pid": os.getpid()}) + "\n")
            first = json.loads(rf.readline() or "{}")
            if first.get("rs3") == "replace":
                self.replace()
                return
            cwd, env = first.get("cwd"), first.get("env") or {}
            for line in rf:
                try:
                    world = world or self.world(env)
                    out = self.pool.submit(_answer, world, sid, cwd, line).result()
                except Exception as e:
                    out = _fault(line, e)
                if out:
                    write(out)
        except (OSError, ValueError):
            pass
        finally:
            if world:
                self.pool.submit(world.close, sid)
            with self.lock:
                self.live -= 1
                self.quiet_since = time.time()
            conn.close()


def _answer(world, sid, cwd, line):
    if cwd:
        try:
            os.chdir(cwd)
        except OSError:
            pass
    return world.answer(sid, line)


def _fault(line, e):
    """An error reply for a line its world could not answer, None for a notification."""
    try:
        req = json.loads(line)
    except ValueError:
        return None
    if not isinstance(req, dict) or "id" not in req:
        return None
    return json.dumps({"jsonrpc": "2.0", "id": req["id"],
                       "error": {"code": -32603, "message": "rs3cache: %s" % e}}) + "\n"


def daemon(script):
    """The shared server's main. 0 when another server already holds the port."""
    listener = socket.socket()
    if NT:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
    try:
        listener.bind(("127.0.0.1", port(script)))
    except OSError:
        return 0
    listener.listen()
    sys.stdout = sys.stderr
    # drop the starting relay's settings
    for k in [k for k in os.environ if k.upper().startswith(KEYED) and k.upper() not in SERVER]:
        del os.environ[k]
    server = _Server(os.path.abspath(script), listener)
    threading.Thread(target=server.watch, name="idle-exit", daemon=True).start()
    while True:
        try:
            conn, _ = listener.accept()
        except OSError:
            # listener closed by replace
            threading.Event().wait()
        threading.Thread(target=server.session, args=(conn,), daemon=True).start()
