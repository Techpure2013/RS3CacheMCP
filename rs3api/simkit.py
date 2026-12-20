"""The data the plugin sim and rs3_lab_run need that no rebuild can make, kept in simkit/.

    python -m rs3api.simkit build      copy it out of data/ and scrub it, on the machine that measured it
    python -m rs3api.simkit install    copy simkit/ into data/ wherever data/ lacks it, on any clone

data/ never leaves the machine: it is the game cache decoded there. The client facts and the
interface dumps in it were measured on one player's client, and the facts carry that player's
display name and home folder in what the client said back. build swaps both for stand-ins and
refuses to finish if either is still anywhere in the kit.
"""

import gzip
import json
import os
import shutil
import sqlite3
import sys

from rs3mcp.common import ROOT

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KIT = os.path.join(REPO, "simkit")
# paths under data/, the same under simkit/
PIECES = ["client/facts.db", "client/ifaces", "client/drops", "client/quests", "api-typings", "sim-encounters",
          "names"]
# public name lists the shipped set lacks
STUBS = os.environ.get("RS3_STUBS") or os.path.join(os.path.dirname(REPO), "runescape-api-stubs")
STAND_IN_NAME = "Player"
STAND_IN_HOME = "C:\\Users\\player"


def _homes():
    """The home folder as the client and Lua wrote it: plain, json-escaped, forward slashes."""
    home = os.path.expanduser("~")
    plain = home.replace("/", "\\")
    return [(plain, STAND_IN_HOME), (plain.replace("\\", "\\\\"), STAND_IN_HOME.replace("\\", "\\\\")),
            (plain.replace("\\", "/"), STAND_IN_HOME.replace("\\", "/"))]


def _names(db):
    """Display names the facts recorded for the player."""
    names = set()
    for (detail,) in db.execute("select detail from facts where api in ('Player.GetEntity', 'PlayerList.Self')"):
        try:
            shown = (json.loads(detail).get("values") or {}).get("displayName")
        except (ValueError, AttributeError):
            continue
        if isinstance(shown, str) and shown:
            names.add(shown)
    return names


def _swaps(db):
    swaps = _homes()
    for name in _names(db):
        swaps.append((name, STAND_IN_NAME))
        swaps.append((json.dumps(name)[1:-1], STAND_IN_NAME))
    return swaps


def scrub_facts(path):
    """The player's name and home folder out of every text column, in place."""
    db = sqlite3.connect(path)
    swaps = _swaps(db)
    cols = [r[1] for r in db.execute("pragma table_info(facts)") if r[2].upper() in ("TEXT", "")]
    for old, new in swaps:
        for col in cols:
            db.execute("update facts set %s = replace(%s, ?, ?)" % (col, col), (old, new))
    db.commit()
    db.execute("vacuum")
    db.close()
    return [old for old, _ in swaps]


def _leaks(words):
    """Files under the kit that still hold one of words."""
    found = []
    for base, _, files in os.walk(KIT):
        for f in files:
            with open(os.path.join(base, f), "rb") as fh:
                data = fh.read()
            for w in words:
                if w.encode("utf-8") in data:
                    found.append((os.path.relpath(os.path.join(base, f), KIT), w))
    return found


def _names_from_stubs():
    """runescape-api-stubs' lists for the types rs3mcp/names lacks: Component, Sound and others.
    Without Component a plugin can't find the interface it hangs its window on."""
    src = os.path.join(STUBS, "csvs")
    if not os.path.isdir(src):
        print("missing on this machine: %s" % src)
        return
    shipped = {f.split(" (")[0].replace(".csv", "") for f in os.listdir(os.path.join(REPO, "rs3mcp", "names"))}
    out = os.path.join(KIT, "names")
    os.makedirs(out, exist_ok=True)
    for f in sorted(os.listdir(src)):
        if f.endswith(".csv") and "Vars - " + f[:-4] not in shipped:
            # Component and Model are 5 MB each
            with open(os.path.join(src, f), "rb") as fh, gzip.open(os.path.join(out, "Vars - " + f + ".gz"), "wb") as gz:
                shutil.copyfileobj(fh, gz)


def build():
    with sqlite3.connect(os.path.join(ROOT, "client", "facts.db")) as live:
        words = [old for old, _ in _swaps(live)]
    words.append(os.path.basename(os.path.expanduser("~")) + "\\")
    if os.path.isdir(KIT):
        shutil.rmtree(KIT)
    for piece in PIECES:
        src, dst = os.path.join(ROOT, piece), os.path.join(KIT, piece)
        if piece == "names":
            continue
        if not os.path.exists(src):
            print("missing on this machine: data/%s" % piece)
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.isdir(src):
            shutil.copytree(src, dst)
        else:
            shutil.copy2(src, dst)
    _names_from_stubs()
    facts = os.path.join(KIT, "client", "facts.db")
    if os.path.exists(facts):
        scrub_facts(facts)
    leaks = _leaks(words)
    if leaks:
        shutil.rmtree(KIT)
        raise SystemExit("not built, still in the kit: %s" % ", ".join("%s (%r)" % l for l in leaks[:5]))
    print("simkit built: %s" % ", ".join(p for p in PIECES if os.path.exists(os.path.join(KIT, p))))


def _gunzip(folder):
    """Each .gz under folder unpacked beside itself, the .gz removed."""
    if not os.path.isdir(folder):
        return
    for f in os.listdir(folder):
        if f.endswith(".gz"):
            path = os.path.join(folder, f)
            with gzip.open(path, "rb") as gz, open(path[:-3], "wb") as fh:
                shutil.copyfileobj(gz, fh)
            os.remove(path)


def install(say=print):
    """Copy what data/ lacks out of the kit. Returns the pieces copied."""
    copied = []
    for piece in PIECES:
        src, dst = os.path.join(KIT, piece), os.path.join(ROOT, piece)
        if os.path.exists(dst) or not os.path.exists(src):
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.isdir(src):
            shutil.copytree(src, dst)
        else:
            shutil.copy2(src, dst)
        _gunzip(dst)
        copied.append(piece)
    if say:
        say("simkit: %s" % ("copied " + ", ".join(copied) if copied else "data/ already has every piece"))
    return copied


if __name__ == "__main__":
    {"build": build, "install": install}.get(sys.argv[1] if len(sys.argv) > 1 else "",
                                              lambda: print(__doc__))()
