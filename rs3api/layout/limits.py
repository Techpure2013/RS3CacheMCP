"""What the reports count as a finding, how many cards each kind gets, and the tools they run."""

# busy line: client calls a second
CALLS_PER_S = 50
MS_PER_S = 0.5
KB_PER_S = 20
# slow handler: one frame at 60 fps
HANDLER_MS = 16
# let-go callback: bytes held
LET_GO = 256
# noise share between runs
NOISE = 0.05

CARDS_EACH = 5
FAULT_BLOCKS = 2
LEAK_CARDS = 5
FORCE_CARDS, FORCE_QUIET = 6, 12

# the language's own calls
LIBRARY = {
    "sub", "find", "match", "gmatch", "gsub", "format", "byte", "char", "len", "lower", "upper", "rep", "reverse",
    "concat", "insert", "remove", "sort", "unpack", "pack", "move", "floor", "ceil", "max", "min", "abs", "sqrt",
    "tostring", "tonumber", "type", "pairs", "ipairs", "next", "select", "rawget", "rawset", "rawequal", "rawlen",
    "setmetatable", "getmetatable", "pcall", "xpcall", "error", "assert", "require", "fmod", "modf", "huge",
    "random", "tointeger", "log", "exp", "sin", "cos", "for iterator", "?", "nil", "Subscribe", "Unsubscribe",
}
CALL_NAME = {"index": "a field read", "newindex": "a field write", "call": "a call", "len": "a length read",
             "eq": "a comparison", "concat": "a concatenation"}
# test-client findings, never the plugin's
FAKE_ONLY = ("cache box, not measured", "heap fell", "not in the cache data", "stand-in called")

LUA = r"C:\Users\Techp\lua54\lua54.exe"
# repeatable build
LUA_DET = r"C:\Users\Techp\luatools\build-det\lua54det.exe"
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
