-- Window parts: placed, sized, found again, listened to

local ways = require("ways")

local components = { name = "components" }

local COUNT, COLUMNS = 100, 10
local COINS, SWORD = 995, 1277
local root

local function screen()
    return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
end

local function panel()
    root = ui.Layer.new(screen())
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function components.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function spot(i)
    return (i - 1) % COLUMNS * 90, (i - 1) // COLUMNS * 20
end

local function labels(parent, make)
    local list = {}
    for i = 1, COUNT do
        local part = (make or ui.Text.new)(parent)
        part:SetPos(spot(i))
        part:SetSize(88, 18)
        list[i] = part
    end
    return list
end

local function each(list, fn)
    return function(n)
        for i, part in ipairs(list) do fn(part, n, i) end
    end
end

local CLICK = "ui.Component#Subscribe"

local JOBS = {
    { what = "100 labels, the click handler set again", ways = {
        { "a new function each time", CLICK, function(p)
            return each(labels(p), function(label, n)
                label:Subscribe(ui.Hook.ONCLICK, "click", function() return n end)
            end)
        end },
        { "the same function each time", CLICK, function(p)
            local function clicked() return true end
            return each(labels(p), function(label)
                label:Subscribe(ui.Hook.ONCLICK, "click", clicked)
            end)
        end },
        { "Unsubscribe, then Subscribe", "ui.Component#Unsubscribe, ui.Component#Subscribe", function(p)
            local function clicked() return true end
            local list = labels(p)
            -- keyed Unsubscribe throws on a part with no hooks
            each(list, function(label) label:Subscribe(ui.Hook.ONCLICK, "click", clicked) end)()
            return each(list, function(label)
                label:Unsubscribe(ui.Hook.ONCLICK, "click")
                label:Subscribe(ui.Hook.ONCLICK, "click", clicked)
            end)
        end },
    } },
    { what = "100 labels found again", ways = {
        { "GetComponent with their ids", "ui.Interfaces#GetComponent", function(p)
            local ids = {}
            for i, label in ipairs(labels(p)) do ids[i] = { label.categoryID, label.dynamicID } end
            local area = id.Component.TOPLEVEL_V2__GAME_AREA
            return function()
                for _, at in ipairs(ids) do
                    local _ = ui.Interfaces:GetComponent(area, at[1], at[2]).x
                end
            end
        end },
        { "the game area found each time", "ui.Interfaces#GetComponent", function(p)
            labels(p)
            return function()
                for _ = 1, COUNT do
                    local _ = screen().x
                end
            end
        end },
        { "kept in a table", "ui.Text.new", function(p)
            local list = labels(p)
            return function()
                for _, label in ipairs(list) do
                    local _ = label.x
                end
            end
        end },
    } },
    { what = "100 labels resized", ways = {
        { "SetSize on each", "ui.Component#SetSize", function(p)
            return each(labels(p), function(label, n) label:SetSize(88 - n % 2, 18) end)
        end },
        { "SetSize on each, in parent percentages", "ui.Component#SetSize", function(p)
            return each(labels(p), function(label, n) label:SetSize(0, 0, 0.09 + n % 2 * 0.001, 0.08) end)
        end },
        { "labels in percentages, the layer resized", "ui.Component#SetSize", function(p)
            local layer = ui.Layer.new(p)
            layer:SetSize(900, 220)
            each(labels(layer), function(label) label:SetSize(0, 0, 0.09, 0.08) end)()
            return function(n) layer:SetSize(900 - n % 2, 220) end
        end },
    } },
    { what = "a panel of 100 labels kept on top", ways = {
        { "MoveToFront on the panel", "ui.Component#MoveToFront", function(p)
            local layer = ui.Layer.new(p)
            layer:SetSize(900, 220)
            labels(layer)
            return function() layer:MoveToFront() end
        end },
        { "MoveToFront on each label", "ui.Component#MoveToFront", function(p)
            return each(labels(p), function(label) label:MoveToFront() end)
        end },
    } },
    { what = "100 item names, every one changes item", ways = {
        { "Text SetAssociatedObject", "ui.Text#SetAssociatedObject", function(p)
            return each(labels(p), function(label, n)
                label:SetAssociatedObject(n % 2 == 0 and COINS or SWORD, n)
            end)
        end },
        { "content set to the name", "ui.Text.new", function(p)
            return each(labels(p), function(label, n)
                label.content = n % 2 == 0 and "Coins" or "Bronze sword"
            end)
        end },
    } },
}

--
-- single calls
--

