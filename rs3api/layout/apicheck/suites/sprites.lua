-- Sprites: pictures, item icons, tints and counts

local ways = require("ways")
local ITEMS = require("suites/item_ids")

local sprites = { name = "sprites" }

local COUNT, COLUMNS, SHOWN = 100, 20, 500
local COINS, SWORD = 995, 1277
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 300)
    root.clickthrough = true
    return root
end

function sprites.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function spot(i)
    i = (i - 1) % 500
    return i % COLUMNS * 44, i // COLUMNS * 12
end

local function icons(parent, count, setup)
    local list = {}
    for i = 1, count or COUNT do
        local icon = ui.Sprite.new(parent)
        icon:SetPos(spot(i))
        icon:SetSize(36, 32)
        if setup then setup(icon, i) else icon.spriteID = id.Sprite.AIF_PAGINATION_BUTTONS_3 end
        list[i] = icon
    end
    return list
end

local function each(list, fn)
    return function(n)
        for i, icon in ipairs(list) do fn(icon, n, i) end
    end
end

local function item(icon) icon:SetAssociatedObject(COINS) end

local function still(setup)
    return function(p)
        icons(p, SHOWN, setup)
        return ways.toggle(function(shown) p.hidden = not shown end)
    end
end

local LIGHT, DARK = Vector4.new(1, 1, 1, 1), Vector4.new(0.4, 0.4, 0.4, 1)

local JOBS = {
    { what = "100 item icons, every one changes item", ways = {
        { "SetAssociatedObject", "ui.Sprite#SetAssociatedObject", function(p)
            return each(icons(p, nil, item), function(icon, n)
                icon:SetAssociatedObject(n % 2 == 0 and COINS or SWORD)
            end)
        end },
        { "associatedObjectID set", "ui.Sprite.new", function(p)
            return each(icons(p, nil, item), function(icon, n)
                icon.associatedObjectID = n % 2 == 0 and COINS or SWORD
            end)
        end },
        { "destroy each and make it again", "ui.Sprite.new, ui.Sprite#SetAssociatedObject", function(p)
            local list = icons(p, nil, item)
            return function(n)
                for i, icon in ipairs(list) do
                    icon:Destroy()
                    icon = ui.Sprite.new(p)
                    icon:SetPos(spot(i))
                    icon:SetSize(36, 32)
                    icon:SetAssociatedObject(n % 2 == 0 and COINS or SWORD)
                    list[i] = icon
                end
            end
        end, most = 16 },
    } },
    { what = "100 icons, every one changes picture", ways = {
        { "spriteID set", "ui.Sprite.new", function(p)
            return each(icons(p), function(icon, n)
                icon.spriteID = n % 2 == 0 and id.Sprite.AIF_PAGINATION_BUTTONS_3 or id.Sprite.AIF_PAGINATION_BUTTONS_4
            end)
        end },
        { "two icons each, one hidden", "ui.Sprite.new", function(p)
            local a = icons(p)
            local b = icons(p, nil, function(icon) icon.spriteID = id.Sprite.AIF_PAGINATION_BUTTONS_4 end)
            return function(n)
                for i = 1, COUNT do
                    a[i].hidden = n % 2 == 1
                    b[i].hidden = n % 2 == 0
                end
            end
        end },
    } },
    { what = "100 icons, every one changes tint", ways = {
        { "colour, a new Vector4 each", "ui.Sprite.new", function(p)
            return each(icons(p), function(icon, n)
                local v = n % 2 == 0 and 1 or 0.4
                icon.colour = Vector4.new(v, v, v, 1)
            end)
        end },
        { "colour, two Vector4s kept", "ui.Sprite.new", function(p)
            return each(icons(p), function(icon, n) icon.colour = n % 2 == 0 and LIGHT or DARK end)
        end },
        { "rgba", "ui.Sprite.new", function(p)
            return each(icons(p), function(icon, n) icon.rgba = n % 2 == 0 and 0xFFFFFFFF or 0x666666FF end)
        end },
    } },
    { what = "100 item stacks, every one changes count", ways = {
        { "associatedObjectQuantity set", "ui.Sprite.new", function(p)
            return each(icons(p, nil, function(icon)
                item(icon)
                icon.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.ALWAYS
            end), function(icon, n) icon.associatedObjectQuantity = n end)
        end },
        { "a label beside each, content set", "ui.Text.new", function(p)
            local labels = {}
            icons(p, nil, item)
            for i = 1, COUNT do
                labels[i] = ui.Text.new(p)
                local x, y = spot(i)
                labels[i]:SetPos(x, y + 20)
                labels[i]:SetSize(36, 12)
            end
            return each(labels, function(label, n) label.content = tostring(n) end)
        end },
    } },
    { what = "on screen, nothing changes", shown = true, ways = {
        { "500 built-in sprites", "ui.Sprite.new", still() },
        { "500 item icons, one item", "ui.Sprite#SetAssociatedObject", still(item) },
        { "500 item icons, 500 items", "ui.Sprite#SetAssociatedObject", still(function(icon, i)
            icon:SetAssociatedObject(ITEMS[i])
        end) },
        { "500 item icons, counts shown", "ui.Sprite#SetAssociatedObject", still(function(icon, i)
            icon:SetAssociatedObject(ITEMS[i])
            icon.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.ALWAYS
            icon.associatedObjectQuantity = i * 1000
        end) },
    } },
}

