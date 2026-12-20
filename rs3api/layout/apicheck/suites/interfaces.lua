-- Finding, walking and deleting parts, ours and the game's

local ways = require("ways")
local timing = require("timing")

local interfaces = { name = "interfaces" }

local COUNT = 100
local AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local IFACE, STATIC = AREA >> 16, AREA & 0xFFFF
local BUFFS, P_STRUCT = 284, 8106
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function interfaces.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function label(parent, i)
    local l = ui.Text.new(parent)
    l:SetPos((i - 1) % 10 * 90, (i - 1) // 10 % 11 * 20)
    l:SetSize(88, 18)
    l.content = "Item " .. i
    return l
end

local function labels(parent, n)
    local list = {}
    for i = 1, n or COUNT do list[i] = label(parent, i) end
    return list
end

-- a buff bar slot with params set
local function buffSlot(t)
    for wait = 1, 30 do
        for sid = 19, 68 do
            local slot = ui.Interfaces:GetComponent(BUFFS, sid)
            local params = slot and slot.paramsConfig
            if params ~= nil and params.valid and params:CheckExists(P_STRUCT) then
                return slot
            end
        end
        if wait == 1 then log("[apicheck] waiting: turn a prayer on so a buff shows") end
        t.frames(60)
    end
    error("no buff showing")
end

-- each setup returns call(n)
local CALLS = {
    { "ui.Interfaces#GetInterface", function()
        return function(n)
            for _ = 1, n do ui.Interfaces:GetInterface(IFACE) end
        end
    end },
    { "ui.Interface#GetComponent", function()
        local iface = ui.Interfaces:GetInterface(IFACE)
        return function(n)
            for _ = 1, n do iface:GetComponent(STATIC) end
        end
    end },
    { "ui.ComponentCollection#IterateDynamicComponents", function(p)
        labels(p)
        local seen = 0
        local function visit() seen = seen + 1 end
        return function(n)
            for _ = 1, n // COUNT do p:IterateDynamicComponents(visit) end
        end
    end, "children visited" },
    { "ui.ComponentParamsConfig#Get", function(_, t)
        local params = buffSlot(t).paramsConfig
        return function(n)
            for _ = 1, n do params:Get(P_STRUCT) end
        end
    end },
}

-- n calls a frame, under the clock's load
local function perFrame(t, call, n)
    local api, setup, what = call[1], call[2], call[3] or "calls in one frame"
    local run = setup(panel(), t)
    local function load() timing.spin(t.clock.load) end
    t.frames(10)
    local kb = t.garbage(function() run(n) end)
    local ms, err = t.clock.compare(load, function()
        load()
        run(n)
    end)
    t.say("limit", api, what, ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

-- n labels made, then removed a frame
local function churn(t, n, way, remove)
    local p = panel()
    local function load() timing.spin(t.clock.load) end
    local function once()
        local list = labels(p, n)
        remove(p, list)
    end
    t.frames(10)
    local kb = t.garbage(once)
    local ms, err = t.clock.compare(load, function()
        load()
        once()
    end)
    t.say("ways", "ui.ComponentCollection#Delete, ui.Component#Destroy", n .. " labels made and removed a frame",
        ("%s: %s a frame, %.0f KB garbage a frame"):format(way, timing.text(ms, err), kb))
end

local REMOVERS = {
    { "Destroy each", function(_, list)
        for _, l in ipairs(list) do l:Destroy() end
    end },
    { "Delete each by id", function(p, list)
        for _, l in ipairs(list) do p:Delete(l.categoryID, l.dynamicID) end
    end },
    { "DeleteAll", function(p) p:DeleteAll() end },
}

-- visit order and how many, as ids
local function walk(p, stopAt, visible)
    local got = {}
    p:IterateDynamicComponents(function(c)
        got[#got + 1] = c.dynamicID
        return #got == stopAt
    end, visible)
    return table.concat(got, ",")
end

local ANSWERS = {
    { "ui.Interfaces#GetInterface", "the top level interface", function()
        local iface = ui.Interfaces:GetInterface(IFACE)
        return ("%s, a second call == %s, rawequal %s"):format(tostring(iface ~= nil),
            tostring(iface == ui.Interfaces:GetInterface(IFACE)), tostring(rawequal(iface, ui.Interfaces:GetInterface(IFACE))))
    end },
    { "ui.Interface#GetComponent", "(staticID): same part as ui.Interfaces:GetComponent", function()
        local a = ui.Interfaces:GetInterface(IFACE):GetComponent(STATIC)
        return ("%s, == %s"):format(tostring(a ~= nil), tostring(a == ui.Interfaces:GetComponent(AREA)))
    end },
    { "ui.Interface#GetComponent", "(staticID, category, dynamic): our label", function()
        local l = label(panel(), 1)
        local a = ui.Interfaces:GetInterface(IFACE):GetComponent(STATIC, l.categoryID, l.dynamicID)
        return ("%s, == %s"):format(tostring(a ~= nil), tostring(a == l))
    end },
    { "ui.ComponentCollection#IterateDynamicComponents", "5 labels: order, true at the 2nd, label 3 hidden", function()
        local p = panel()
        local list = labels(p, 5)
        local all, stopped = walk(p), walk(p, 2)
        list[3].hidden = true
        return ("all %s; stop %s; visible true %s; visible false %s"):format(all, stopped, walk(p, nil, true),
            walk(p, nil, false))
    end },
    { "ui.ComponentCollection#Delete", "our label: back, then found by id", function()
        local p = panel()
        local l = label(p, 1)
        local cat, dyn = l.categoryID, l.dynamicID
        local back = p:Delete(cat, dyn)
        return ("%s, then GetChild %s"):format(tostring(back), tostring((p:GetChild(cat, dyn))))
    end },
    { "ui.ComponentParamsConfig#Get", "a label of ours: valid", function()
        return label(panel(), 1).paramsConfig.valid
    end },
    { "ui.ComponentParamsConfig#Get", "a buff slot: struct param", function(t)
        local params = buffSlot(t).paramsConfig
        return ("%s %s"):format(type(params:Get(P_STRUCT)), tostring(params:Get(P_STRUCT)))
    end },
}

local REFUSALS = {
    { "ui.Interfaces#GetInterface", "-1", function() return ui.Interfaces:GetInterface(-1) end },
    { "ui.Interfaces#GetInterface", "99999", function() return ui.Interfaces:GetInterface(99999) end },
    { "ui.Interface#GetComponent", "(interfaceID, staticID), as typed", function()
        return ui.Interfaces:GetInterface(IFACE):GetComponent(IFACE, STATIC)
    end },
    { "ui.Interface#GetComponent", "a static id it doesn't have, 9999", function()
        return ui.Interfaces:GetInterface(IFACE):GetComponent(9999)
    end },
    { "ui.ComponentCollection#Delete", "an id we never made", function() return panel():Delete(0, 200) end },
    { "ui.ComponentCollection#Delete", "the same label twice", function()
        local p = panel()
        local l = label(p, 1)
        local cat, dyn = l.categoryID, l.dynamicID
        return ("%s, %s"):format(tostring(p:Delete(cat, dyn)), ways.outcome(function() return p:Delete(cat, dyn) end))
    end },
    { "ui.ComponentCollection#IterateDynamicComponents", "a number, not a function", function()
        return panel():IterateDynamicComponents(5)
    end },
    { "ui.ComponentParamsConfig#Get", "a param not set, -1", function(t)
        return buffSlot(t).paramsConfig:Get(-1)
    end },
}

local function probes(t, list, box, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], ways.outcome(function() return probe[3](t) end))
        end }
    end
end

function interfaces.steps(t)
    local safe, risky = {}, {}
    local function add(list, name, run) list[#list + 1] = { name = name, run = run } end
    probes(t, ANSWERS, "answer", safe)
    for _, call in ipairs(CALLS) do
        for _, n in ipairs({ 1000, 5000 }) do
            add(safe, ("%s, %d a frame"):format(call[1], n), function() perFrame(t, call, n) end)
        end
    end
    for _, way in ipairs(REMOVERS) do
        add(safe, "100 labels removed a frame: " .. way[1], function() churn(t, 100, way[1], way[2]) end)
    end
    probes(t, REFUSALS, "refuse", risky)
    return safe, risky
end

return interfaces
