-- What making, destroying and reordering parts costs

local ways = require("ways")
local timing = require("timing")

local parts = { name = "parts" }

local COUNT = 100
local AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local COINS = 995
local WHITE = Vector4.new(1, 1, 1, 1)
local FONT = id.Font.MUSEO_SANS_13PT_REGULAR
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function parts.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function label(parent, i)
    local l = ui.Text.new(parent)
    l:SetPos((i - 1) % 10 * 90, (i - 1) // 10 % 11 * 20)
    l:SetSize(88, 18)
    l.font = FONT
    l.colour = WHITE
    l.content = "Item " .. i % 1000
    return l
end

local function labels(parent, n)
    local list = {}
    for i = 1, n or COUNT do list[i] = label(parent, i) end
    return list
end

local function noop() end

-- each setup returns call(n)
local CALLS = {
    { "ui.Component#MoveToFront", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:MoveToFront() end
        end
    end },
    { "ui.Component#MoveToBack", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:MoveToBack() end
        end
    end },
    { "ui.Text#SetAssociatedObject", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetAssociatedObject(COINS, i) end
        end
    end },
    { "ui.Component#Subscribe, ui.Component#Unsubscribe", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do
                local l = list[i % COUNT + 1]
                l:Subscribe(ui.Hook.ONCLICK, "k", noop)
                l:Unsubscribe(ui.Hook.ONCLICK, "k")
            end
        end
    end },
}

-- n calls a frame, under the clock's load
local function perFrame(t, api, n, setup)
    local call = setup(panel())
    local function load() timing.spin(t.clock.load) end
    t.frames(10)
    local kb = t.garbage(function() call(n) end)
    local ms, err = t.clock.compare(load, function()
        load()
        call(n)
    end)
    t.say("limit", api, "calls in one frame", ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n,
        timing.text(ms, err), kb))
end

local MAKERS = {
    Text = { "ui.Text.new, ui.Component#Destroy", label },
    Layer = { "ui.Layer.new, ui.Component#Destroy", function(p) return ui.Layer.new(p) end },
}

-- n made and destroyed every frame
local function churn(t, kind, n)
    local api, make = MAKERS[kind][1], MAKERS[kind][2]
    local p = panel()
    local function load() timing.spin(t.clock.load) end
    local function once()
        local list = {}
        for i = 1, n do list[i] = make(p, i) end
        for i = 1, n do list[i]:Destroy() end
    end
    t.frames(10)
    local kb = t.garbage(once)
    local ms, err = t.clock.compare(load, function()
        load()
        once()
    end)
    t.say("limit", api, kind .. " parts made and destroyed in one frame",
        ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

-- Destroy alone: garbage, and what's kept after
local function teardown(t, n)
    local list = labels(panel(), n)
    t.frames(5)
    local kb
    local kept = t.kept(function()
        kb = t.garbage(function()
            for i = 1, n do list[i]:Destroy() end
        end)
        list = nil
    end)
    t.say("limit", "ui.Component#Destroy", "parts destroyed in one frame",
        ("fine at %d: %.1f KB garbage, %.0f KB freed"):format(n, kb, -kept))
end

-- n labels drawn, made 100 a frame
local function onScreen(t, n)
    local p = panel()
    local made = 0
    while made < n do
        for _ = 1, 100 do
            made = made + 1
            label(p, made)
        end
        t.frames(1)
    end
    t.frames(10)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", "ui.Text.new", "labels on one screen", ("fine at %d: %s a frame, %s under load"):format(n, ms, busy))
end

local function one()
    return label(panel(), 1)
end

local ANSWERS = {
    { "ui.Component#MoveToBack", "what MoveToBack gives back", function() return one():MoveToBack() end },
}

local REFUSALS = {
    { "ui.Component#MoveToFront", "called with a dot, no self", function() return one().MoveToFront() end },
    { "ui.Component#MoveToBack", "called with a dot, no self", function() return one().MoveToBack() end },
    { "ui.Component#MoveToFront", "an extra argument, 5", function() return one():MoveToFront(5) end },
}

local function probes(t, list, box, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], ways.outcome(probe[3]))
        end }
    end
end

function parts.steps(t)
    local safe, risky = {}, {}
    local function add(list, name, run) list[#list + 1] = { name = name, run = run } end
    probes(t, ANSWERS, "answer", safe)
    for _, call in ipairs(CALLS) do
        for _, n in ipairs({ 1000, 5000 }) do
            add(safe, ("%s, %d calls in one frame"):format(call[1], n), function() perFrame(t, call[1], n, call[2]) end)
        end
    end
    for _, n in ipairs({ 100, 500 }) do
        add(safe, n .. " destroyed at once", function() teardown(t, n) end)
    end
    for _, n in ipairs({ 100, 500, 1000 }) do
        add(risky, n .. " labels made and destroyed a frame", function() churn(t, "Text", n) end)
    end
    for _, n in ipairs({ 100, 500 }) do
        add(risky, n .. " layers made and destroyed a frame", function() churn(t, "Layer", n) end)
    end
    for _, n in ipairs({ 1000, 2000 }) do
        add(risky, n .. " labels on screen", function() onScreen(t, n) end)
    end
    probes(t, REFUSALS, "refuse", risky)
    return safe, risky
end

return parts
