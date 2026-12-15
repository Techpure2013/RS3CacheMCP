"""Checks for splitmod's code-only rename."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from splitmod import sub_code  # noqa: E402

PAT = r"(?<![\w.:])world\b(?!\s*=[^=])"
CASES = [
    ("-- entity lists via the world [docs]", "-- entity lists via the world [docs]"),
    ("local found = world.api(kind) -- the world", "local found = world_live().api(kind) -- the world"),
    ('x = "world" .. world', 'x = "world" .. world_live()'),
    ("local t = { world = world }", "local t = { world = world_live() }"),
    ("me.world:Get()", "me.world:Get()"),
    ('s = "a \\" world"', 's = "a \\" world"'),
]

failed = 0
for line, want in CASES:
    got = sub_code(line, PAT, "world_live()")
    if got != want:
        failed += 1
        print("FAIL", repr(line), "->", repr(got), "want", repr(want))
print("%d passed, %d failed" % (len(CASES) - failed, failed))
sys.exit(1 if failed else 0)
