-- Drawing on the window layer: labels, boxes and canvases

local ways = require("ways")

local drawing = { name = "drawing" }

local COUNT = 100
local COLUMNS = 10
-- enough to show in a frame time
local SHOWN = 500
local SETTLE = 10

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

function drawing.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function spot(i)
    i = (i - 1) % COUNT
    return i % COLUMNS * 90, i // COLUMNS * 20
end

local WHITE = Vector4.new(1, 1, 1, 1)
local DARK = Vector4.new(0.1, 0.1, 0.1, 0.8)
local FONT = id.Font.MUSEO_SANS_13PT_REGULAR

-- a new text for every n
local function word(i, n)
    return "Item " .. (i + (n or 0)) % 1000
end

local function place(label, i, n)
    local x, y = spot(i)
    label:SetPos(x, y)
    label:SetSize(88, 18)
    label.font = FONT
    label.colour = WHITE
    label.content = word(i, n)
end

local function labels(parent, count)
    local list = {}
    for i = 1, count or COUNT do
        list[i] = ui.Text.new(parent)
        place(list[i], i)
    end
    return list
end

local function canvas(parent, x, y, w, h)
    local c = ui.Canvas.new(parent)
    c:SetPos(x, y)
    c:SetSize(w, h)
    return c
end

local function write(c, from, to, dy, n)
    c:Clear()
    for i = from, to do
        local x, y = spot(i)
        c:AddText(x, y - dy, word(i, n), FONT, 0xffffffff)
    end
end

local function rectangles(parent, count)
    local list = {}
    for i = 1, count or COUNT do
        local box = ui.Rectangle.new(parent)
        box:SetPos(spot(i))
        box:SetSize(80, 16)
        box.fill = true
        box.colour = DARK
        list[i] = box
    end
    return list
end

local function fill(c, n, count)
    c:Clear()
    for i = 1, count or COUNT do
        local x, y = spot(i)
        c:AddRectangle(x, y, 80, 16, n % 2 == 0 and 0x1a1a1acc or 0xffffffff)
    end
end

local function still(build)
    return function(p)
        build(p, SHOWN)
        return ways.toggle(function(shown) p.hidden = not shown end)
    end
end

-- make() returns the change, given a new n each time
local JOBS = {
    { what = "100 labels, every one changes", ways = {
        { "destroy each and make it again", "ui.Text.new, ui.Component#Destroy", function(p)
            local list = labels(p)
            return function()
                for _, label in ipairs(list) do label:Destroy() end
                list = labels(p)
            end
        end, most = 16 },
        { "DeleteAll and make them again", "ui.Text.new, ui.ComponentCollection#DeleteAll", function(p)
            labels(p)
            return function()
                p:DeleteAll()
                labels(p)
            end
        end, most = 16 },
        { "keep them, set everything again", "ui.Component#SetPos, ui.Component#SetSize", function(p)
            local list = labels(p)
            return function(n)
                for i, label in ipairs(list) do place(label, i, n) end
            end
        end },
        { "keep them, set the text only", "ui.Text.new", function(p)
            local list = labels(p)
            return function(n)
                for i, label in ipairs(list) do label.content = word(i, n) end
            end
        end },
        { "one canvas, cleared and drawn again", "ui.Canvas.new, ui.Canvas#Clear, ui.Canvas#AddText", function(p)
            local c = canvas(p, 0, 0, 900, 220)
            write(c, 1, COUNT, 0)
            return function(n) write(c, 1, COUNT, 0, n) end
        end },
    } },
    { what = "100 labels, one changes", ways = {
        { "set all 100 texts", "ui.Text.new", function(p)
            local list = labels(p)
            return function(n)
                for i, label in ipairs(list) do label.content = i == 1 and word(1, n) or "Item" end
            end
        end },
        { "one canvas, all drawn again", "ui.Canvas#Clear, ui.Canvas#AddText", function(p)
            local c = canvas(p, 0, 0, 900, 220)
            write(c, 1, COUNT, 0)
            return function(n) write(c, 1, COUNT, 0, n) end
        end },
        { "a canvas a row, one drawn again", "ui.Canvas#Clear, ui.Canvas#AddText", function(p)
            local rows = {}
            for r = 1, COUNT // COLUMNS do
                rows[r] = canvas(p, 0, (r - 1) * 20, 900, 20)
                write(rows[r], (r - 1) * COLUMNS + 1, r * COLUMNS, (r - 1) * 20)
            end
            return function(n) write(rows[1], 1, COLUMNS, 0, n) end
        end },
        { "set the one that changed", "ui.Text.new", function(p)
            local list = labels(p)
            return function(n) list[1].content = word(1, n) end
        end },
    } },
    { what = "a panel of 100 labels, hidden and shown", ways = {
        { "destroy it and make it again", "ui.Component#Destroy, ui.Layer.new", function(p)
            local layer
            local function build()
                layer = ui.Layer.new(p)
                layer:SetSize(900, 220)
                labels(layer)
            end
            build()
            return function()
                layer:Destroy()
                build()
            end
        end, most = 16 },
        { "hidden on and off", "ui.Layer.new", function(p)
            local layer = ui.Layer.new(p)
            layer:SetSize(900, 220)
            labels(layer)
            return function(n) layer.hidden = n % 2 == 1 end
        end },
    } },
    { what = "100 labels, all moved", ways = {
        { "move each label", "ui.Component#SetPos", function(p)
            local list = labels(p)
            return function(n)
                for i, label in ipairs(list) do
                    local x, y = spot(i)
                    label:SetPos(x + n % 2, y)
                end
            end
        end },
        { "move the layer they are on", "ui.Component#SetPos", function(p)
            local layer = ui.Layer.new(p)
            layer:SetSize(900, 220)
            labels(layer)
            return function(n) layer:SetPos(n % 2, 0) end
        end },
    } },
    { what = "100 boxes, every one changes colour", ways = {
        { "a rectangle part each", "ui.Rectangle.new", function(p)
            local list = rectangles(p)
            return function(n)
                local colour = n % 2 == 0 and DARK or WHITE
                for _, box in ipairs(list) do box.colour = colour end
            end
        end },
        { "one canvas", "ui.Canvas#AddRectangle", function(p)
            local c = canvas(p, 0, 0, 900, 220)
            fill(c, 0)
            return function(n) fill(c, n) end
        end },
    } },
    { what = "on screen, nothing changes", shown = true, ways = {
        { "500 labels", "ui.Text.new", still(labels) },
        { "500 texts on one canvas", "ui.Canvas.new, ui.Canvas#AddText", still(function(p, count)
            write(canvas(p, 0, 0, 900, 220), 1, count, 0)
        end) },
        { "500 rectangle parts", "ui.Rectangle.new", still(rectangles) },
        { "500 boxes on one canvas", "ui.Canvas.new, ui.Canvas#AddRectangle", still(function(p, count)
            fill(canvas(p, 0, 0, 900, 220), 0, count)
        end) },
    } },
}

