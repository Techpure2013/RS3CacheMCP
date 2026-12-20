-- Canvases made, cleared and written, and item buttons

local ways = require("ways")
local timing = require("timing")

local canvas = { name = "canvas" }

local AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local FONT = id.Font.MUSEO_SANS_13PT_REGULAR
local WHITE = 0xffffffff
local COINS, SWORD = 995, 1277
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function canvas.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function sheet(p)
    local c = ui.Canvas.new(p)
    c:SetSize(900, 220)
    return c
end

local function button(p, i)
    local b = ui.Button.new(p)
    b:SetPos((i - 1) % 25 * 36, (i - 1) // 25 % 16 * 13)
    b:SetSize(34, 12)
    return b
end

-- each setup returns call(n)
local CALLS = {
    { "ui.Canvas#Clear", "an empty canvas cleared", function(p)
        local c = sheet(p)
        return function(n)
            for _ = 1, n do c:Clear() end
        end
    end },
    { "ui.Canvas#AddText", "texts written after a Clear", risky = true, function(p)
        local c = sheet(p)
        return function(n)
            c:Clear()
            for i = 1, n do c:AddText(i % 10 * 90, i // 10 % 11 * 20, "Item 7", FONT, WHITE) end
        end
    end },
    { "ui.Button#SetAssociatedObject", "item buttons set", function(p)
        local list = {}
        for i = 1, 100 do list[i] = button(p, i) end
        return function(n)
            for i = 1, n do list[i % 100 + 1]:SetAssociatedObject(i % 2 == 0 and COINS or SWORD) end
        end
    end },
}

-- n calls a frame, under the clock's load
local function perFrame(t, call, n)
    local api, what, setup = call[1], call[2], call[3]
    local run = setup(panel())
    local function load() timing.spin(t.clock.load) end
    t.frames(10)
    local kb = t.garbage(function() run(n) end)
    local ms, err = t.clock.compare(load, function()
        load()
        run(n)
    end)
    t.say("limit", api, what .. " in one frame", ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n,
        timing.text(ms, err), kb))
end

-- n canvases made and destroyed a frame
local function churn(t, n)
    local p = panel()
    local function load() timing.spin(t.clock.load) end
    local function once()
        local list = {}
        for i = 1, n do list[i] = sheet(p) end
        for i = 1, n do list[i]:Destroy() end
    end
    t.frames(10)
    local kb = t.garbage(once)
    local ms, err = t.clock.compare(load, function()
        load()
        once()
    end)
    t.say("limit", "ui.Canvas.new, ui.Component#Destroy", "canvases made and destroyed in one frame",
        ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

local JOBS = {
    { what = "100 item buttons, every one changes", ways = {
        { "SetAssociatedObject(id)", "ui.Button#SetAssociatedObject", function(p)
            local list = {}
            for i = 1, 100 do list[i] = button(p, i) end
            return function(n)
                for _, b in ipairs(list) do b:SetAssociatedObject(n % 2 == 0 and COINS or SWORD) end
            end
        end },
        { "associatedObjectID written", "ui.Button#SetAssociatedObject", function(p)
            local list = {}
            for i = 1, 100 do list[i] = button(p, i) end
            return function(n)
                for _, b in ipairs(list) do b.associatedObjectID = n % 2 == 0 and COINS or SWORD end
            end
        end },
    } },
}

local function one(p)
    return button(p or panel(), 1)
end

local ANSWERS = {
    { "ui.Button#SetAssociatedObject", "SetAssociatedObject(995): id, quantity after", function()
        local b = one()
        b:SetAssociatedObject(COINS)
        return ("%d, %d"):format(b.associatedObjectID, b.associatedObjectQuantity)
    end },
    { "ui.Button#SetAssociatedObject", "SetAssociatedObject(995, 5): id, quantity after", function()
        local b = one()
        b:SetAssociatedObject(COINS, 5)
        return ("%d, %d"):format(b.associatedObjectID, b.associatedObjectQuantity)
    end },
    { "ui.Canvas#AddText", "numElements after 3 AddText, then Undo, then Clear", function()
        local c = sheet(panel())
        local got = {}
        for i = 1, 3 do c:AddText(0, i * 20, "Item", FONT, WHITE) end
        got[1] = c.numElements
        c:Undo()
        got[2] = c.numElements
        c:Clear()
        got[3] = c.numElements
        return table.concat(got, ", ")
    end },
    { "ui.Canvas#AddText", "a Vector4 colour: numElements", function()
        local c = sheet(panel())
        c:AddText(0, 0, "Item", FONT, Vector4.new(1, 1, 1, 1))
        return c.numElements
    end },
}

local REFUSALS = {
    { "ui.Button#SetAssociatedObject", "-1: id after", function()
        local b = one()
        b:SetAssociatedObject(-1)
        return b.associatedObjectID
    end },
    { "ui.Canvas#Clear", "Undo on an empty canvas", function()
        local c = sheet(panel())
        c:Undo()
        return c.numElements
    end },
    { "ui.Canvas#AddText", "a font id that isn't one, 99999", function()
        local c = sheet(panel())
        c:AddText(0, 0, "Item", 99999, WHITE)
        return c.numElements
    end },
}

local function probes(t, list, box, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], ways.outcome(probe[3]))
        end }
    end
end

function canvas.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    probes(t, ANSWERS, "answer", safe)
    for _, call in ipairs(CALLS) do
        local into = call.risky and risky or safe
        for _, n in ipairs({ 1000, 5000 }) do
            into[#into + 1] = { name = ("%s, %d in one frame"):format(call[1], n), run = function()
                perFrame(t, call, n)
            end }
        end
    end
    for _, n in ipairs({ 100, 500 }) do
        risky[#risky + 1] = { name = n .. " canvases made and destroyed a frame", run = function() churn(t, n) end }
    end
    probes(t, REFUSALS, "refuse", risky)
    return safe, risky
end

return canvas