--
-- single calls
--

local function plain(value)
    local kind = type(value)
    if value == nil or kind == "boolean" or kind == "number" or kind == "string" then return tostring(value) end
    return kind == "table" and "a table" or "an object"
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
    local icon = ui.Sprite.new(panel())
    icon:SetSize(36, 32)
    return icon
end

local ANSWERS = {
    { "ui.Sprite.new", "as made: spriteID, associatedObjectID, quantity", function()
        local icon = one()
        return icon.spriteID, icon.associatedObjectID, icon.associatedObjectQuantity
    end },
    { "ui.Sprite#SetAssociatedObject", "SetAssociatedObject(995): associatedObjectID, spriteID, quantity", function()
        local icon = one()
        icon:SetAssociatedObject(COINS)
        return icon.associatedObjectID, icon.spriteID, icon.associatedObjectQuantity
    end },
    { "ui.Sprite.new", "associatedObjectID = 4151, then quantity = 5: id, quantity", function()
        local icon = one()
        icon.associatedObjectID = 4151
        icon.associatedObjectQuantity = 5
        return icon.associatedObjectID, icon.associatedObjectQuantity
    end },
    { "ui.Sprite.new", "spriteID set, then an item: spriteID, associatedObjectID", function()
        local icon = one()
        icon.spriteID = id.Sprite.AIF_PAGINATION_BUTTONS_3
        icon:SetAssociatedObject(COINS)
        return icon.spriteID, icon.associatedObjectID
    end },
    { "ui.Sprite.new", "rotationDegrees 90: rotationRadians", function()
        local icon = one()
        icon.rotationDegrees = 90
        return icon.rotationRadians
    end },
    { "ui.Sprite#GetConfigCopy", "GetConfigCopy: what, rgba, alpha", function()
        local icon = one()
        icon.rgba = 0x11223344
        local copy = icon:GetConfigCopy()
        return copy, copy and copy.rgba, copy and copy.alpha
    end },
    { "ui.Sprite#GetConfigCopy", "GetConfigCopy twice: the same table", function()
        local icon = one()
        return rawequal(icon:GetConfigCopy(), icon:GetConfigCopy())
    end },
}

local REFUSALS = {
    { "ui.Sprite#SetAssociatedObject", "a quantity too", function() return one():SetAssociatedObject(COINS, 5) end },
    { "ui.Sprite#SetAssociatedObject", "-1: associatedObjectID after", function()
        local icon = one()
        icon:SetAssociatedObject(COINS)
        icon:SetAssociatedObject(-1)
        return icon.associatedObjectID
    end },
    { "ui.Sprite#SetAssociatedObject", "99999999: associatedObjectID after", function()
        local icon = one()
        icon:SetAssociatedObject(99999999)
        return icon.associatedObjectID
    end },
    { "ui.Sprite.new", "spriteID -1: spriteID after", function()
        local icon = one()
        icon.spriteID = -1
        return icon.spriteID
    end },
    { "ui.Sprite.new", "spriteID 99999999: spriteID after", function()
        local icon = one()
        icon.spriteID = 99999999
        return icon.spriteID
    end },
    { "ui.Sprite.new", "associatedObjectQuantity -5: after", function()
        local icon = one()
        icon:SetAssociatedObject(COINS)
        icon.associatedObjectQuantity = -5
        return icon.associatedObjectQuantity
    end },
}

-- different items at once, the drop log case
local function distinct(t, n)
    local p = panel()
    local kept
    kept = t.kept(function()
        for i = 1, n do
            local icon = ui.Sprite.new(p)
            icon:SetPos((i - 1) % 25 * 36, (i - 1) // 25 % 25 * 12)
            icon:SetSize(36, 32)
            icon:SetAssociatedObject(ITEMS[i])
            if i % 250 == 0 then t.frames(1) end
        end
    end)
    t.frames(10)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", "ui.Sprite.new, ui.Sprite#SetAssociatedObject", "different item icons on screen",
        ("fine at %d: %s a frame, %s under load, keeps %.0f KB"):format(n, ms, busy, kept))
end

function sprites.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    for _, probe in ipairs(ANSWERS) do
        safe[#safe + 1] = { name = "sprites, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("answer", probe[1], probe[2], outcome(probe[3]))
        end }
    end
    for _, n in ipairs({ 500, 1000, 2000 }) do
        risky[#risky + 1] = { name = n .. " different item icons", run = function() distinct(t, n) end }
    end
    for _, probe in ipairs(REFUSALS) do
        risky[#risky + 1] = { name = "refused, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("refuse", probe[1], probe[2], outcome(probe[3]))
        end }
    end
    return safe, risky
end

return sprites