local function plain(value)
    local kind = type(value)
    if value == nil or kind == "boolean" or kind == "number" or kind == "string" then return tostring(value) end
    return "an object"
end

local function outcome(fn)
    local got = table.pack(pcall(fn))
    if not got[1] then
        return "error: " .. tostring(got[2]):gsub("%s+", " ")
    end
    local out = {}
    for i = 2, got.n do out[#out + 1] = plain(got[i]) end
    return #out > 0 and table.concat(out, ", ") or "nothing back"
end

local function one()
    local label = ui.Text.new(panel())
    label:SetPos(10, 10)
    label:SetSize(80, 18)
    return label
end

local function hears(heard, name, stop)
    return function()
        heard[#heard + 1] = name
        return not stop
    end
end

local ANSWERS = {
    { "ui.Component#SetPos", "SetPos 30, 40: x, y now and a frame later", function(t)
        local label = one()
        label:SetPos(30, 40)
        local x, y = label.x, label.y
        t.frames(2)
        return x, y, label.x, label.y
    end },
    { "ui.Component#SetSize", "SetSize 50, 60: width, height now and a frame later", function(t)
        local label = one()
        label:SetSize(50, 60)
        local w, h = label.width, label.height
        t.frames(2)
        return w, h, label.width, label.height
    end },
    { "ui.Component#SetPos", "SetPos 0, 0, half, half of a 900 by 220 layer: x, y", function(t)
        local label = one()
        label:SetPos(0, 0, 0.5, 0.5)
        t.frames(2)
        return label.x, label.y
    end },
    { "ui.Component#SetSize", "SetSize 0, 0, half, half of a 900 by 220 layer: width, height", function(t)
        local label = one()
        label:SetSize(0, 0, 0.5, 0.5)
        t.frames(2)
        return label.width, label.height
    end },
    { "ui.Component#SetPos", "SetPos -50, -50: x, y", function(t)
        local label = one()
        label:SetPos(-50, -50)
        t.frames(2)
        return label.x, label.y
    end },
    { "ui.Component#SetSize", "SetSize 0, 0: width, height", function(t)
        local label = one()
        label:SetSize(0, 0)
        t.frames(2)
        return label.width, label.height
    end },
    { "ui.Component#Subscribe", "ONRESIZE from our own SetSize: heard now, heard 3 frames later", function(t)
        local label, heard = one(), {}
        label:Subscribe(ui.Hook.ONRESIZE, "a", hears(heard, "a"))
        label:SetSize(81, 19)
        local now = #heard
        t.frames(3)
        return now, #heard
    end },
    { "ui.Component#Subscribe", "one id subscribed twice, a then b: which ran", function(t)
        local label, heard = one(), {}
        label:Subscribe(ui.Hook.ONRESIZE, "x", hears(heard, "a"))
        label:Subscribe(ui.Hook.ONRESIZE, "x", hears(heard, "b"))
        label:SetSize(81, 19)
        t.frames(3)
        return table.concat(heard, " ")
    end },
    { "ui.Component#Subscribe", "two ids, the first returns false: which ran", function(t)
        local label, heard = one(), {}
        label:Subscribe(ui.Hook.ONRESIZE, "a", hears(heard, "a", true))
        label:Subscribe(ui.Hook.ONRESIZE, "b", hears(heard, "b"))
        label:SetSize(81, 19)
        t.frames(3)
        return table.concat(heard, " ")
    end },
    { "ui.Component#Subscribe", "no id, twice, a then b: which ran", function(t)
        local label, heard = one(), {}
        label:Subscribe(ui.Hook.ONRESIZE, hears(heard, "a"))
        label:Subscribe(ui.Hook.ONRESIZE, hears(heard, "b"))
        label:SetSize(81, 19)
        t.frames(3)
        return table.concat(heard, " ")
    end },
    { "ui.Component#Unsubscribe", "id a removed of a and b: back, which ran", function(t)
        local label, heard = one(), {}
        label:Subscribe(ui.Hook.ONRESIZE, "a", hears(heard, "a"))
        label:Subscribe(ui.Hook.ONRESIZE, "b", hears(heard, "b"))
        local back = outcome(function() return label:Unsubscribe(ui.Hook.ONRESIZE, "a") end)
        label:SetSize(81, 19)
        t.frames(3)
        return back, table.concat(heard, " ")
    end },
    { "ui.Component#Subscribe", "what Subscribe gives back", function()
        return one():Subscribe(ui.Hook.ONCLICK, "a", function() end)
    end },
    { "ui.Interfaces#GetComponent", "our label by its ids: found, the same object, its x", function()
        local label = one()
        local found = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA, label.categoryID, label.dynamicID)
        return found ~= nil, found == label, found and found.x
    end },
    { "ui.Interfaces#GetComponent", "the game area twice: the same object, rawequal", function()
        local a, b = screen(), screen()
        return a == b, rawequal(a, b)
    end },
    { "ui.Interfaces#GetComponent", "our label's ids after it is destroyed", function()
        local label = one()
        local category, dynamic = label.categoryID, label.dynamicID
        label:Destroy()
        return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA, category, dynamic)
    end },
    { "ui.Component#MoveToFront", "what MoveToFront gives back", function()
        return one():MoveToFront()
    end },
    { "ui.Component#Destroy", "what Destroy gives back", function()
        return one():Destroy()
    end },
}

