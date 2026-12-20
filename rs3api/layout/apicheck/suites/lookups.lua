-- Holding a handle against finding it again

local ways = require("ways")
local timing = require("timing")

local lookups = { name = "lookups" }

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

function lookups.clear()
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

-- set by lookups.steps
local frames

-- a buff bar slot with params set
local function buffSlot()
    for wait = 1, 30 do
        for sid = 19, 68 do
            local slot = ui.Interfaces:GetComponent(BUFFS, sid)
            local params = slot and slot.paramsConfig
            if params ~= nil and params.valid and params:CheckExists(P_STRUCT) then
                return slot
            end
        end
        if wait == 1 then log("[apicheck] waiting: turn a prayer on so a buff shows") end
        frames(60)
    end
    error("no buff showing")
end

-- each make() returns a change(n)
local JOBS = {
    { what = "the game area found 100 times", ways = {
        { "GetInterface, then GetComponent(static)", "ui.Interfaces#GetInterface, ui.Interface#GetComponent", function()
            return function()
                for _ = 1, COUNT do ui.Interfaces:GetInterface(IFACE):GetComponent(STATIC) end
            end
        end },
        { "the interface held, GetComponent(static)", "ui.Interface#GetComponent", function()
            local iface = ui.Interfaces:GetInterface(IFACE)
            return function()
                for _ = 1, COUNT do iface:GetComponent(STATIC) end
            end
        end },
        { "ui.Interfaces:GetComponent(combined)", "ui.Interfaces#GetComponent", function()
            return function()
                for _ = 1, COUNT do ui.Interfaces:GetComponent(AREA) end
            end
        end },
        { "the part held, x read", "ui.Interfaces#GetComponent", function()
            local area = ui.Interfaces:GetComponent(AREA)
            return function()
                for _ = 1, COUNT do local _ = area.x end
            end
        end },
    } },
    { what = "100 labels' x read", ways = {
        { "IterateDynamicComponents", "ui.ComponentCollection#IterateDynamicComponents", function(p)
            labels(p)
            local sum = 0
            local function visit(c) sum = sum + c.x end
            return function() p:IterateDynamicComponents(visit) end
        end },
        { "GetChild by ids", "ui.ComponentCollection#GetChild", function(p)
            local ids = {}
            for i, l in ipairs(labels(p)) do ids[i] = { l.categoryID, l.dynamicID } end
            return function()
                for _, at in ipairs(ids) do local _ = p:GetChild(at[1], at[2]).x end
            end
        end },
        { "Interface:GetComponent(static, ids)", "ui.Interface#GetComponent", function(p)
            local iface = ui.Interfaces:GetInterface(IFACE)
            local ids = {}
            for i, l in ipairs(labels(p)) do ids[i] = { l.categoryID, l.dynamicID } end
            return function()
                for _, at in ipairs(ids) do local _ = iface:GetComponent(STATIC, at[1], at[2]).x end
            end
        end },
        { "the labels held", "ui.Text.new", function(p)
            local list = labels(p)
            return function()
                for _, l in ipairs(list) do local _ = l.x end
            end
        end },
    } },
    { what = "a buff's struct param read 100 times", ways = {
        { "paramsConfig read each time", "ui.ComponentParamsConfig#Get", function()
            local slot = buffSlot()
            return function()
                for _ = 1, COUNT do slot.paramsConfig:Get(P_STRUCT) end
            end
        end },
        { "paramsConfig held", "ui.ComponentParamsConfig#Get", function()
            local params = buffSlot().paramsConfig
            return function()
                for _ = 1, COUNT do params:Get(P_STRUCT) end
            end
        end },
        { "CheckExists, then Get", "ui.ComponentParamsConfig#Get, ui.ComponentParamsConfig#CheckExists", function()
            local params = buffSlot().paramsConfig
            return function()
                for _ = 1, COUNT do
                    if params:CheckExists(P_STRUCT) then params:Get(P_STRUCT) end
                end
            end
        end },
    } },
    { what = "one label of 100 sent to the back", ways = {
        { "MoveToBack it", "ui.Component#MoveToBack", function(p)
            local list = labels(p)
            return function(n) list[n % COUNT + 1]:MoveToBack() end
        end },
        { "MoveToFront the other 99", "ui.Component#MoveToFront, ui.Component#MoveToBack", function(p)
            local list = labels(p)
            return function(n)
                local back = n % COUNT + 1
                for i, l in ipairs(list) do
                    if i ~= back then l:MoveToFront() end
                end
            end
        end },
    } },
}

-- n deleted by id at once: garbage, freed
local function deleted(t, n, all)
    local p = panel()
    local list = labels(p, n)
    local ids = {}
    for i, l in ipairs(list) do ids[i] = { l.categoryID, l.dynamicID } end
    list = nil
    t.frames(5)
    local kb
    local kept = t.kept(function()
        kb = t.garbage(function()
            if all then
                p:DeleteAll()
            else
                for _, at in ipairs(ids) do p:Delete(at[1], at[2]) end
            end
        end)
    end)
    t.say("limit", all and "ui.ComponentCollection#DeleteAll" or "ui.ComponentCollection#Delete",
        "labels deleted in one frame", ("fine at %d: %.1f KB garbage, %.0f KB freed"):format(n, kb, -kept))
end

function lookups.steps(t)
    frames = t.frames
    local safe = ways.steps(t, JOBS, panel)
    for _, n in ipairs({ 100, 500 }) do
        safe[#safe + 1] = { name = n .. " deleted by id at once", run = function() deleted(t, n) end }
        safe[#safe + 1] = { name = n .. " deleted with DeleteAll", run = function() deleted(t, n, true) end }
    end
    return safe, {}
end

return lookups
