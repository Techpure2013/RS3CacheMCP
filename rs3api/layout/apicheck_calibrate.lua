-- The client model against api-check's in-game results: each way's garbage and time a change
-- usage: lua apicheck_calibrate.lua [results.txt]

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local clientMod = dofile(HERE .. "client.lua")
local RUNS_DIR = HERE .. "../../data/client/apicheck/"
-- runs 3 and later
local function runFiles()
    local out = {}
    for n = 3, 99 do
        for _, day in ipairs({ "20261217", "20261218", "20261219", "20261220" }) do
            local path = ("%srun-%d-%s.txt"):format(RUNS_DIR, n, day)
            local f = io.open(path)
            if f then
                f:close()
                out[#out + 1] = path
            end
        end
    end
    return out
end
local RESULTS = arg[1] and { arg[1] } or runFiles()
local RUNS = 20

-- what the game measured, by step name, runs combined
local played = {}
for _, file in ipairs(RESULTS) do
    for line in io.lines(file) do
        local what, result = line:match("^%[apicheck%] ways | [^|]+ | ([^|]+) | (.+)$")
        if what then
            local p = played[what] or { kbs = {}, w = 0, sum = 0 }
            played[what] = p
            local ms, err = result:match("^(%-?[%d.]+) ms %+%-([%d.]+) a change")
            ms, err = tonumber(ms), tonumber(err)
            if ms and err and err > 0 then
                p.w, p.sum = p.w + err ^ -2, p.sum + ms * err ^ -2
                p.ms, p.err = p.sum / p.w, p.w ^ -0.5
            end
            local under = tonumber(result:match("^under ([%d.]+) ms a change"))
            if under then p.under = math.min(p.under or under, under) end
            p.kbs[#p.kbs + 1] = tonumber(result:match("garbage ([%d.]+) KB"))
            local total = 0
            for _, kb in ipairs(p.kbs) do total = total + kb end
            p.kb = total / #p.kbs
        end
    end
end

-- just enough game for the suites
local function game()
    local handlers = {}
    local Event = setmetatable({}, { __index = function(t, name)
        local ch = { Subscribe = function(ref, fn) handlers[name .. ":" .. ref] = fn end, Unsubscribe = function() end }
        rawset(t, name, ch)
        return ch
    end })
    local named = { TOPLEVEL_V2__GAME_AREA = 96796734, TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM = 96796734 }
    -- ids as numbers, cached
    local function numbers()
        return setmetatable({}, { __index = function(t, k)
            rawset(t, k, 1)
            return 1
        end })
    end
    local id = setmetatable({ Component = named }, { __index = function(t, k)
        local list = numbers()
        rawset(t, k, list)
        return list
    end })
    local vectors = assert(loadfile(HERE .. "sim/game/vectors.lua"))({ clientMod = clientMod })
    return { Event = Event, id = id, log = function() end, Vector2 = vectors.vector({ "x", "y" }),
        Vector4 = vectors.vector({ "x", "y", "z", "w" }) }
end

-- the suites, run by a stand-in for main.lua
local FIXTURE = HERE .. "apicheck/"
local MAIN = [[
local suites = { require("suites/drawing"), require("suites/components"), require("suites/sprites"),
    require("suites/collections") }
local t = { clock = {} }
function t.frames() end
function t.say() end
function t.kept(fn) fn() return 0 end
function t.garbage(fn) fn() return 0 end
function t.clock.cost(change) changeNow = change return { times = 1, each = "" } end
function t.clock.shown(draw) changeNow = nil return "", "" end
steps, clears = {}, {}
for _, suite in ipairs(suites) do
    local safe = suite.steps(t)
    for _, step in ipairs(safe) do
        steps[#steps + 1] = step
        clears[#steps] = suite.clear
    end
end
]]

local c = clientMod.new({ game = game() })
c:openInterface(1477, {
    boxes = { [62] = { w = 1920, h = 1057 }, [895] = { w = 1920, h = 1057 } },
    shown = { [62] = true, [895] = true }, onScreen = { [62] = true, [895] = true },
})
-- api-check with a stand-in main
local realLoad = clientMod.loadSource
clientMod.loadSource = function(path, env)
    if path:match("apicheck[/\\]main%.lua$") then return assert(load(MAIN, "=main.lua", "t", env)) end
    return realLoad(path, env)
end
c:plugin("api-check", FIXTURE)
c:pon("api-check")
local p = c.plugins["api-check"]
local G = p.env
if not (G and G.steps) then
    error("the suites didn't load: " .. table.concat(c.errors, " / "))
end

local rows = {}
for i, step in ipairs(G.steps) do
    local want = played[step.name]
    if want then
        G.changeNow = nil
        local ok, err = pcall(c._enter, c, p, "build " .. i, step.run)
        local change = G.changeNow
        if ok and change then
            local key = "change " .. i
            for n = 1, RUNS do c:_enter(p, key, change, n + 1) end
            local s = c.profile["api-check"][key]
            rows[#rows + 1] = { name = step.name, want = want, kb = s.kb / s.calls, ms = s.gameMs / s.calls }
        elseif not ok then
            print("could not run " .. step.name .. ": " .. tostring(err))
        end
        pcall(c._enter, c, p, "clear", G.clears[i], {})
    end
end

local function ratio(model, game)
    if game == nil or game <= 0 then return "  -  " end
    return ("%5.1fx"):format(model / game)
end

print(("%-72s %9s %9s %6s   %9s %9s %6s"):format("way", "game KB", "model KB", "", "game ms", "model ms", ""))
local kbOff, msOff = {}, {}
for _, r in ipairs(rows) do
    local w = r.want
    print(("%-72s %9.1f %9.1f %s   %9s %9.3f %s"):format(r.name:sub(1, 72), w.kb, r.kb, ratio(r.kb, w.kb),
        w.ms and ("%.3f"):format(w.ms) or ("<" .. w.under), r.ms, w.ms and ratio(r.ms, w.ms) or "     "))
    if w.kb >= 1 then kbOff[#kbOff + 1] = r.kb / w.kb end
    if w.ms and w.err < w.ms / 3 then msOff[#msOff + 1] = r.ms / w.ms end
end

local function middle(list)
    table.sort(list)
    return list[(#list + 1) // 2] or 0, list[1] or 0, list[#list] or 0, #list
end
print(("garbage: model over game, median %.2fx (%.2f to %.2f), %d ways"):format(middle(kbOff)))
print(("time: model over game, median %.2fx (%.2f to %.2f), %d ways with a tight game reading"):format(middle(msOff)))
if os.getenv("CALIBRATE_WHY") then
    for what, n in pairs(c.unknowns) do
        if what:find("heap fell", 1, true) then print(("  %s x%d"):format(what, n)) end
    end
end

-- the model may sit a little high, never far off
local kbMid = middle(kbOff)
local msMid = middle(msOff)
local ok = kbMid > 0.8 and kbMid < 1.5 and msMid > 0.6 and msMid < 1.6
print(ok and "model within the band" or "model outside the band: garbage 0.8 to 1.5, time 0.6 to 1.6")
os.exit(ok and 0 or 1)