local REFUSALS = {
    { "ui.Component#SetPos", "x and y not given", function() return one():SetPos() end },
    { "ui.Component#SetPos", "x as text", function() return one():SetPos("a", 1) end },
    { "ui.Component#SetPos", "1.6, 2.4: x, y after", function(t)
        local label = one()
        label:SetPos(1.6, 2.4)
        t.frames(2)
        return label.x, label.y
    end },
    { "ui.Component#SetPos", "100000, 100000: x, y after", function(t)
        local label = one()
        label:SetPos(100000, 100000)
        t.frames(2)
        return label.x, label.y
    end },
    { "ui.Component#SetSize", "-10, -10: width, height after", function(t)
        local label = one()
        label:SetSize(-10, -10)
        t.frames(2)
        return label.width, label.height
    end },
    { "ui.Component#Subscribe", "a number where the function goes", function()
        return one():Subscribe(ui.Hook.ONCLICK, "a", 5)
    end },
    { "ui.Component#Subscribe", "no hook", function() return one():Subscribe(nil, "a", function() end) end },
    { "ui.Component#Unsubscribe", "an id never subscribed", function()
        return one():Unsubscribe(ui.Hook.ONCLICK, "never")
    end },
    { "ui.Component#Unsubscribe", "no id, nothing subscribed", function()
        return one():Unsubscribe(ui.Hook.ONCLICK)
    end },
    { "ui.Interfaces#GetComponent", "0", function() return ui.Interfaces:GetComponent(0) end },
    { "ui.Interfaces#GetComponent", "2147483647", function() return ui.Interfaces:GetComponent(2147483647) end },
    { "ui.Interfaces#GetComponent", "-1", function() return ui.Interfaces:GetComponent(-1) end },
    -- a destroyed part may read freed memory
    { "ui.Component#Destroy", "destroyed twice", function()
        local label = one()
        label:Destroy()
        return label:Destroy()
    end },
    { "ui.Component#Destroy", "x read after Destroy", function()
        local label = one()
        label:Destroy()
        return label.x
    end },
    { "ui.Component#SetPos", "SetPos after Destroy", function()
        local label = one()
        label:Destroy()
        return label:SetPos(5, 5)
    end },
    { "ui.Component#MoveToFront", "MoveToFront after Destroy", crashed = true, function()
        local label = one()
        label:Destroy()
        return label:MoveToFront()
    end },
    { "ui.Component#Subscribe", "Subscribe after Destroy", crashed = true, function()
        local label = one()
        label:Destroy()
        return label:Subscribe(ui.Hook.ONCLICK, "a", function() end)
    end },
}

-- callbacks one part can hold
local function handlers(t, n)
    local label, heard = one(), 0
    local function counted()
        heard = heard + 1
        return true
    end
    local kb = t.garbage(function()
        for i = 1, n do label:Subscribe(ui.Hook.ONRESIZE, "h" .. i, counted) end
    end)
    label:SetSize(81, 19)
    t.frames(3)
    t.say("limit", "ui.Component#Subscribe", "handlers on one part", ("fine at %d: %d ran on one resize, %.0f KB to add"):format(n,
        heard, kb))
end

function components.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    for _, probe in ipairs(ANSWERS) do
        safe[#safe + 1] = { name = "components, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("answer", probe[1], probe[2], outcome(function() return probe[3](t) end))
        end }
    end
    for _, n in ipairs({ 100, 1000 }) do
        risky[#risky + 1] = { name = n .. " handlers on one part", run = function() handlers(t, n) end }
    end
    for _, probe in ipairs(REFUSALS) do
        risky[#risky + 1] = { name = "refused, " .. probe[1] .. ": " .. probe[2], crashed = probe.crashed, run = function()
            t.say("refuse", probe[1], probe[2], outcome(function() return probe[3](t) end))
        end }
    end
    return safe, risky
end

return components
