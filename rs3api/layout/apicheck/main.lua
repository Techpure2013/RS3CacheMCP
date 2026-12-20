-- API Check: what client calls run out of and what they cost

local note = require("note")
local timing = require("timing")
-- console commands first, see launch.lua
require("launch")
local SUITES = {
    world = require("suites/world"),
    sweep = require("suites/sweep"),
    layout = require("suites/layout"),
    strokes = require("suites/strokes"),
    lookups = require("suites/lookups"),
    canvas = require("suites/canvas"),
    interfaces = require("suites/interfaces"),
    parts = require("suites/parts"),
    limits = require("suites/limits"),
    controls = require("suites/controls"),
    collections = require("suites/collections"),
    sprites = require("suites/sprites"),
    components = require("suites/components"),
    drawing = require("suites/drawing"),
    shapes = require("suites/shapes"),
    saves = require("suites/saves"),
}
-- what this run measures, newest first
local RUNNING = APICHECK_SUITES or { "sweep" }
local suites = {}
for i, name in ipairs(RUNNING) do suites[i] = SUITES[name] end

local START_AFTER = 8000
local GAP = 20

local function print(text)
    log("[apicheck] " .. text)
end

local t = {}

function t.frames(n)
    for _ = 1, n do
        coroutine.yield()
    end
end

t.clock = timing.new(coroutine.yield, print)
t.print = print

-- one result line, in the ledger's form
function t.say(box, apis, what, result)
    local line = ("%s | %s | %s | %s"):format(box, apis, what, result)
    note.result(line)
    print(line)
end

-- KB fn allocates, collector paused
function t.garbage(fn)
    collectgarbage("stop")
    local before = collectgarbage("count")
    fn()
    local kb = collectgarbage("count") - before
    collectgarbage("restart")
    return kb
end

-- KB of Lua memory still held after fn
function t.kept(fn)
    -- one collect a frame: a handler gets 1000 ms
    collectgarbage()
    t.frames(1)
    collectgarbage()
    local before = collectgarbage("count")
    fn()
    t.frames(1)
    collectgarbage()
    t.frames(1)
    collectgarbage()
    return collectgarbage("count") - before
end

-- every suite's safe steps, then the risky ones
local function plan()
    local safe, risky = {}, {}
    for _, suite in ipairs(suites) do
        local a, b = suite.steps(t)
        for _, step in ipairs(a) do
            step.clear = suite.clear
            safe[#safe + 1] = step
        end
        for _, step in ipairs(b) do
            step.clear = suite.clear
            risky[#risky + 1] = step
        end
    end
    return table.move(risky, 1, #risky, #safe + 1, safe)
end

local steps = plan()
note.load(#steps, print)

local function runStep(i, step)
    note.start(i)
    local ok, err = pcall(step.run)
    if not ok then
        collectgarbage("restart")
        note.result(("stopped | %s | %s"):format(step.name, err))
        print(step.name .. " stopped: " .. tostring(err))
    end
    step.clear(t)
    t.frames(GAP)
    note.finish(i)
end

local run = coroutine.create(function()
    local steady, report
    for _ = 1, 3 do
        steady, report = t.clock.calibrate()
        print("clock: " .. report)
        if steady then break end
    end
    if not steady then
        print(("can't time anything: %s. Turn vertical sync and the frame limit off, then reload me"):format(report))
        return
    end
    note.result("clock | " .. report)
    for i, step in ipairs(steps) do
        local state = note.done(i) and ": done before"
            or (note.crashed(i) or step.crashed) and ": skipped, the client died in it before" or ""
        print(("%d/%d %s%s"):format(i, #steps, step.name, state))
        if state == "" then
            runStep(i, step)
        end
    end
    print("finished, results are saved")
end)

local clock = 0
local function frame(e)
    local ms = e.timeDeltaSecs * 1000
    clock = clock + ms
    if clock < START_AFTER or coroutine.status(run) ~= "suspended" then
        return
    end
    local ok, err = coroutine.resume(run, ms)
    if not ok then
        print("run stopped: " .. tostring(err))
    end
end

Event.Draw.Subscribe("apicheck", frame)
print(("starts in %d s: stand still, client in front, other plugins off"):format(START_AFTER // 1000))

function PluginShutdown()
    note.stop()
end
