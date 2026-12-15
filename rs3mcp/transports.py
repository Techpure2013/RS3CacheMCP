"""Derive where a transport goes, for a human to check.

A transport loc is blocked: you stand on an open tile beside it and land on an open tile beside
its mate on the far plane. Which open tile is the part the cache does not say, so the model is
asked: a flight of stairs rises along one horizontal axis and that axis is the way you walk it.
A ladder's model is upright and tilts nowhere, so it lands you where it stands.

Two things are NOT derived here, and both are marked rather than guessed at.

**Which end of a flight the slope names.** Scored against whether the far plane is open at each
end it came out 54 to 30, too thin to build on, so the landing keeps the aim that measures best
and nothing is inferred about the other end.

**Which side a loc is used from.** Techpure: a ladder is entered from its front or its back, not
its side, so an open tile beside it is not automatically a place you can use it from. Only a
loc with exactly one open neighbour has a start that is forced; the rest carry startIsAGuess and
every option they had, for a person to pick. Those picks are the evidence that would settle both
of these, which is why they are recorded rather than just accepted.

Nothing here is treated as settled. Every candidate carries the alternatives it rejected and
why it chose, because the existing rows were produced by a blanket rule and cannot check these.

Tools:
  rs3_transport_candidates   derived transports for a box of mapsquares, with their workings
"""

import json
import os

from . import collision, common

SQUARE = collision.SIDE
SIDES = [(1, 0), (-1, 0), (0, 1), (0, -1)]
CLIMB = {"climb", "climb-up", "climb up", "climb-down", "climb down", "descend", "ascend",
         "climb top floor"}
FLAT = 60


def _models(config):
    return [m for g in (config.get("models") or []) for m in (g.get("models") or [])]


def facing(config, cache=None):
    """(kind, direction): "slope" with a (dx, dz), or "upright", "spiral" or "unknown".

    An upright ladder and a spiral staircase both put you back where you stood, a plane away:
    LADDER and LADDERTOP sit on the same tile, as do the two halves of a spiral. A flight of
    stairs leans, and the lean is the way you walk it.
    """
    if cache is not None and id(config) in cache:
        return cache[id(config)]
    import sys
    sys.path.insert(0, os.path.dirname(common.ROOT))
    from model_obj import load

    best = None
    for mid in _models(config)[:3]:
        try:
            verts = load(mid)["verts"]
        except Exception:
            continue
        if not verts:
            continue
        ys = [v[1] for v in verts]
        got = []
        for idx in (0, 2):
            axis = [v[idx] for v in verts]
            lo, hi = min(axis), max(axis)
            if hi - lo < 8:
                got.append(0.0)
                continue
            mid_a = (lo + hi) / 2.0
            low = [y for y, a in zip(ys, axis) if a < mid_a]
            high = [y for y, a in zip(ys, axis) if a >= mid_a]
            got.append(0.0 if not low or not high
                       else sum(high) / len(high) - sum(low) / len(low))
        if best is None or max(abs(g) for g in got) > max(abs(b) for b in best):
            best = got
    if best is None:
        return ("unknown", None)
    tx, tz = best
    if abs(tx) < FLAT and abs(tz) < FLAT:
        return ("upright", None)
    if abs(tx) >= FLAT and abs(tz) >= FLAT:
        return ("spiral", None)
    if abs(tx) > abs(tz):
        return ("slope", (-1 if tx > 0 else 1, 0))
    return ("slope", (0, -1 if tz > 0 else 1))


def turned(d, rot):
    dx, dz = d
    for _ in range(rot % 4):
        dx, dz = -dz, dx
    return dx, dz


