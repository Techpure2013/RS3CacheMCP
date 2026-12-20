-- Shared pieces: a host layer, labels, and the step makers
-- A catalog row names one function and any of answer, refuse,
-- limit, churn and ways. kit.steps turns rows into steps.

local ways = require("ways")
local timing = require("timing")

local kit = {}

kit.AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local roots = {}

-- a fresh layer on the game area
function kit.host()
    local root = ui.Layer.new(ui.Interfaces:GetComponent(kit.AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    roots[#roots + 1] = root
    return root
end

function kit.clear()
    for i = #roots, 1, -1 do
        roots[i]:Destroy()
        roots[i] = nil
    end
end

function kit.label(parent, i)
    i = i or 1
    local l = ui.Text.new(parent)
    l:SetPos((i - 1) % 10 * 90, (i - 1) // 10 % 11 * 20)
    l:SetSize(88, 18)
    l.content = "Item " .. i
    return l
end

function kit.labels(parent, n)
    local list = {}
    for i = 1, n or 100 do list[i] = kit.label(parent, i) end
    return list
end

-- fn on every part, as a way's change(n)
function kit.each(list, fn)
    return function(n)
        for i = 1, #list do fn(list[i], n, i) end
    end
end

function kit.pos(c) return ("%g,%g %gx%g"):format(c.x, c.y, c.width, c.height) end

local function load(t) timing.spin(t.clock.load) end

-- n calls in one loaded frame
local function limit(t, row, n)
    local call = row.limit(kit.host())
    t.frames(10)
    local kb = t.garbage(function() call(n) end)
    local ms, err = t.clock.compare(function() load(t) end, function()
        load(t)
        call(n)
    end)
    t.say("limit", row.limitApis or row.api, row.limitWhat or "calls in one frame",
        ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

-- n made and destroyed in one frame
local function churn(t, row, n)
    local p = kit.host()
    local function once()
        local list = {}
        for i = 1, n do list[i] = row.churn(p) end
        for i = 1, n do list[i]:Destroy() end
    end
    t.frames(10)
    local kb = t.garbage(once)
    local ms, err = t.clock.compare(function() load(t) end, function()
        load(t)
        once()
    end)
    t.say("limit", row.api .. ", ui.Component#Destroy", "made and destroyed in one frame",
        ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

local function probes(t, row, box, into)
    for _, probe in ipairs(row[box] or {}) do
        into[#into + 1] = { name = row.api .. ": " .. probe[1], run = function()
            t.say(box, row.api, probe[1], ways.outcome(function() return probe[2](t) end))
        end }
    end
end

local function add(t, row, safe, risky, jobs)
    probes(t, row, "answer", safe)
    for _, job in ipairs(row.ways or {}) do jobs[#jobs + 1] = job end
    for _, n in ipairs(row.limit and (row.at or { 1000, 5000 }) or {}) do
        local into = row.risky and risky or safe
        into[#into + 1] = { name = ("%s, %d in one frame"):format(row.api, n), run = function()
            limit(t, row, n)
        end }
    end
    for _, n in ipairs(row.churn and (row.churnAt or { 100, 500 }) or {}) do
        risky[#risky + 1] = { name = ("%s, %d made and destroyed"):format(row.api, n), run = function()
            churn(t, row, n)
        end }
    end
    probes(t, row, "refuse", risky)
end

-- one run's rows, nil for all
function kit.steps(t, catalog, only)
    local safe, risky, jobs = {}, {}, {}
    for _, row in ipairs(catalog) do
        if not only or (row.run or 18) == only then add(t, row, safe, risky, jobs) end
    end
    local first = ways.steps(t, jobs, kit.host)
    return table.move(safe, 1, #safe, #first + 1, first), risky
end

return kit
