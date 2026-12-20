-- How far SetPos, SetSize and GetComponent go

local ways = require("ways")
local timing = require("timing")

local limits = { name = "limits" }

local COUNT = 100
local AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function limits.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function labels(parent)
    local list = {}
    for i = 1, COUNT do
        local label = ui.Text.new(parent)
        label:SetPos((i - 1) % 10 * 90, (i - 1) // 10 * 20)
        label:SetSize(88, 18)
        list[i] = label
    end
    return list
end

local CALLS = {
    { "ui.Component#SetPos", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetPos(i % 2, 0) end
        end
    end },
    { "ui.Component#SetSize", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetSize(88 - i % 2, 18) end
        end
    end },
    { "ui.Interfaces#GetComponent", function(p)
        local ids = {}
        for i, label in ipairs(labels(p)) do ids[i] = { label.categoryID, label.dynamicID } end
        return function(n)
            for i = 1, n do
                local at = ids[i % COUNT + 1]
                ui.Interfaces:GetComponent(AREA, at[1], at[2])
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

-- handles to one label, all kept
local function held(t, n)
    local label = ui.Text.new(panel())
    label:SetSize(80, 18)
    local cat, dyn = label.categoryID, label.dynamicID
    local list
    local kb = t.kept(function()
        list = {}
        for i = 1, n do list[i] = ui.Interfaces:GetComponent(AREA, cat, dyn) end
    end)
    local last = ways.outcome(function() return list[n].x end)
    t.say("limit", "ui.Interfaces#GetComponent", "handles held at once", ("fine at %d: %.0f KB kept, the last reads x %s"):format(n,
        kb, last))
end

local LADDER = { 32767, 32768, 65536, 2147483647, 2147483648, -2147483648, -2147483649, 1e12 }

-- each value set, then read back
local function ladder(t, api, what, set, read)
    local layer = ui.Layer.new(panel())
    local out, first = {}, nil
    for _, v in ipairs(LADDER) do
        local ok, err = pcall(set, layer, v)
        t.frames(2)
        out[#out + 1] = ("%s=%s"):format(tostring(v), ok and tostring(read(layer)) or "error")
        first = first or (not ok and tostring(err):sub(1, 80))
    end
    t.say("limit", api, what, table.concat(out, " ") .. (first and ("; " .. first) or ""))
end

function limits.steps(t)
    local safe, risky = {}, {}
    for _, call in ipairs(CALLS) do
        for _, n in ipairs({ 1000, 5000, 20000 }) do
            safe[#safe + 1] = { name = ("%s, %d calls in one frame"):format(call[1], n), run = function()
                perFrame(t, call[1], n, call[2])
            end }
        end
    end
    for _, n in ipairs({ 1000, 10000 }) do
        safe[#safe + 1] = { name = n .. " GetComponent handles held", run = function() held(t, n) end }
    end
    risky[1] = { name = "SetPos x past 2^31", run = function()
        ladder(t, "ui.Component#SetPos", "x it keeps", function(l, v) l:SetPos(v, 0) end, function(l) return l.x end)
    end }
    risky[2] = { name = "SetSize width past 2^31", run = function()
        ladder(t, "ui.Component#SetSize", "width it keeps", function(l, v) l:SetSize(v, 10) end,
            function(l) return l.width end)
    end }
    return safe, risky
end

return limits
