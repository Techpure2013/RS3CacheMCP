-- One-axis setters, margins, panels, group boxes, scrolling and op cursors

local ways = require("ways")
local timing = require("timing")

local layout = { name = "layout" }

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

function layout.clear()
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

local function each(list, fn)
    return function(n)
        for i = 1, #list do fn(list[i], n) end
    end
end

-- each setup returns call(n)
local CALLS = {
    { "ui.Component#SetY", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetY(i % 2) end
        end
    end },
    { "ui.Component#SetWidth", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetWidth(88 - i % 2) end
        end
    end },
    { "ui.Component#SetHeight", function(p)
        local list = labels(p)
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:SetHeight(18 - i % 2) end
        end
    end },
    { "ui.ComponentCollection#SetScrollPos", function(p)
        p:SetScrollSize(900, 2000)
        return function(n)
            for i = 1, n do p:SetScrollPos(0, i % 100) end
        end
    end },
    { "ui.ComponentOpConfig#SetOpCursor", function(p)
        local ops = label(p, 1).opConfig
        return function(n)
            for i = 1, n do ops:SetOpCursor(0, i % 2) end
        end
    end },
    { "ui.TextData#AlignTo", function(p)
        local list = labels(p)
        local modes = { ui.AlignMode.TOPLEFT, ui.AlignMode.CENTRE }
        return function(n)
            for i = 1, n do list[i % COUNT + 1]:AlignTo(modes[i % 2 + 1]) end
        end
    end },
    { "ui.Margin.new", function()
        return function(n)
            for i = 1, n do ui.Margin.new(i % 8) end
        end
    end },
    { "ui.ComponentCollection#GetChild", function(p)
        local ids = {}
        for i, l in ipairs(labels(p)) do ids[i] = { l.categoryID, l.dynamicID } end
        return function(n)
            for i = 1, n do
                local at = ids[i % COUNT + 1]
                p:GetChild(at[1], at[2])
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
    Panel = function(p) return ui.Panel.new(p) end,
    GroupBox = function(p) return ui.GroupBox.new(p) end,
}

-- n made and destroyed every frame
local function churn(t, kind, n)
    local make, p = MAKERS[kind], panel()
    local function load() timing.spin(t.clock.load) end
    local function once()
        local list = {}
        for i = 1, n do list[i] = make(p) end
        for i = 1, n do list[i]:Destroy() end
    end
    t.frames(10)
    local kb = t.garbage(once)
    local ms, err = t.clock.compare(load, function()
        load()
        once()
    end)
    t.say("limit", ("ui.%s.new, ui.Component#Destroy"):format(kind), kind .. " parts made and destroyed in one frame",
        ("fine at %d: %s a frame, %.0f KB garbage a frame"):format(n, timing.text(ms, err), kb))
end

local JOBS = {
    { what = "100 labels moved down 1", ways = {
        { "SetPos(x, y)", "ui.Component#SetPos", function(p)
            return each(labels(p), function(l, n) l:SetPos(l.x, n % 11 * 20) end)
        end },
        { "SetY(y)", "ui.Component#SetY", function(p)
            return each(labels(p), function(l, n) l:SetY(n % 11 * 20) end)
        end },
    } },
    { what = "100 labels' width changed", ways = {
        { "SetSize(w, h)", "ui.Component#SetSize", function(p)
            return each(labels(p), function(l, n) l:SetSize(80 + n % 8, 18) end)
        end },
        { "SetWidth(w)", "ui.Component#SetWidth", function(p)
            return each(labels(p), function(l, n) l:SetWidth(80 + n % 8) end)
        end },
    } },
    { what = "100 labels in a column, the gap changed", ways = {
        { "a Panel, spacing written", "ui.Panel.new", function(p)
            local column = ui.Panel.new(p)
            column:SetSize(90, 220)
            column.isVertical = true
            for i = 1, COUNT do
                local l = ui.Text.new(column)
                l:SetSize(88, 2)
                l.content = "Item " .. i
            end
            return function(n) column.spacing = n % 2 end
        end },
        { "a Layer, SetY on each", "ui.Component#SetY", function(p)
            local list = {}
            for i = 1, COUNT do
                list[i] = ui.Text.new(p)
                list[i]:SetSize(88, 2)
                list[i].content = "Item " .. i
            end
            return function(n)
                local gap = n % 2
                for i, l in ipairs(list) do l:SetY((i - 1) * (2 + gap)) end
            end
        end },
    } },
}

local function one()
    return label(panel(), 1)
end

local function pos(l) return ("%g,%g %gx%g"):format(l.x, l.y, l.width, l.height) end

local ANSWERS = {
    { "ui.Component#SetY", "SetY(10), (10, 0.5), (10, 0, 0.5) in a 220 high parent", function(t)
        local l, got = one(), {}
        for i, args in ipairs({ { 10 }, { 10, 0.5 }, { 10, 0, 0.5 } }) do
            l:SetY(table.unpack(args))
            t.frames(1)
            got[i] = pos(l)
        end
        return table.concat(got, "; ")
    end },
    { "ui.Component#SetWidth", "SetWidth(50), (50, 0.5); SetHeight(10), (10, 0.5)", function(t)
        local l, got = one(), {}
        for i, set in ipairs({
            function() l:SetWidth(50) end, function() l:SetWidth(50, 0.5) end,
            function() l:SetHeight(10) end, function() l:SetHeight(10, 0.5) end,
        }) do
            set()
            t.frames(1)
            got[i] = pos(l)
        end
        return table.concat(got, "; ")
    end },
    { "ui.Margin.new", "(), (4), (1, 2, 3, 4): left top right bottom", function()
        local got = {}
        for i, m in ipairs({ ui.Margin.new(), ui.Margin.new(4), ui.Margin.new(1, 2, 3, 4) }) do
            got[i] = ("%d %d %d %d"):format(m.left, m.top, m.right, m.bottom)
        end
        return table.concat(got, "; ")
    end },
    { "ui.Panel.new", "3 labels, vertical then horizontal, spacing 4: positions", function(t)
        local column = ui.Panel.new(panel())
        column:SetSize(300, 200)
        local list = {}
        for i = 1, 3 do
            list[i] = ui.Text.new(column)
            list[i]:SetSize(40, 10)
        end
        local made = ("as made isVertical %s spacing %d"):format(tostring(column.isVertical), column.spacing)
        column.isVertical, column.spacing = true, 4
        t.frames(2)
        local down = pos(list[1]) .. " | " .. pos(list[2]) .. " | " .. pos(list[3])
        column.isVertical = false
        t.frames(2)
        local across = pos(list[1]) .. " | " .. pos(list[2]) .. " | " .. pos(list[3])
        return ("%s; down %s; across %s"):format(made, down, across)
    end },
    { "ui.GroupBox.new", "as made: header height, width, offsets, align, margin", function()
        local g = ui.GroupBox.new(panel())
        local m = g.contentMargin
        return ("%d %d %d %d %s; margin %d %d %d %d"):format(g.headerHeight, g.headerWidth, g.headerOffsetX,
            g.headerOffsetY, tostring(g.headerAlignment), m.left, m.top, m.right, m.bottom)
    end },
    { "ui.ComponentCollection#SetScrollSize", "as made, then (900, 1000), then SetScrollPos(0, 300)", function(t)
        local p = panel()
        local function now()
            return ("%s %gx%g at %g,%g"):format(tostring(p.scrollable), p.scrollWidth, p.scrollHeight, p.scrollX, p.scrollY)
        end
        local made = now()
        p:SetScrollSize(900, 1000)
        t.frames(1)
        local sized = now()
        p:SetScrollPos(0, 300)
        t.frames(1)
        return ("%s; %s; %s"):format(made, sized, now())
    end },
    { "ui.ComponentOpConfig#SetOpCursor", "a label: count, SetOpCursor(0, 5), ClearOpCursors", function()
        local ops = one().opConfig
        local made = ops.numOpCursors
        ops:SetOpCursor(0, 5)
        local set = ("%d, cursor 0 = %s"):format(ops.numOpCursors, ways.outcome(function() return ops:GetOpCursor(0) end))
        ops:ClearOpCursors()
        return ("%d; %s; cleared %d"):format(made, set, ops.numOpCursors)
    end },
    { "ui.TextData#AlignTo", "AlignTo(CENTRE), then (BOTTOMRIGHT, TOPLEFT): h, v", function()
        local l = one()
        l:AlignTo(ui.AlignMode.CENTRE)
        local first = ("%s %s"):format(tostring(l.alignHorizontal), tostring(l.alignVertical))
        l:AlignTo(ui.AlignMode.BOTTOMRIGHT, ui.AlignMode.TOPLEFT)
        return ("%s; %s %s"):format(first, tostring(l.alignHorizontal), tostring(l.alignVertical))
    end },
    { "ui.ComponentCollection#GetChild", "(category, dynamic) of our label, and (static 0)", function()
        local p = panel()
        local l = label(p, 1)
        local found = p:GetChild(l.categoryID, l.dynamicID)
        return ("== %s; static 0 %s"):format(tostring(found == l), ways.outcome(function() return p:GetChild(0) end))
    end },
}

local REFUSALS = {
    { "ui.ComponentCollection#SetScrollPos", "past the end, (0, 5000), size 1000 in 220", function(t)
        local p = panel()
        p:SetScrollSize(900, 1000)
        p:SetScrollPos(0, 5000)
        t.frames(1)
        return p.scrollY
    end },
    { "ui.ComponentCollection#SetScrollPos", "negative, (0, -50)", function(t)
        local p = panel()
        p:SetScrollSize(900, 1000)
        p:SetScrollPos(0, -50)
        t.frames(1)
        return p.scrollY
    end },
    { "ui.ComponentCollection#GetChild", "ids never made, (0, 200)", function() return panel():GetChild(0, 200) end },
    { "ui.ComponentCollection#GetChild", "no arguments", function() return panel():GetChild() end },
    { "ui.Component#SetY", "a string, \"10\"", function()
        local l = one()
        l:SetY("10")
        return l.y
    end },
    { "ui.Margin.new", "two arguments, (1, 2)", function()
        local m = ui.Margin.new(1, 2)
        return ("%d %d %d %d"):format(m.left, m.top, m.right, m.bottom)
    end },
    { "ui.ComponentOpConfig#SetOpCursor", "op index 99", function()
        local ops = one().opConfig
        ops:SetOpCursor(99, 5)
        return ops.numOpCursors
    end },
    { "ui.TextData#AlignTo", "a number that isn't a mode, 99", function()
        local l = one()
        l:AlignTo(99)
        return l.alignHorizontal
    end },
}

local function probes(t, list, box, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], ways.outcome(function() return probe[3](t) end))
        end }
    end
end

function layout.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    probes(t, ANSWERS, "answer", safe)
    for _, call in ipairs(CALLS) do
        for _, n in ipairs({ 1000, 5000 }) do
            safe[#safe + 1] = { name = ("%s, %d calls in one frame"):format(call[1], n), run = function()
                perFrame(t, call[1], n, call[2])
            end }
        end
    end
    for _, kind in ipairs({ "Panel", "GroupBox" }) do
        for _, n in ipairs({ 100, 500 }) do
            risky[#risky + 1] = { name = ("%d %s parts made and destroyed a frame"):format(n, kind), run = function()
                churn(t, kind, n)
            end }
        end
    end
    probes(t, REFUSALS, "refuse", risky)
    return safe, risky
end

return layout
