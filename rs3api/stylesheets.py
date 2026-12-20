"""The client's stylesheets, cache index 60, one group per stylesheet id.

A group's file 0 is a u16 parent id (0xffff for none), a u16 count, then count entries of a
u8 type, a u32 key and a u32 value. Every entry in the cache is type 0, an integer. Keys are
hashes of property names we have not recovered, so KEYS names the ones read off their values.
A stylesheet takes its parent's entries and overrides them, all the way up the chain.
"""

import io
import struct

from rs3mcp import cachefile

INDEX = 60

# [inferred] off the values across all 247 sheets
KEYS = {
    0x33AA6501: "sprite",
    0x3EEF5608: "sliceX",
    0x94E75A5A: "sliceY",
    0xCBE9D8B4: "font",
    0x1F5A4BC8: "textColour",
    0xDB87C7C8: "textShadow",
}

_CACHE = {}


def raw(sheet_id):
    """(parent id or None, {key: value}) for one sheet, or None when the cache lacks it."""
    if sheet_id in _CACHE:
        return _CACHE[sheet_id]
    data = (cachefile.files(INDEX, sheet_id) or {}).get(0)
    if data is None:
        _CACHE[sheet_id] = None
        return None
    parent, count = struct.unpack(">HH", data[:4])
    entries = {}
    for i in range(count):
        _, key, value = struct.unpack(">BII", data[4 + 9 * i:13 + 9 * i])
        entries[key] = value
    _CACHE[sheet_id] = (None if parent == 0xFFFF else parent, entries)
    return _CACHE[sheet_id]


def resolved(sheet_id):
    """Every entry a sheet ends up with, its own over its parents', by key."""
    chain, seen = [], set()
    while sheet_id is not None and sheet_id not in seen:
        seen.add(sheet_id)
        got = raw(sheet_id)
        if got is None:
            break
        chain.append(got[1])
        sheet_id = got[0]
    out = {}
    for entries in reversed(chain):
        out.update(entries)
    return out


def named(sheet_id):
    """The entries KEYS names, by name."""
    r = resolved(sheet_id)
    return {name: r[key] for key, name in KEYS.items() if key in r}


def frame(sprite_id, index):
    """One state of a strip sprite as png bytes: square frames stacked top to bottom.

    [inferred] frames are as tall as the sprite is wide; BUTTON_CORNERED_NEUTRAL is 24x192, eight
    of them, the first matching a neutral button in a client capture.
    """
    from PIL import Image

    from rs3api import designkit
    png = designkit.sprite_png(sprite_id)
    if png is None:
        return None
    img = Image.open(io.BytesIO(png))
    side = img.width
    count = max(1, img.height // side)
    index = min(max(0, index), count - 1)
    out = io.BytesIO()
    img.crop((0, index * side, side, index * side + side)).save(out, "PNG")
    return out.getvalue()
