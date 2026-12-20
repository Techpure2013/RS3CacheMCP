-- The sim reports what crashed the client in api-check run 3
-- usage: lua sim_shapes_test.lua

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local lua = arg[-1] or "lua"
local run = ('cd "%s" && "%s" plugin_sim.lua client_fixtures/shapes 0 2 2>&1'):format(HERE, lua)
local windows = package.config:sub(1, 1) == "\\"
local env = os.getenv("RS3_SIM_REPLAY") and "" or (windows and "set RS3_SIM_REPLAY=off&& " or "RS3_SIM_REPLAY=off ")
local out = assert(io.popen(env .. run)):read("a")

local failed = 0
local function check(name, ok)
    if not ok then
        failed = failed + 1
        print("FAIL  " .. name)
    end
end

check("Draw from Event.Logic is a crash, pcall or not",
    out:find("calls that crash the real client: 1 places", 1, true)
    and out:find("main.lua:17 ShapeList.Draw outside Event.Draw or Event.EntityDraw", 1, true))
check("Draw from Event.Draw is not", not out:find("main.lua:14", 1, true))
check("a bad line index is refused without an error",
    out:find("main.lua:11 Invalid line index (9) found x1", 1, true))
if failed > 0 then print(out:sub(-1500)) end
print(failed == 0 and "3 passed, 0 failed" or failed .. " failed")
os.exit(failed == 0 and 0 or 1)