-- well under the 4096 a player's client refused at
local function parts(t, n)
    local p = panel()
    local list = {}
    while #list < n do
        for _ = 1, 100 do
            local part = ui.Rectangle.new(p)
            part:SetPos(#list % 890, #list % 210)
            part:SetSize(6, 6)
            part.fill = true
            list[#list + 1] = part
        end
        t.frames(1)
    end
    t.frames(SETTLE)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", "ui.Rectangle.new", "parts on one screen", ("fine at %d: %s a frame, %s under load"):format(n, ms, busy))
end

-- a first id above 0 is another plugin's part
local function hosts(t)
    local here = ui.Layer.new(screen())
    local there = ui.Layer.new(ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM))
    t.say("answer", "ui.Layer.new", "first id on two hosts", ("game area %d, build layer %d"):format(here.dynamicID,
        there.dynamicID))
    here:Destroy()
    there:Destroy()
end

local function numbering(t)
    local function make(parent) return ui.Layer.new(parent or screen()) end
    local a, b, c = make(), make(), make()
    local had = b.dynamicID
    b:Destroy()
    b = make()
    local same, newest = b.dynamicID, nil
    t.say("answer", "ui.Layer.new, ui.Component#Destroy", "middle of three replaced, same frame",
        ("ids %d, %d, %d: had %d, got %d"):format(a.dynamicID, had, c.dynamicID, had, same))
    b:Destroy()
    t.frames(2)
    b = make()
    local later = b.dynamicID
    b:Destroy()
    newest = make()
    local top = newest.dynamicID
    newest:Destroy()
    newest = make()
    local child = make(a)
    t.say("answer", "ui.Layer.new, ui.Component#Destroy", "replaced frames later, then the newest",
        ("had %d, got %d; had %d, got %d; a child of %d got %d"):format(same, later, top, newest.dynamicID,
            a.dynamicID, child.dynamicID))
    for _, part in ipairs({ newest, c, a }) do part:Destroy() end
end

-- 20000 is ten times a busy plugin
local function boxes(t, n)
    local p = panel()
    local c = canvas(p, 0, 0, 900, 220)
    local kb = t.garbage(function()
        for i = 1, n do
            c:AddRectangle(i % 890, i % 210, 6, 6, 0x1a1a1acc)
        end
    end)
    t.frames(SETTLE)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", "ui.Canvas#AddRectangle", "boxes on one canvas",
        ("fine at %d: %s a frame, %s under load, %.0f KB to draw"):format(n, ms, busy, kb))
end

function drawing.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    table.insert(safe, 1, { name = "id numbering", run = function() numbering(t) end })
    local function add(name, run)
        risky[#risky + 1] = { name = name, run = run }
    end
    add("ids on two hosts", function() hosts(t) end)
    for _, n in ipairs({ 1000, 2000 }) do
        add(n .. " parts", function() parts(t, n) end)
    end
    for _, n in ipairs({ 5000, 20000 }) do
        add(n .. " boxes on one canvas", function() boxes(t, n) end)
    end
    return safe, risky
end

return drawing