class Ground:
    """Open tiles per plane, a mapsquare at a time."""

    def __init__(self, root=None):
        self.root = root
        self.grids = {}

    def grid(self, plane, x, z):
        key = (x // SQUARE, z // SQUARE, plane)
        if key not in self.grids:
            try:
                self.grids[key] = collision.survey(key[0], key[1], key[0], key[1], plane,
                                                   self.root)[0]
            except Exception:
                self.grids[key] = None
        return self.grids[key]

    def open(self, plane, x, z):
        g = self.grid(plane, x, z)
        if g is None:
            return False
        i = g.at(x, z)
        return i is not None and not (g.flags[i] & collision.FULL)

    def around(self, plane, x, z, size=(1, 1)):
        """Open tiles touching the loc's whole footprint, nearest the anchor first.

        A spiral staircase is 2x2, so the four tiles beside its corner are its own and blocked;
        looking only there reported a staircase nobody could reach.
        """
        w, l = size
        own = {(x + dx, z + dz) for dx in range(w) for dz in range(l)}
        out = []
        for ox, oz in sorted(own):
            for dx, dz in SIDES:
                tile = (ox + dx, oz + dz)
                if tile in own or [tile[0], tile[1]] in out:
                    continue
                if self.open(plane, tile[0], tile[1]):
                    out.append([tile[0], tile[1]])
        out.sort(key=lambda t: abs(t[0] - x) + abs(t[1] - z))
        return out


def _pick(opens, want, loc):
    """The open tile the model points at, else None and the caller says it could not choose."""
    if want and want != (0, 0):
        aim = [loc[0] + want[0], loc[1] + want[1]]
        if aim in opens:
            return aim
    return None


def _climbers(db):
    """config name -> (display name, options, the loc id) for everything you can climb."""
    out = {}
    for cid, name, data in db.execute(
            "select id, name, data from config where type='objects' and data is not null"):
        d = json.loads(data)
        opts = [d.get("option%d" % i) for i in range(1, 6)]
        if {str(o or "").strip().lower() for o in opts} & CLIMB:
            out[name] = (cid, d, [o for o in opts if o])
    return out


def candidates(sx0, sz0, sx1, sz1, root=None):
    """Every climbable loc in the box, with where it probably takes you and what was unclear."""
    from . import maplocs

    db = common.connect()
    climbers = _climbers(db)
    ground = Ground(root)
    facing_by_cfg = {}
    byid = {cid: (name, d, opts) for name, (cid, d, opts) in climbers.items()}

    placed = {}
    climber_at = {}
    for x, z, data in maplocs.squares(root):
        if not (sx0 <= x <= sx1 and sz0 <= z <= sz1):
            continue
        for lid, uses in maplocs.decode(data):
            if lid not in byid:
                continue
            for plane, lx, lz, _shape, rot, _extra in uses:
                wx, wz = x * SQUARE + lx, z * SQUARE + lz
                placed.setdefault(lid, []).append((plane, wx, wz, rot))
                climber_at.setdefault((plane, wx, wz), lid)
    out = []
    for lid, spots in sorted(placed.items()):
        if lid not in byid:
            continue
        cfg_name, config, opts = byid[lid]
        if cfg_name not in facing_by_cfg:
            facing_by_cfg[cfg_name] = facing(config)
        kind, base = facing_by_cfg[cfg_name]
        ups = {o.strip().lower() for o in opts} & {"climb-up", "climb up", "ascend",
                                                   "climb top floor"}
        downs = {o.strip().lower() for o in opts} & {"climb-down", "climb down", "descend"}
        w = config.get("width") or 1
        l = config.get("length") or 1
        for (plane, wx, wz, rot) in spots:
            want = turned(base, rot) if base else None
            size = (l, w) if rot % 2 else (w, l)
            stand = ground.around(plane, wx, wz, size)
            for goes, label in ((1, "up"), (-1, "down")):
                if goes == 1 and not ups:
                    continue
                if goes == -1 and not downs:
                    continue
                far = plane + goes
                if not 0 <= far <= 3:
                    continue
                mate = None
                for dx, dz in [(0, 0)] + SIDES:
                    found = climber_at.get((far, wx + dx, wz + dz))
                    if found is not None:
                        mate = (found, wx + dx, wz + dz)
                        break
                anchor = (mate[1], mate[2]) if mate else (wx, wz)
                msize = size
                if mate and mate[0] in byid:
                    mc = byid[mate[0]][1]
                    mw, ml = mc.get("width") or 1, mc.get("length") or 1
                    msize = (ml, mw) if rot % 2 else (mw, ml)
                lands = ground.around(far, anchor[0], anchor[1], msize)

                # left to a person: see startIsAGuess below
                stood = (stand[0] if stand else None)

                if kind == "slope":
                    chose = _pick(lands, want, list(anchor))
                    why = ("the model leans, and one open tile beside the mate lies that way"
                           if chose else "the model leans, but no open tile beside the mate lies "
                                         "that way")
                elif kind in ("upright", "spiral") and stood and stood in lands:
                    chose = stood
                    why = ("upright, so it puts you back on the tile you stood on, a plane away"
                           if kind == "upright" else
                           "a spiral, so it turns within itself and you step off where you got on")
                else:
                    chose = None
                    why = ("no model to read" if kind == "unknown" else
                           "the tile you stood on is not open on the far plane")
                out.append({
                    "loc": lid, "config": cfg_name, "name": config.get("name"),
                    "options": opts, "direction": label,
                    "locTile": [wx, wz, plane], "rotation": rot,
                    "from": stood,
                    "fromOptions": stand,
                    "startIsAGuess": len(stand) > 1,
                    "mate": None if not mate else {"loc": mate[0], "tile": [mate[1], mate[2], far]},
                    "to": chose or (lands[0] if lands else None),
                    "toOptions": lands,
                    "model": kind,
                    "facing": list(want) if want else None,
                    "settled": bool(chose) and bool(mate),
                    "why": why if mate else why + ", and nothing on the far plane to anchor to",
                })
    return out


def tool_transport_candidates(args):
    """Derived transports for a box of mapsquares, each with the alternatives it did not take.

    These are candidates, not facts. The rows already in the transports table were produced by
    a blanket rule, so they cannot check these; only the game can.
    """
    sx0 = int(args["square_x"])
    sz0 = int(args["square_z"])
    sx1 = int(args.get("to_square_x", sx0))
    sz1 = int(args.get("to_square_z", sz0))
    got = candidates(sx0, sz0, sx1, sz1, args.get("root"))

    target = args.get("outDir")
    settled = sum(1 for c in got if c["settled"])
    out = {"box": [sx0, sz0, sx1, sz1], "candidates": len(got),
           "modelChoseTheTile": settled, "needsYourEye": len(got) - settled,
           "note": "from and to are open tiles; the loc itself is blocked and cannot be stood "
                   "on. settled means a mate was found and the model named one of its open "
                   "neighbours. Everything else is listed in toOptions for a person to pick."}
    if target:
        os.makedirs(target, exist_ok=True)
        path = os.path.join(target, "transports-%d_%d-%d_%d.json" % (sx0, sz0, sx1, sz1))
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"box": out["box"], "candidates": got}, fh, separators=(",", ":"))
        out["written"] = path
        out["bytesOnDisk"] = os.path.getsize(path)
    else:
        out["sample"] = got[:25]
    return out


TOOLS = [
    {"name": "rs3_transport_candidates", "fn": tool_transport_candidates,
     "examples": [{"square_x": 50, "square_z": 50},
                  {"square_x": 49, "square_z": 49, "to_square_x": 51, "to_square_z": 51,
                   "outDir": "out/transports"}],
     "description": "Work out where each stair, ladder and trapdoor in a box of mapsquares "
                    "takes you, from the mate on the far plane and the model's own slope. "
                    "Answers are candidates for a person to check, and say which were unclear.",
     "inputSchema": {"type": "object", "required": ["square_x", "square_z"], "properties": {
         "square_x": {"type": "integer", "description": "mapsquare x, world x divided by 64"},
         "square_z": {"type": "integer", "description": "mapsquare z, world z divided by 64"},
         "to_square_x": {"type": "integer", "description": "far corner x, default the same square"},
         "to_square_z": {"type": "integer", "description": "far corner z, default the same square"},
         "outDir": {"type": "string", "description": "write a json file here instead of sampling"},
         "root": {"type": "string", "description": "a cache folder other than the live one"}}}},
]
