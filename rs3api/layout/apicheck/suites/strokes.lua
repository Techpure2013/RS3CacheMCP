-- Canvas lines, triangles, sprites and boxes

local ways = require("ways")
local timing = require("timing")

local strokes = { name = "strokes" }

local AREA = id.Component.TOPLEVEL_V2__GAME_AREA
local WHITE, RED = 0xffffffff, 0xff0000ff
local SPRITE = id.Sprite.AIF_PAGINATION_BUTTONS_3
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 220)
    root.clickthrough = true
    return root
end

function strokes.clear()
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

-- spot i of 100 on the sheet
local function spot(i)
    i = (i - 1) % 100
    return i % 10 * 90, i // 10 * 22
end

local DRAW = {
    { "ui.Canvas#AddLine", function(c, i)
        local x, y = spot(i)
        c:AddLine(x, y, x + 80, y + 18, 1, WHITE)
    end },
    { "ui.Canvas#AddTriangle", function(c, i)
        local x, y = spot(i)
        c:AddTriangle(x, y + 18, x + 40, y, x + 80, y + 18, WHITE)
    end },
    { "ui.Canvas#AddSprite", function(c, i)
        local x, y = spot(i)
        c:AddSprite(x, y, 18, 18, SPRITE, WHITE)
    end },
}

-- n shapes written after a Clear, a frame
local function perFrame(t, draw, n)
    local api, add = draw[1], draw[2]
    local c = sheet(panel())
    local function run()
        c:Clear()
        for i = 1, n do add(c, i) end
    end
    local function load() timing.spin(t.clock.load) end
    t.frames(10)
    local kb = t.garbage(run)
    local ms, err = t.clock.compare(load, function()
        load()
        run()
    end)
    t.say("limit", api, "written after a Clear in one frame", ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n,
        timing.text(ms, err), kb))
end

-- 100 framed boxes, redrawn each change
local function boxes(draw)
    return function(p)
        local c = sheet(p)
        return function(n)
            c:Clear()
            for i = 1, 100 do
                local x, y = spot(i)
                draw(c, x, y, n % 2 == 0 and WHITE or RED)
            end
        end
    end
end

local JOBS = {
    { what = "100 box outlines, colour changes", ways = {
        { "AddOutline", "ui.Canvas#AddOutline", boxes(function(c, x, y, rgba)
            c:AddOutline(x, y, 80, 18, 1, rgba)
        end) },
        { "4 AddLine", "ui.Canvas#AddLine", boxes(function(c, x, y, rgba)
            c:AddLine(x, y, x + 80, y, 1, rgba)
            c:AddLine(x + 80, y, x + 80, y + 18, 1, rgba)
            c:AddLine(x + 80, y + 18, x, y + 18, 1, rgba)
            c:AddLine(x, y + 18, x, y, 1, rgba)
        end) },
        { "4 thin AddRectangle", "ui.Canvas#AddRectangle", boxes(function(c, x, y, rgba)
            c:AddRectangle(x, y, 80, 1, rgba)
            c:AddRectangle(x, y + 17, 80, 1, rgba)
            c:AddRectangle(x, y, 1, 18, rgba)
            c:AddRectangle(x + 79, y, 1, 18, rgba)
        end) },
    } },
    { what = "100 filled boxes, colour changes", ways = {
        { "AddRectangle", "ui.Canvas#AddRectangle", boxes(function(c, x, y, rgba)
            c:AddRectangle(x, y, 80, 18, rgba)
        end) },
        { "2 AddTriangle", "ui.Canvas#AddTriangle", boxes(function(c, x, y, rgba)
            c:AddTriangle(x, y, x + 80, y, x, y + 18, rgba)
            c:AddTriangle(x + 80, y, x + 80, y + 18, x, y + 18, rgba)
        end) },
        { "AddSprite, a solid sprite tinted", "ui.Canvas#AddSprite", boxes(function(c, x, y, rgba)
            c:AddSprite(x, y, 80, 18, SPRITE, rgba)
        end) },
    } },
}

local function counted(add)
    return function()
        local c = sheet(panel())
        add(c)
        return c.numElements
    end
end

local ANSWERS = {
    { "ui.Canvas#AddRectangle", "rgba and Vector4 colour: numElements", counted(function(c)
        c:AddRectangle(0, 0, 10, 10, WHITE)
        c:AddRectangle(20, 0, 10, 10, Vector4.new(1, 0, 0, 1))
    end) },
    { "ui.Canvas#AddLine", "thickness 1 and 3.5: numElements", counted(function(c)
        c:AddLine(0, 0, 50, 50, 1, WHITE)
        c:AddLine(0, 50, 50, 0, 3.5, WHITE)
    end) },
    { "ui.Canvas#AddTriangle", "clockwise and anticlockwise: numElements", counted(function(c)
        c:AddTriangle(0, 0, 40, 0, 0, 40, WHITE)
        c:AddTriangle(0, 0, 0, 40, 40, 0, WHITE)
    end) },
    { "ui.Canvas#AddSprite", "a sprite id with rgba: numElements", counted(function(c)
        c:AddSprite(0, 0, 18, 18, SPRITE, WHITE)
    end) },
}

local REFUSALS = {
    { "ui.Canvas#AddLine", "thickness 0", counted(function(c) c:AddLine(0, 0, 50, 50, 0, WHITE) end) },
    { "ui.Canvas#AddLine", "a point, start = end", counted(function(c) c:AddLine(5, 5, 5, 5, 1, WHITE) end) },
    { "ui.Canvas#AddTriangle", "all three points on a line", counted(function(c)
        c:AddTriangle(0, 0, 10, 10, 20, 20, WHITE)
    end) },
    { "ui.Canvas#AddRectangle", "negative width, -10", counted(function(c) c:AddRectangle(50, 0, -10, 10, WHITE) end) },
    { "ui.Canvas#AddSprite", "sprite id -1", counted(function(c) c:AddSprite(0, 0, 18, 18, -1, WHITE) end) },
}

local function probes(t, list, box, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], ways.outcome(probe[3]))
        end }
    end
end

function strokes.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    probes(t, ANSWERS, "answer", safe)
    for _, draw in ipairs(DRAW) do
        for _, n in ipairs({ 1000, 5000 }) do
            risky[#risky + 1] = { name = ("%s, %d in one frame"):format(draw[1], n), run = function()
                perFrame(t, draw, n)
            end }
        end
    end
    probes(t, REFUSALS, "refuse", risky)
    return safe, risky
end

return strokes
