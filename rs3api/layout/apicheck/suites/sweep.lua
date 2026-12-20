-- One catalog row per function: what it answers, refuses and costs

local kit = require("kit")
local ways = require("ways")

local sweep = { name = "sweep" }
-- rows kept in their own files
local MORE = { require("rows/data"), require("rows/client"), require("rows/reach"), require("rows/parts"),
    require("rows/unused"), (require("rows/rest")) }

local WHITE, GREY, RED = 0xFFFFFFFF, 0x808080FF, 0xFF4040FF
local SPRITE = id.Sprite.AIF_PAGINATION_BUTTONS_3
-- the world map button, five ops
local OPS = id.Component.TOPLEVEL_V2_MINIMAP__WORLD_MAP
-- nine static children
local HUD = id.Component.TOPLEVEL_V2_MINIMAP__MINIMAP_HUD_MIXED
local XP_STATIC = id.Component.TOPLEVEL_V2_MINIMAP__XP_TRACKER & 0xFFFF
local NAME = "apicheck:sweep"
local P_STRUCT = 8106
local A = ui.AlignMode
local registered = {}

function sweep.clear()
    kit.clear()
    if ShapeList.GetInstance(NAME .. ":i") then ShapeList.DestroyInstance(NAME .. ":i") end
    if ShapeList.GetEntity(NAME .. ":e") then ShapeList.DestroyEntity(NAME .. ":e") end
    for name in pairs(registered) do
        ShapeData.Unregister(name)
        registered[name] = nil
    end
    for _, more in ipairs(MORE) do more.clear() end
end

local function one() return kit.label(kit.host()) end

-- a Panel of n labels, and the labels
local function column(p, n, h)
    local c, list = ui.Panel.new(p), {}
    c:SetSize(300, 200)
    for i = 1, n do
        list[i] = ui.Text.new(c)
        list[i]:SetSize(40, h or 10)
        list[i].content = "Item " .. i
    end
    return c, list
end

local function three(list)
    return kit.pos(list[1]) .. " | " .. kit.pos(list[2]) .. " | " .. kit.pos(list[3])
end

local function canvas(p)
    local c = ui.Canvas.new(p)
    c:SetSize(900, 220)
    return c
end

local function icon(p, i)
    local s = ui.Sprite.new(p)
    s.spriteID = SPRITE
    s:SetPos(((i or 1) - 1) % 10 * 90, ((i or 1) - 1) // 10 % 11 * 20)
    s:SetSize(18, 18)
    return s
end

local function many(make, p, n)
    local list = {}
    for i = 1, n or 100 do list[i] = make(p, i) end
    return list
end

local function check(p, i)
    local c = ui.Check.new(p)
    c:SetPos(((i or 1) - 1) % 10 * 90, ((i or 1) - 1) // 10 % 11 * 20)
    c:SetSize(88, 18)
    c.label = "Check " .. (i or 1)
    return c
end

local function slider(p)
    local s = ui.Slider.new(p)
    s:SetSize(200, 20)
    s:Setup(10, 3)
    return s
end

local function sliderNow(s)
    return ("min %d max %d value %d values %d rate %d scale %d label %q"):format(s.minValue, s.maxValue, s.value,
        s.numValues, s.rate, s.scale, s.valueLabel)
end

local function field(p)
    local f = ui.InputField.new(p)
    f:SetSize(120, 20)
    return f
end

local function opNames(ops)
    local out = {}
    for i = 0, ops.numOpNames - 1 do out[#out + 1] = ops:GetOpName(i) end
    return table.concat(out, "/")
end

local function statics(c)
    local seen = {}
    c:IterateStaticComponents(function(child)
        seen[#seen + 1] = child.staticID
    end)
    return seen
end

-- 100 boxes, redrawn each change
local function boxes(draw)
    return function(p)
        local c = canvas(p)
        return function(n)
            c:Clear()
            for i = 0, 99 do draw(c, i % 10 * 90, i // 10 * 22, n) end
        end
    end
end

local function stripes(c, x, y, n)
    for s = 0, 7 do
        c:AddRectangle(x + s * 10, y, 10, 18, (s + n) % 2 == 0 and WHITE or GREY)
    end
end

local function tile()
    local d = ShapeData.new()
    d.positions = { Vector3.new(-250, 0, -250), Vector3.new(250, 0, -250), Vector3.new(250, 0, 250),
        Vector3.new(-250, 0, 250) }
    d.lines = { 0, 1, 1, 2, 2, 3, 3, 0 }
    d.tris = { 0, 2, 1, 0, 3, 2 }
    return d
end

local function register(name)
    if not ShapeData.IsRegistered(name) then ShapeData.Register(name, tile()) end
    registered[name] = true
    return name
end

local INSTANCE, ENTITY = NAME .. ":i", NAME .. ":e"

-- ours, a tile above the player
local function instance()
    local shape = ShapeList.GetInstance(INSTANCE) or ShapeList.CreateInstance(INSTANCE)
    local me = Player.GetEntity().position
    shape.translation = Vector3.new(me.x, me.y + 30, me.z)
    shape.colour = RED
    return shape
end

local function entity()
    local shape = ShapeList.GetEntity(ENTITY) or ShapeList.CreateEntity(ENTITY)
    local me = Player.GetEntity()
    shape.coordFine = CoordFine.new(me.coordGrid.level, me.position.x, me.position.y + 30, me.position.z)
    shape.colour = RED
    return shape
end

local function opsOf(list)
    local held = {}
    for i, l in ipairs(list) do held[i] = l.opConfig end
    return held
end

-- a field, or the error reading it
local function fieldOf(obj, key)
    return ways.outcome(function() return obj[key] end)
end

local function here() return Player.GetEntity().coordGrid end

-- a name some NPC here has
local function someNpc()
    local list = NPCList.All()
    return list[1] and list[1].displayName or "Man"
end

local function someLoc()
    local list = LocList.ByDistance(here(), 10, true)
    return list[1] and list[1].displayName or "Door"
end

-- n calls of fn(args) a frame
local function calls(fn, ...)
    local args = table.pack(...)
    return function()
        return function(n)
            for _ = 1, n do fn(table.unpack(args, 1, args.n)) end
        end
    end
end

-- in the order the ledger asks for them
local CATALOG = {
    { api = "ui.ComponentOpConfig#ClearOpCursors",
        answer = {
            { "SetOpCursor(0, 5) and (2, 7), then ClearOpCursors: count, cursor 0", function()
                local ops = one().opConfig
                ops:SetOpCursor(0, 5)
                ops:SetOpCursor(2, 7)
                local set = ops.numOpCursors
                ops:ClearOpCursors()
                return ("%d; cleared %d, cursor 0 %s"):format(set, ops.numOpCursors, tostring(ops:GetOpCursor(0)))
            end },
        },
        refuse = {
            { "a label with no cursors, cleared twice", function()
                local ops = one().opConfig
                ops:ClearOpCursors()
                ops:ClearOpCursors()
                return ops.numOpCursors
            end },
        },
        limit = function(p)
            local ops = kit.label(p).opConfig
            return function(n)
                for _ = 1, n do ops:ClearOpCursors() end
            end
        end,
        ways = { { what = "100 labels' op 0 cursor, half the changes new", ways = {
            { "SetOpCursor every change", "ui.ComponentOpConfig#SetOpCursor", function(p)
                return kit.each(kit.labels(p), function(l, n) l.opConfig:SetOpCursor(0, n // 2 % 2) end)
            end },
            { "ClearOpCursors, then SetOpCursor", "ui.ComponentOpConfig#ClearOpCursors, ui.ComponentOpConfig#SetOpCursor",
                function(p)
                    return kit.each(kit.labels(p), function(l, n)
                        local ops = l.opConfig
                        ops:ClearOpCursors()
                        ops:SetOpCursor(0, n // 2 % 2)
                    end)
                end },
            { "GetOpCursor, set when it differs", "ui.ComponentOpConfig#GetOpCursor, ui.ComponentOpConfig#SetOpCursor",
                function(p)
                    return kit.each(kit.labels(p), function(l, n)
                        local ops, want = l.opConfig, n // 2 % 2
                        if ops:GetOpCursor(0) ~= want then ops:SetOpCursor(0, want) end
                    end)
                end },
            { "opConfig held, SetOpCursor every change", "ui.ComponentOpConfig#SetOpCursor", function(p)
                local held = {}
                for i, l in ipairs(kit.labels(p)) do held[i] = l.opConfig end
                return kit.each(held, function(ops, n) ops:SetOpCursor(0, n // 2 % 2) end)
            end },
        } } },
    },
    { api = "ui.Margin.new",
        limit = function()
            return function(n)
                for i = 1, n do ui.Margin.new(i % 8) end
            end
        end,
        at = { 1000 },
        ways = { { what = "a GroupBox's content margin changed", ways = {
            { "a new Margin each change", "ui.Margin.new", function(p)
                local g = ui.GroupBox.new(p)
                return function(n) g.contentMargin = ui.Margin.new(n % 8) end
            end },
            { "one Margin kept, fields set, assigned", "ui.Margin.new", function(p)
                local g, m = ui.GroupBox.new(p), ui.Margin.new()
                return function(n)
                    m.left, m.top, m.right, m.bottom = n % 8, n % 8, n % 8, n % 8
                    g.contentMargin = m
                end
            end },
            { "contentMargin read, its fields set", "ui.GroupBox.new", function(p)
                local g = ui.GroupBox.new(p)
                return function(n)
                    local m = g.contentMargin
                    m.left, m.top, m.right, m.bottom = n % 8, n % 8, n % 8, n % 8
                end
            end },
        } } },
    },
    { api = "ui.GroupBox.new",
        answer = {
            { "contentMargin.left = 3 on the read margin: read back", function()
                local g = ui.GroupBox.new(kit.host())
                g.contentMargin.left = 3
                return g.contentMargin.left
            end },
        },
        ways = { { what = "a titled frame made and destroyed", ways = {
            { "a GroupBox", "ui.GroupBox.new", function(p)
                return function()
                    local g = ui.GroupBox.new(p)
                    g:SetSize(200, 100)
                    g:Destroy()
                end
            end },
            { "a Layer with a Text header", "ui.Layer.new, ui.Text.new", function(p)
                return function()
                    local box = ui.Layer.new(p)
                    box:SetSize(200, 100)
                    local head = ui.Text.new(box)
                    head:SetSize(100, 30)
                    head.content = "Title"
                    box:Destroy()
                end
            end },
        } } },
    },
    { api = "ui.Component#SetHeight",
        answer = {
            { "SetHeight(10), then (10, 0.5) in a 220 high parent", function(t)
                local l, got = one(), {}
                for i, args in ipairs({ { 10 }, { 10, 0.5 } }) do
                    l:SetHeight(table.unpack(args))
                    t.frames(1)
                    got[i] = kit.pos(l)
                end
                return table.concat(got, "; ")
            end },
        },
        refuse = {
            { "negative, -5", function(t)
                local l = one()
                l:SetHeight(-5)
                t.frames(1)
                return l.height
            end },
            { "a string, \"10\"", function()
                local l = one()
                l:SetHeight("10")
                return l.height
            end },
            { "a fraction, 10.6", function(t)
                local l = one()
                l:SetHeight(10.6)
                t.frames(1)
                return l.height
            end },
        },
        ways = { { what = "100 labels' height changed", ways = {
            { "SetSize(w, h)", "ui.Component#SetSize", function(p)
                return kit.each(kit.labels(p), function(l, n) l:SetSize(88, 12 + n % 6) end)
            end },
            { "SetHeight(h)", "ui.Component#SetHeight", function(p)
                return kit.each(kit.labels(p), function(l, n) l:SetHeight(12 + n % 6) end)
            end },
            { "size = Size.new(w, h)", "ui.Size.new", function(p)
                return kit.each(kit.labels(p), function(l, n) l.size = ui.Size.new(88, 12 + n % 6) end)
            end },
        } } },
    },
    { api = "ui.Component#SetWidth",
        refuse = {
            { "negative, -5", function(t)
                local l = one()
                l:SetWidth(-5)
                t.frames(1)
                return l.width
            end },
            { "a string, \"10\"", function()
                local l = one()
                l:SetWidth("10")
                return l.width
            end },
            { "very wide, 1000000", function(t)
                local l = one()
                l:SetWidth(1000000)
                t.frames(1)
                return l.width
            end },
        },
    },
    { api = "ui.Component#SetX",
        answer = {
            { "SetX(10), (10, 0.5), (10, 0, 0.5) in a 900 wide parent", function(t)
                local l, got = one(), {}
                for i, args in ipairs({ { 10 }, { 10, 0.5 }, { 10, 0, 0.5 } }) do
                    l:SetX(table.unpack(args))
                    t.frames(1)
                    got[i] = kit.pos(l)
                end
                return table.concat(got, "; ")
            end },
        },
        refuse = {
            { "a string, \"10\"", function()
                local l = one()
                l:SetX("10")
                return l.x
            end },
            { "a fraction, 10.6", function(t)
                local l = one()
                l:SetX(10.6)
                t.frames(1)
                return l.x
            end },
            { "negative, -50", function(t)
                local l = one()
                l:SetX(-50)
                t.frames(1)
                return l.x
            end },
        },
        limit = function(p)
            local list = kit.labels(p)
            return function(n)
                for i = 1, n do list[i % 100 + 1]:SetX(i % 2) end
            end
        end,
        ways = { { what = "100 labels moved right 1", ways = {
            { "SetPos(x, y)", "ui.Component#SetPos", function(p)
                return kit.each(kit.labels(p), function(l, n, i) l:SetPos((i - 1) % 10 * 90 + n % 2, l.y) end)
            end },
            { "SetX(x)", "ui.Component#SetX", function(p)
                return kit.each(kit.labels(p), function(l, n, i) l:SetX((i - 1) % 10 * 90 + n % 2) end)
            end },
            { "position = Pos.new(x, y)", "ui.Pos.new", function(p)
                return kit.each(kit.labels(p), function(l, n, i)
                    l.position = ui.Pos.new((i - 1) % 10 * 90 + n % 2, l.y)
                end)
            end },
        } } },
    },
    { api = "ui.Pos.new",
        answer = {
            { "(1, 2), (), a copy of (1, 2): x y", function()
                local a = ui.Pos.new(1, 2)
                local b, c = ui.Pos.new(), ui.Pos.new(a)
                return ("%g %g; %g %g; %g %g"):format(a.x, a.y, b.x, b.y, c.x, c.y)
            end },
            { "position = Pos.new(30, 40): x, y a frame later", function(t)
                local l = one()
                l.position = ui.Pos.new(30, 40)
                t.frames(1)
                return kit.pos(l)
            end },
            { "position.x = 50 on the read position: x a frame later", function(t)
                local l = one()
                l.position.x = 50
                t.frames(1)
                return kit.pos(l)
            end },
        },
        refuse = {
            { "three arguments, (1, 2, 3)", function()
                local p = ui.Pos.new(1, 2, 3)
                return p.x, p.y
            end },
        },
        limit = function()
            return function(n)
                for i = 1, n do ui.Pos.new(i, i) end
            end
        end,
        at = { 1000 },
    },
    { api = "ui.Size.new",
        answer = {
            { "(10, 20), (), a copy: width height", function()
                local a = ui.Size.new(10, 20)
                local b, c = ui.Size.new(), ui.Size.new(a)
                return ("%g %g; %g %g; %g %g"):format(a.width, a.height, b.width, b.height, c.width, c.height)
            end },
        },
        refuse = {
            { "three arguments, (1, 2, 3)", function()
                local s = ui.Size.new(1, 2, 3)
                return s.width, s.height
            end },
        },
        limit = function()
            return function(n)
                for i = 1, n do ui.Size.new(i, i) end
            end
        end,
        at = { 1000 },
    },
    { api = "ui.Component#UpdateLayout",
        answer = {
            { "Panel of 3, spacing 4, turned across, then UpdateLayout", function(t)
                local col, list = column(kit.host(), 3)
                col.spacing = 4
                t.frames(2)
                local down = three(list)
                col.isVertical = false
                t.frames(2)
                local written = three(list)
                col:UpdateLayout()
                t.frames(2)
                return ("down %s; isVertical false %s; UpdateLayout %s"):format(down, written, three(list))
            end },
        },
        refuse = {
            { "a label with no children", function() return one():UpdateLayout() end },
            { "twice in a row on a Panel", function()
                local col = column(kit.host(), 3)
                col:UpdateLayout()
                return col:UpdateLayout()
            end },
        },
        limit = function(p)
            local col = column(p, 100, 2)
            return function(n)
                for _ = 1, n do col:UpdateLayout() end
            end
        end,
        at = { 10, 100 },
        limitWhat = "a 100 label Panel laid out, times in one frame",
        ways = { { what = "a 100 label Panel turned across and back", ways = {
            { "isVertical, then UpdateLayout", "ui.Component#UpdateLayout", function(p)
                local col = column(p, 100, 2)
                return function(n)
                    col.isVertical = n % 2 == 0
                    col:UpdateLayout()
                end
            end },
            { "isVertical, then spacing written", "ui.Panel.new", function(p)
                local col = column(p, 100, 2)
                return function(n)
                    col.isVertical = n % 2 == 0
                    col.spacing = 0
                end
            end },
            { "isVertical only", "ui.Panel.new", function(p)
                local col = column(p, 100, 2)
                return function(n) col.isVertical = n % 2 == 0 end
            end },
        } } },
    },
    { api = "ui.Panel.new",
        answer = {
            { "Panel of 3, spacing 4, turned across, then spacing 4 written", function(t)
                local col, list = column(kit.host(), 3)
                col.spacing = 4
                t.frames(2)
                col.isVertical = false
                col.spacing = 4
                t.frames(2)
                return three(list)
            end },
        },
    },
    { api = "ui.ComponentCollection#IterateStaticComponents",
        answer = {
            { "the minimap HUD: count, ids; our layer: count", function()
                local seen = statics(ui.Interfaces:GetComponent(HUD))
                return ("%d: %s; ours %d"):format(#seen, table.concat(seen, ","), #statics(kit.host()))
            end },
            { "true at the 2nd: ids visited", function()
                local seen = {}
                ui.Interfaces:GetComponent(HUD):IterateStaticComponents(function(c)
                    seen[#seen + 1] = c.staticID
                    return #seen == 2
                end)
                return table.concat(seen, ",")
            end },
        },
        refuse = {
            { "a number, not a function", function()
                return ui.Interfaces:GetComponent(HUD):IterateStaticComponents(5)
            end },
        },
        limit = function()
            local hud = ui.Interfaces:GetComponent(HUD)
            local function stop() return true end
            return function(n)
                for _ = 1, n do hud:IterateStaticComponents(stop) end
            end
        end,
        at = { 100, 1000 },
        limitWhat = "walks ended at the first child, in one frame",
        ways = { { what = "the HUD's xp tracker found", ways = {
            { "IterateStaticComponents to it", "ui.ComponentCollection#IterateStaticComponents", function()
                local hud = ui.Interfaces:GetComponent(HUD)
                return function()
                    hud:IterateStaticComponents(function(c) return c.staticID == XP_STATIC end)
                end
            end },
            { "GetChild(static)", "ui.ComponentCollection#GetChild", function()
                local hud = ui.Interfaces:GetComponent(HUD)
                return function() hud:GetChild(XP_STATIC) end
            end },
            { "ui.Interfaces:GetComponent(packed id)", "ui.Interfaces#GetComponent", function()
                return function() ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2_MINIMAP__XP_TRACKER) end
            end },
        } } },
    },
    { api = "ui.ComponentOpConfig#GetOpName",
        answer = {
            { "the world map button: numOpNames, each name, opBaseName", function()
                local ops = ui.Interfaces:GetComponent(OPS).opConfig
                return ("%d: %s; base %q"):format(ops.numOpNames, opNames(ops), ops.opBaseName)
            end },
            { "the world map button: opNames field", function()
                return ui.Interfaces:GetComponent(OPS).opConfig.opNames
            end },
        },
        refuse = {
            { "index -1", function() return ui.Interfaces:GetComponent(OPS).opConfig:GetOpName(-1) end },
            { "index 99", function() return ui.Interfaces:GetComponent(OPS).opConfig:GetOpName(99) end },
            { "our label, no ops, index 0", function() return one().opConfig:GetOpName(0) end },
        },
        limit = function()
            local ops = ui.Interfaces:GetComponent(OPS).opConfig
            return function(n)
                for i = 1, n do ops:GetOpName(i % 2) end
            end
        end,
        ways = { { what = "the world map button's op names read", ways = {
            { "GetOpName for each", "ui.ComponentOpConfig#GetOpName", function()
                local ops = ui.Interfaces:GetComponent(OPS).opConfig
                return function() opNames(ops) end
            end },
            { "opNames read once", "ui.ComponentOpConfig#GetOpName", function()
                local ops = ui.Interfaces:GetComponent(OPS).opConfig
                return function() return ops.opNames end
            end },
        } } },
    },
    { api = "ui.ComponentOpConfig#SetOpIDHidden",
        answer = {
            { "a label: Test, Set(0, true), GetOpIDHidden, Test, HasHiddenTests, cleared Test", function()
                local ops = one().opConfig
                local before = ops:TestOpIsHidden(0)
                ops:SetOpIDHidden(0, true)
                local got = ("%s %s %s"):format(tostring(ops:GetOpIDHidden(0)), tostring(ops:TestOpIsHidden(0)),
                    tostring(ops:HasHiddenTests()))
                ops:ClearHiddenOps()
                return ("%s; %s; cleared %s"):format(tostring(before), got, tostring(ops:TestOpIsHidden(0)))
            end },
        },
        refuse = {
            { "index -1", function()
                local ops = one().opConfig
                ops:SetOpIDHidden(-1, true)
                return ops:GetOpIDHidden(-1)
            end },
            { "index 99", function()
                local ops = one().opConfig
                ops:SetOpIDHidden(99, true)
                return ops:GetOpIDHidden(99)
            end },
            { "hidden \"yes\"", function()
                local ops = one().opConfig
                ops:SetOpIDHidden(0, "yes")
                return ops:GetOpIDHidden(0)
            end },
        },
        limit = function(p)
            local ops = kit.label(p).opConfig
            return function(n)
                for i = 1, n do ops:SetOpIDHidden(0, i % 2 == 0) end
            end
        end,
        ways = { { what = "op 0 hidden on 100 labels, half the changes new", ways = {
            { "SetOpIDHidden every change", "ui.ComponentOpConfig#SetOpIDHidden", function(p)
                return kit.each(kit.labels(p), function(l, n) l.opConfig:SetOpIDHidden(0, n // 2 % 2 == 0) end)
            end },
            { "TestOpIsHidden, set when it differs", "ui.ComponentOpConfig#TestOpIsHidden, ui.ComponentOpConfig#SetOpIDHidden",
                function(p)
                    return kit.each(kit.labels(p), function(l, n)
                        local ops, want = l.opConfig, n // 2 % 2 == 0
                        if ops:TestOpIsHidden(0) ~= want then ops:SetOpIDHidden(0, want) end
                    end)
                end },
            { "kept in a Lua table, set when it differs", "ui.ComponentOpConfig#SetOpIDHidden", function(p)
                local list, was = kit.labels(p), {}
                return kit.each(list, function(l, n, i)
                    local want = n // 2 % 2 == 0
                    if was[i] ~= want then
                        l.opConfig:SetOpIDHidden(0, want)
                        was[i] = want
                    end
                end)
            end },
        } } },
    },
    { api = "ui.ComponentOpConfig#TestOpIsHidden",
        refuse = {
            { "index -1", function() return one().opConfig:TestOpIsHidden(-1) end },
            { "index 99", function() return one().opConfig:TestOpIsHidden(99) end },
        },
        limit = function(p)
            local ops = kit.label(p).opConfig
            return function(n)
                for _ = 1, n do ops:TestOpIsHidden(0) end
            end
        end,
    },
    { api = "ui.ComponentParamsConfig#CheckExists",
        limit = function(p)
            local params = kit.label(p).paramsConfig
            return function(n)
                for _ = 1, n do params:CheckExists(P_STRUCT) end
            end
        end,
    },
    { api = "ui.InputField.new", churn = field, },
    { api = "ui.InputField#Setup",
        ways = { { what = "a text box limited to 5 and filled", ways = {
            { "Setup every change, then content", "ui.InputField#Setup", function(p)
                local f = field(p)
                return function(n)
                    f:Setup(ui.TextContentVisibilityMode.VISIBLE, ui.InputFieldFilterMode.NONE, 5)
                    f.content = "ab" .. n % 10
                end
            end },
            { "Setup once, content only", "ui.InputField#Setup", function(p)
                local f = field(p)
                f:Setup(ui.TextContentVisibilityMode.VISIBLE, ui.InputFieldFilterMode.NONE, 5)
                return function(n) f.content = "ab" .. n % 10 end
            end },
        } } },
    },
    { api = "ui.Check.new", churn = check },
    { api = "ui.Text#AlignTo",
        limit = function(p)
            local list = kit.labels(p)
            return function(n)
                for i = 1, n do list[i % 100 + 1]:AlignTo(i % 2 == 0 and A.TOPLEFT or A.CENTRE) end
            end
        end,
        ways = { { what = "100 labels' alignment flipped", ways = {
            { "AlignTo(mode)", "ui.Text#AlignTo", function(p)
                return kit.each(kit.labels(p), function(l, n) l:AlignTo(n % 2 == 0 and A.TOPLEFT or A.CENTRE) end)
            end },
            { "AlignTo(h, v)", "ui.Text#AlignTo", function(p)
                return kit.each(kit.labels(p), function(l, n)
                    local m = n % 2 == 0 and A.TOPLEFT or A.CENTRE
                    l:AlignTo(m, m)
                end)
            end },
            { "alignHorizontal and alignVertical written", "ui.Text#AlignTo", function(p)
                return kit.each(kit.labels(p), function(l, n)
                    local m = n % 2 == 0 and A.TOPLEFT or A.CENTRE
                    l.alignHorizontal, l.alignVertical = m, m
                end)
            end },
        } } },
    },
    { api = "ui.TextData#AlignTo",
        ways = { { what = "50 checks' label alignment flipped", ways = {
            { "text read each change, AlignTo", "ui.TextData#AlignTo", function(p)
                return kit.each(many(check, p, 50), function(c, n) c.text:AlignTo(n % 2 == 0 and A.TOPLEFT or A.CENTRE) end)
            end },
            { "text held, AlignTo", "ui.TextData#AlignTo", function(p)
                local held = {}
                for i, c in ipairs(many(check, p, 50)) do held[i] = c.text end
                return kit.each(held, function(text, n) text:AlignTo(n % 2 == 0 and A.TOPLEFT or A.CENTRE) end)
            end },
        } } },
    },
    { api = "ui.Text#SetConfig",
        refuse = {
            { "a plain table, { content = \"plain\" }", function()
                local l = one()
                l:SetConfig({ content = "plain" })
                return l.content
            end },
            { "nil", function() return one():SetConfig(nil) end },
        },
        limit = function(p)
            local list = kit.labels(p)
            local cfg = list[1]:GetConfigCopy()
            return function(n)
                for i = 1, n do list[i % 100 + 1]:SetConfig(cfg) end
            end
        end,
        ways = { { what = "100 labels restyled: colour and alignment", ways = {
            { "rgba and alignHorizontal written", "ui.Text#SetConfig", function(p)
                return kit.each(kit.labels(p), function(l, n)
                    l.rgba = n % 2 == 0 and WHITE or GREY
                    l.alignHorizontal = n % 2 == 0 and A.TOPLEFT or A.CENTRE
                end)
            end },
            { "SetConfig with two kept copies", "ui.Text#SetConfig", function(p)
                local list = kit.labels(p)
                local a, b = list[1]:GetConfigCopy(), list[1]:GetConfigCopy()
                b.rgba, b.alignHorizontal = GREY, A.CENTRE
                return kit.each(list, function(l, n) l:SetConfig(n % 2 == 0 and a or b) end)
            end },
            { "GetConfigCopy, change, SetConfig", "ui.Text#GetConfigCopy, ui.Text#SetConfig", function(p)
                return kit.each(kit.labels(p), function(l, n)
                    local cfg = l:GetConfigCopy()
                    cfg.rgba = n % 2 == 0 and WHITE or GREY
                    cfg.alignHorizontal = n % 2 == 0 and A.TOPLEFT or A.CENTRE
                    l:SetConfig(cfg)
                end)
            end },
        } } },
    },
    { api = "ui.TextData#SetConfig",
        answer = {
            { "a check's text: GetConfigCopy, rgba changed, SetConfig: rgba", function()
                local text = check(kit.host()).text
                local cfg = text:GetConfigCopy()
                cfg.rgba = 0x11223344
                text:SetConfig(cfg)
                return ("%x"):format(text:GetConfigCopy().rgba)
            end },
        },
        refuse = {
            { "a plain table, { rgba = 0x11223344 }", function()
                local text = check(kit.host()).text
                text:SetConfig({ rgba = 0x11223344 })
                return ("%x"):format(text:GetConfigCopy().rgba)
            end },
            { "nil", function() return check(kit.host()).text:SetConfig(nil) end },
        },
        limit = function(p)
            local text = check(p).text
            local cfg = text:GetConfigCopy()
            return function(n)
                for _ = 1, n do text:SetConfig(cfg) end
            end
        end,
        ways = { { what = "50 checks' label colour flipped", ways = {
            { "SetConfig with two kept copies", "ui.TextData#SetConfig", function(p)
                local list = many(check, p, 50)
                local a, b = list[1].text:GetConfigCopy(), list[1].text:GetConfigCopy()
                b.rgba = GREY
                return kit.each(list, function(c, n) c.text:SetConfig(n % 2 == 0 and a or b) end)
            end },
            { "GetConfigCopy, change, SetConfig", "ui.TextData#GetConfigCopy, ui.TextData#SetConfig", function(p)
                return kit.each(many(check, p, 50), function(c, n)
                    local text = c.text
                    local cfg = text:GetConfigCopy()
                    cfg.rgba = n % 2 == 0 and WHITE or GREY
                    text:SetConfig(cfg)
                end)
            end },
        } } },
    },
    { api = "ui.Sprite#SetConfig",
        limit = function(p)
            local list = many(icon, p)
            local cfg = list[1]:GetConfigCopy()
            return function(n)
                for i = 1, n do list[i % 100 + 1]:SetConfig(cfg) end
            end
        end,
        ways = { { what = "100 icons' colour flipped", ways = {
            { "rgba written", "ui.Sprite#SetConfig", function(p)
                return kit.each(many(icon, p), function(s, n) s.rgba = n % 2 == 0 and WHITE or GREY end)
            end },
            { "SetConfig with two kept copies", "ui.Sprite#SetConfig", function(p)
                local list = many(icon, p)
                local a, b = list[1]:GetConfigCopy(), list[1]:GetConfigCopy()
                b.rgba = GREY
                return kit.each(list, function(s, n) s:SetConfig(n % 2 == 0 and a or b) end)
            end },
        } } },
    },
    { api = "ui.SpriteData#SetConfig",
        answer = {
            { "a check's sprite: GetConfigCopy, rgba changed, SetConfig: rgba", function()
                local sprite = check(kit.host()).sprite
                local cfg = sprite:GetConfigCopy()
                cfg.rgba = 0x11223344
                sprite:SetConfig(cfg)
                return ("%x"):format(sprite:GetConfigCopy().rgba)
            end },
        },
        refuse = {
            { "a plain table, { rgba = 0x11223344 }", function()
                local sprite = check(kit.host()).sprite
                sprite:SetConfig({ rgba = 0x11223344 })
                return ("%x"):format(sprite:GetConfigCopy().rgba)
            end },
            { "a text config", function()
                local c = check(kit.host())
                c.sprite:SetConfig(c.text:GetConfigCopy())
                return ("%x"):format(c.sprite:GetConfigCopy().rgba)
            end },
        },
        limit = function(p)
            local sprite = check(p).sprite
            local cfg = sprite:GetConfigCopy()
            return function(n)
                for _ = 1, n do sprite:SetConfig(cfg) end
            end
        end,
        ways = { { what = "50 checks' box colour flipped", ways = {
            { "sprite read each change, SetConfig", "ui.SpriteData#SetConfig", function(p)
                local list = many(check, p, 50)
                local a, b = list[1].sprite:GetConfigCopy(), list[1].sprite:GetConfigCopy()
                b.rgba = GREY
                return kit.each(list, function(c, n) c.sprite:SetConfig(n % 2 == 0 and a or b) end)
            end },
            { "sprite held, SetConfig", "ui.SpriteData#SetConfig", function(p)
                local held = {}
                for i, c in ipairs(many(check, p, 50)) do held[i] = c.sprite end
                local a, b = held[1]:GetConfigCopy(), held[1]:GetConfigCopy()
                b.rgba = GREY
                return kit.each(held, function(sprite, n) sprite:SetConfig(n % 2 == 0 and a or b) end)
            end },
        } } },
    },
    { api = "ui.Slider#Setup",
        answer = {
            { "Setup(10, 3)", function() return sliderNow(slider(kit.host())) end },
            { "Setup(0, 100, 50, 10, 5)", function()
                local s = slider(kit.host())
                return tostring(s:Setup(0, 100, 50, 10, 5)) .. "; " .. sliderNow(s)
            end },
            { "Setup({a, b, c}, 2)", function()
                local s = slider(kit.host())
                return tostring(s:Setup({ "a", "b", "c" }, 2)) .. "; " .. sliderNow(s)
            end },
        },
        refuse = {
            { "current past max, (10, 50)", function()
                local s = slider(kit.host())
                return tostring(s:Setup(10, 50)) .. "; " .. sliderNow(s)
            end },
            { "min above max, (10, 0, 5, 1, 1)", function()
                local s = slider(kit.host())
                return tostring(s:Setup(10, 0, 5, 1, 1)) .. "; " .. sliderNow(s)
            end },
            { "a string max, (\"10\", 3)", function()
                local s = slider(kit.host())
                return tostring(s:Setup("10", 3)) .. "; " .. sliderNow(s)
            end },
        },
        limit = function(p)
            local s = slider(p)
            return function(n)
                for i = 1, n do s:Setup(10, i % 10) end
            end
        end,
    },
    { api = "ui.Slider#SetValue",
        answer = {
            { "SetValue(7), then 7 again: returns, value", function()
                local s = slider(kit.host())
                local first, second = s:SetValue(7), s:SetValue(7)
                return ("%s %s; value %d"):format(tostring(first), tostring(second), s.value)
            end },
        },
        refuse = {
            { "past max, 99", function()
                local s = slider(kit.host())
                return tostring(s:SetValue(99)) .. "; " .. s.value
            end },
            { "negative, -5", function()
                local s = slider(kit.host())
                return tostring(s:SetValue(-5)) .. "; " .. s.value
            end },
        },
        limit = function(p)
            local s = slider(p)
            return function(n)
                for i = 1, n do s:SetValue(i % 10) end
            end
        end,
        ways = { { what = "a slider moved", ways = {
            { "SetValue(v)", "ui.Slider#SetValue", function(p)
                local s = slider(p)
                return function(n) s:SetValue(n % 10) end
            end },
            { "SetValue(v, false)", "ui.Slider#SetValue", function(p)
                local s = slider(p)
                return function(n) s:SetValue(n % 10, false) end
            end },
            { "value written", "ui.Slider#SetValue", function(p)
                local s = slider(p)
                return function(n) s.value = n % 10 end
            end },
        } } },
    },
    { api = "ui.Slider.new",
        churn = function(p) return ui.Slider.new(p) end,
        ways = { { what = "a slider made, set up and destroyed", ways = {
            { "Setup(max, current)", "ui.Slider.new, ui.Slider#Setup", function(p)
                return function(n)
                    local s = ui.Slider.new(p)
                    s:Setup(10, n % 10)
                    s:Destroy()
                end
            end },
            { "Setup(min, max, current, 1, 1)", "ui.Slider.new, ui.Slider#Setup", function(p)
                return function(n)
                    local s = ui.Slider.new(p)
                    s:Setup(0, 10, n % 10, 1, 1)
                    s:Destroy()
                end
            end },
            { "Setup(entries, selected)", "ui.Slider.new, ui.Slider#Setup", function(p)
                local entries = { "a", "b", "c", "d" }
                return function(n)
                    local s = ui.Slider.new(p)
                    s:Setup(entries, n % 4)
                    s:Destroy()
                end
            end },
        } } },
    },
    { api = "ui.Canvas#AddGradientH",
        answer = {
            { "two from ints, one from Vector4s: numElements", function()
                local c = canvas(kit.host())
                c:AddGradientH(0, 0, 80, 18, WHITE, GREY)
                c:AddGradientH(0, 20, 80, 18, WHITE, RED)
                c:AddGradientH(0, 40, 80, 18, Vector4.new(1, 1, 1, 1), Vector4.new(0, 0, 0, 1))
                return c.numElements
            end },
        },
        limit = function(p)
            local c = canvas(p)
            return function(n)
                c:Clear()
                for i = 0, n - 1 do c:AddGradientH(i % 10 * 90, i // 10 % 10 * 22, 80, 18, WHITE, GREY) end
            end
        end,
        risky = true,
        limitWhat = "written after a Clear in one frame",
        ways = { { what = "100 boxes shaded left to right", ways = {
            { "AddGradientH", "ui.Canvas#AddGradientH", boxes(function(c, x, y, n)
                c:AddGradientH(x, y, 80, 18, n % 2 == 0 and WHITE or GREY, GREY)
            end) },
            { "8 AddRectangle stripes", "ui.Canvas#AddRectangle", boxes(stripes) },
        } } },
    },
    { api = "ui.Canvas#AddGradientV",
        answer = {
            { "one from ints, one from Vector4s: numElements", function()
                local c = canvas(kit.host())
                c:AddGradientV(0, 0, 80, 18, WHITE, GREY)
                c:AddGradientV(0, 20, 80, 18, Vector4.new(1, 1, 1, 1), Vector4.new(0, 0, 0, 1))
                return c.numElements
            end },
        },
        limit = function(p)
            local c = canvas(p)
            return function(n)
                c:Clear()
                for i = 0, n - 1 do c:AddGradientV(i % 10 * 90, i // 10 % 10 * 22, 80, 18, WHITE, GREY) end
            end
        end,
        risky = true,
        limitWhat = "written after a Clear in one frame",
        ways = { { what = "100 boxes shaded top to bottom", ways = {
            { "AddGradientV", "ui.Canvas#AddGradientV", boxes(function(c, x, y, n)
                c:AddGradientV(x, y, 80, 18, n % 2 == 0 and WHITE or GREY, GREY)
            end) },
            { "AddGradientH, for the cost", "ui.Canvas#AddGradientH", boxes(function(c, x, y, n)
                c:AddGradientH(x, y, 80, 18, n % 2 == 0 and WHITE or GREY, GREY)
            end) },
        } } },
    },
    { api = "ui.Canvas#AddOutline",
        answer = {
            { "thickness 2, then 0, then a Vector4 colour: numElements", function()
                local c = canvas(kit.host())
                c:AddOutline(0, 0, 50, 20, 2, WHITE)
                c:AddOutline(0, 30, 50, 20, 0, WHITE)
                c:AddOutline(0, 60, 50, 20, 1, Vector4.new(1, 0, 0, 1))
                return c.numElements
            end },
        },
        limit = function(p)
            local c = canvas(p)
            return function(n)
                c:Clear()
                for i = 0, n - 1 do c:AddOutline(i % 10 * 90, i // 10 % 10 * 22, 80, 18, 1, WHITE) end
            end
        end,
        risky = true,
        limitWhat = "written after a Clear in one frame",
    },
    { api = "ui.ComponentCollection#SetScrollPos",
        answer = {
            { "a label at y 300 in 1000 high scroll, SetScrollPos(0, 300): y, global y before, after", function(t)
                local p = kit.host()
                p:SetScrollSize(900, 1000)
                local l = kit.label(p)
                l:SetY(300)
                t.frames(1)
                local before = ("%g %g"):format(l.y, l.xyGlobal.y)
                p:SetScrollPos(0, 300)
                t.frames(1)
                return ("%s; %g %g"):format(before, l.y, l.xyGlobal.y)
            end },
        },
        ways = { { what = "100 labels scrolled 1 px", ways = {
            { "SetScrollPos on the layer", "ui.ComponentCollection#SetScrollPos", function(p)
                p:SetScrollSize(900, 1000)
                kit.labels(p)
                return function(n) p:SetScrollPos(0, n % 2) end
            end },
            { "SetY on each label", "ui.Component#SetY", function(p)
                return kit.each(kit.labels(p), function(l, n, i) l:SetY((i - 1) // 10 % 11 * 20 - n % 2) end)
            end },
        } } },
    },
    { api = "ui.ComponentCollection#SetScrollSize",
        refuse = {
            { "negative, (-10, -10)", function(t)
                local p = kit.host()
                p:SetScrollSize(-10, -10)
                t.frames(1)
                return ("%s %gx%g"):format(tostring(p.scrollable), p.scrollWidth, p.scrollHeight)
            end },
            { "(0, 0) after (900, 1000)", function(t)
                local p = kit.host()
                p:SetScrollSize(900, 1000)
                p:SetScrollSize(0, 0)
                t.frames(1)
                return ("%s %gx%g"):format(tostring(p.scrollable), p.scrollWidth, p.scrollHeight)
            end },
            { "smaller than the layer, (10, 10), then SetScrollPos(0, 50)", function(t)
                local p = kit.host()
                p:SetScrollSize(10, 10)
                p:SetScrollPos(0, 50)
                t.frames(1)
                return ("%s %gx%g at %g"):format(tostring(p.scrollable), p.scrollWidth, p.scrollHeight, p.scrollY)
            end },
        },
        limit = function(p)
            return function(n)
                for i = 1, n do p:SetScrollSize(900, 1000 + i % 2) end
            end
        end,
        ways = { { what = "scroll height kept to 100 labels, half the changes new", ways = {
            { "SetScrollSize every change", "ui.ComponentCollection#SetScrollSize", function(p)
                return function(n) p:SetScrollSize(900, 1000 + n // 2 % 2) end
            end },
            { "scrollHeight read, set when it differs", "ui.ComponentCollection#SetScrollSize", function(p)
                return function(n)
                    local want = 1000 + n // 2 % 2
                    if p.scrollHeight ~= want then p:SetScrollSize(900, want) end
                end
            end },
            { "kept in Lua, set when it differs", "ui.ComponentCollection#SetScrollSize", function(p)
                local was
                return function(n)
                    local want = 1000 + n // 2 % 2
                    if was ~= want then
                        p:SetScrollSize(900, want)
                        was = want
                    end
                end
            end },
        } } },
    },
    { api = "ui.ComponentCollection#DeleteAll", run = 19,
        answer = {
            { "5 labels, DeleteAll: the first found now, a frame later, then a new label's ids", function(t)
                local p = kit.host()
                local first = kit.labels(p, 5)[1]
                local cat, dyn = first.categoryID, first.dynamicID
                p:DeleteAll()
                local now = p:GetChild(cat, dyn) ~= nil
                t.frames(1)
                local later = p:GetChild(cat, dyn) ~= nil
                local again = kit.label(p)
                return ("found %s, %s; new %d,%d was %d,%d"):format(tostring(now), tostring(later), again.categoryID,
                    again.dynamicID, cat, dyn)
            end },
        },
    },
    { api = "ShapeData.IsRegistered",
        limit = function()
            local name = register(NAME)
            return function(n)
                for _ = 1, n do ShapeData.IsRegistered(name) end
            end
        end,
        ways = { { what = "is the tile registered, 100 asks", ways = {
            { "IsRegistered each time", "ShapeData.IsRegistered", function()
                local name = register(NAME)
                return function()
                    for _ = 1, 100 do ShapeData.IsRegistered(name) end
                end
            end },
            { "a Lua table of names", "ShapeData.IsRegistered", function()
                local known = { [register(NAME)] = true }
                return function()
                    for _ = 1, 100 do local _ = known[NAME] end
                end
            end },
        } } },
    },
    { api = "ShapeData.Register",
        limit = function()
            local data = tile()
            return function(n)
                for i = 1, n do ShapeData.Register(NAME .. i, data) end
                for i = 1, n do ShapeData.Unregister(NAME .. i) end
            end
        end,
        at = { 100, 1000 },
        risky = true,
        limitApis = "ShapeData.Register, ShapeData.Unregister",
        limitWhat = "names registered and unregistered in one frame",
    },
    { api = "ShapeList.Draw",
        limit = function()
            local me = Player.GetEntity().position
            local settings = { shapeDataName = register(NAME), colour = RED,
                translation = Vector3.new(me.x, me.y + 30, me.z) }
            return function(n)
                for _ = 1, n do ShapeList.Draw(settings) end
            end
        end,
        at = { 100, 1000 },
        risky = true,
        limitWhat = "one registered tile drawn, times in one frame",
    },

    -- run 19: fixes, then the next ledger rows

    { api = "ui.Panel.new", run = 19,
        answer = {
            { "run 17 again: isVertical, spacing = true, 4 in one line, then false", function(t)
                local col, list = column(kit.host(), 3)
                col.isVertical, col.spacing = true, 4
                t.frames(2)
                local down = three(list)
                col.isVertical = false
                t.frames(2)
                return ("down %s; across %s"):format(down, three(list))
            end },
            { "isVertical = true written alone, then false", function(t)
                local col, list = column(kit.host(), 3)
                col.isVertical = true
                t.frames(2)
                col.isVertical = false
                t.frames(2)
                return three(list)
            end },
        },
    },
    { api = "ui.Text#SetConfig", run = 19,
        answer = {
            { "GetConfigCopy, rgba and alignHorizontal changed, SetConfig: rgba, align", function()
                local l = one()
                local cfg = l:GetConfigCopy()
                cfg.rgba = 0x11223344
                cfg.alignHorizontal = A.CENTRE
                l:SetConfig(cfg)
                return ("%x %s"):format(l.rgba, tostring(l.alignHorizontal))
            end },
            { "a copy's fields: content, font, alpha, maxLines", function()
                local cfg = one():GetConfigCopy()
                return ("%s; %s; %s; %s"):format(fieldOf(cfg, "content"), fieldOf(cfg, "font"), fieldOf(cfg, "alpha"),
                    fieldOf(cfg, "maxLines"))
            end },
        },
        refuse = {
            { "content written on a copy", function()
                local cfg = one():GetConfigCopy()
                cfg.content = "x"
                return cfg.content
            end },
        },
    },
    { api = "ui.Sprite#SetConfig", run = 19,
        answer = {
            { "GetConfigCopy, rgba changed, SetConfig: rgba", function()
                local s = icon(kit.host())
                local cfg = s:GetConfigCopy()
                cfg.rgba = 0x11223344
                s:SetConfig(cfg)
                return ("%x"):format(s.rgba)
            end },
            { "a copy's fields: spriteID, alpha, isTiling", function()
                local cfg = icon(kit.host()):GetConfigCopy()
                return ("%s; %s; %s"):format(fieldOf(cfg, "spriteID"), fieldOf(cfg, "alpha"), fieldOf(cfg, "isTiling"))
            end },
        },
        refuse = {
            { "spriteID written on a copy", function()
                local cfg = icon(kit.host()):GetConfigCopy()
                cfg.spriteID = SPRITE
                return cfg.spriteID
            end },
        },
    },
    { api = "ui.ComponentOpConfig#TestOpIsHidden", run = 19,
        answer = {
            { "the world map button: Test and GetOpIDHidden for ops 0 to 4, HasHiddenTests", function()
                local ops, got = ui.Interfaces:GetComponent(OPS).opConfig, {}
                for i = 0, 4 do
                    got[#got + 1] = ("%d %s/%s"):format(i, tostring(ops:TestOpIsHidden(i)), tostring(ops:GetOpIDHidden(i)))
                end
                return table.concat(got, ", ") .. "; tests " .. tostring(ops:HasHiddenTests())
            end },
        },
    },
    { api = "ui.ComponentOpConfig#ClearHiddenOps", run = 19,
        limit = function(p)
            local ops = kit.label(p).opConfig
            return function(n)
                for _ = 1, n do ops:ClearHiddenOps() end
            end
        end,
        ways = { { what = "op 0 hidden then shown on 100 labels", ways = {
            { "SetOpIDHidden(0, true), ClearHiddenOps", "ui.ComponentOpConfig#ClearHiddenOps", function(p)
                return kit.each(opsOf(kit.labels(p)), function(ops)
                    ops:SetOpIDHidden(0, true)
                    ops:ClearHiddenOps()
                end)
            end },
            { "SetOpIDHidden(0, true), SetOpIDHidden(0, false)", "ui.ComponentOpConfig#SetOpIDHidden", function(p)
                return kit.each(opsOf(kit.labels(p)), function(ops)
                    ops:SetOpIDHidden(0, true)
                    ops:SetOpIDHidden(0, false)
                end)
            end },
        } } },
    },
    { api = "ui.GroupBox#SetHeaderLayout", run = 19,
        answer = {
            { "SetHeaderLayout(120, 24, 4, 2, CENTRE): width, height, offsets, alignment", function()
                local g = ui.GroupBox.new(kit.host())
                g:SetHeaderLayout(120, 24, 4, 2, ui.GroupBoxHeaderAlignMode.CENTRE)
                return ("%s %s %s %s %s"):format(g.headerWidth, g.headerHeight, g.headerOffsetX, g.headerOffsetY,
                    tostring(g.headerAlignment))
            end },
        },
        limit = function(p)
            local g = ui.GroupBox.new(p)
            return function(n)
                for i = 1, n do g:SetHeaderLayout(100 + i % 2, 24, 0, 0, ui.GroupBoxHeaderAlignMode.LEFT) end
            end
        end,
        ways = { { what = "a GroupBox header widened", ways = {
            { "SetHeaderLayout", "ui.GroupBox#SetHeaderLayout", function(p)
                local g = ui.GroupBox.new(p)
                return function(n) g:SetHeaderLayout(100 + n % 2, 24, 0, 0, ui.GroupBoxHeaderAlignMode.LEFT) end
            end },
            { "headerWidth written", "ui.GroupBox#SetHeaderLayout", function(p)
                local g = ui.GroupBox.new(p)
                return function(n) g.headerWidth = 100 + n % 2 end
            end },
        } } },
    },
    { api = "ShapeInstance#SetShapeDataName", run = 19,
        limit = function()
            local shape, name = instance(), register(NAME)
            return function(n)
                for _ = 1, n do shape:SetShapeDataName(name) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "ShapeEntity#SetShapeDataName", run = 19,
        limit = function()
            local shape, name = entity(), register(NAME)
            return function(n)
                for _ = 1, n do shape:SetShapeDataName(name) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "ShapeEntity#SetShapeData", run = 19,
        limit = function()
            local shape, data = entity(), tile()
            return function(n)
                for _ = 1, n do shape:SetShapeData(data) end
            end
        end,
        at = { 10, 100 },
        ways = { { what = "an entity's tile swapped", ways = {
            { "SetShapeData, new data each change", "ShapeEntity#SetShapeData", function()
                local shape = entity()
                return function() shape:SetShapeData(tile()) end
            end },
            { "SetShapeData, two kept", "ShapeEntity#SetShapeData", function()
                local shape, a, b = entity(), tile(), tile()
                return function(n) shape:SetShapeData(n % 2 == 0 and a or b) end
            end },
            { "SetShapeDataName, two registered", "ShapeEntity#SetShapeDataName", function()
                local shape, a, b = entity(), register(NAME), register(NAME .. ":b")
                return function(n) shape:SetShapeDataName(n % 2 == 0 and a or b) end
            end },
        } } },
    },
    { api = "ShapeEntity#SetDrawDistance", run = 19,
        limit = function()
            local shape = entity()
            return function(n)
                for i = 1, n do shape:SetDrawDistance(20 + i % 2) end
            end
        end,
        ways = { { what = "an entity's draw distance kept at 20", ways = {
            { "SetDrawDistance every change", "ShapeEntity#SetDrawDistance", function()
                local shape = entity()
                return function() shape:SetDrawDistance(20) end
            end },
            { "SetDrawDistance(near, far) every change", "ShapeEntity#SetDrawDistance", function()
                local shape = entity()
                return function() shape:SetDrawDistance(0, 20) end
            end },
            { "kept in Lua, set when it differs", "ShapeEntity#SetDrawDistance", function()
                local shape, was = entity(), nil
                return function(n)
                    local want = 20 + n // 64 % 2
                    if was ~= want then
                        shape:SetDrawDistance(want)
                        was = want
                    end
                end
            end },
        } } },
    },
    { api = "ShapeList.GetInstance", run = 19,
        limit = function()
            instance()
            return function(n)
                for _ = 1, n do ShapeList.GetInstance(INSTANCE) end
            end
        end,
    },
    { api = "ShapeList.GetEntity", run = 19,
        limit = function()
            entity()
            return function(n)
                for _ = 1, n do ShapeList.GetEntity(ENTITY) end
            end
        end,
        ways = { { what = "our entity moved, found each change", ways = {
            { "GetEntity by name", "ShapeList.GetEntity", function()
                entity()
                return function(n) ShapeList.GetEntity(ENTITY).colour = n % 2 == 0 and RED or WHITE end
            end },
            { "the handle held", "ShapeList.GetEntity", function()
                local shape = entity()
                return function(n) shape.colour = n % 2 == 0 and RED or WHITE end
            end },
        } } },
    },

    -- run 19: world search costs

    { api = "NPCList.All", run = 19,
        answer = {
            { "here: npcs, locs within 10 and 30, all locs, ground stacks", function()
                local c = here()
                return ("npcs %d; locs %d, %d, all %d; stacks %d"):format(#NPCList.All(), #LocList.ByDistance(c, 10, true),
                    #LocList.ByDistance(c, 30, true), #LocList.All(), #ObjStackList.All())
            end },
        },
        limit = calls(NPCList.All),
        at = { 10, 100 },
        limitWhat = "searches in one frame",
        ways = { { what = "an NPC here found by name", ways = {
            { "ByName", "NPCList.ByName", function()
                local name = someNpc()
                return function() return NPCList.ByName(name)[1] end
            end },
            { "All, then displayName compared", "NPCList.All", function()
                local name = someNpc()
                return function()
                    for _, n in ipairs(NPCList.All()) do
                        if n.displayName == name then return n end
                    end
                end
            end },
            { "ByDistance 30, then displayName compared", "NPCList.ByDistance", function()
                local name, c = someNpc(), here()
                return function()
                    for _, n in ipairs(NPCList.ByDistance(c, 30)) do
                        if n.displayName == name then return n end
                    end
                end
            end },
        } } },
    },
    { api = "NPCList.ByName", run = 19,
        limit = function()
            local name = someNpc()
            return function(n)
                for _ = 1, n do NPCList.ByName(name) end
            end
        end,
        at = { 10, 100 },
        limitWhat = "searches in one frame",
    },
    { api = "NPCList.ByDistance", run = 19,
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do NPCList.ByDistance(c, 30) end
            end
        end,
        at = { 10, 100 },
        limitWhat = "searches within 30 in one frame",
    },
    { api = "LocList.All", run = 19,
        limit = calls(LocList.All),
        at = { 1, 10 },
        limitWhat = "searches in one frame",
    },
    { api = "LocList.ByDistance", run = 19,
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do LocList.ByDistance(c, 10, true) end
            end
        end,
        at = { 10, 100 },
        limitWhat = "searches within 10 in one frame",
    },
    { api = "LocList.ByName", run = 19,
        limit = function()
            local name = someLoc()
            return function(n)
                for _ = 1, n do LocList.ByName(name) end
            end
        end,
        at = { 10, 100 },
        limitWhat = "searches in one frame",
    },
    { api = "ObjStackList.All", run = 19,
        limit = calls(ObjStackList.All),
        at = { 100, 1000 },
        limitWhat = "searches in one frame",
    },
    { api = "ObjStackList.ByDistance", run = 19,
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do ObjStackList.ByDistance(c, 30) end
            end
        end,
        at = { 100, 1000 },
        limitWhat = "searches within 30 in one frame",
    },
    { api = "ScreenConvert.CoordGridToScreen", run = 19,
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do ScreenConvert.CoordGridToScreen(c, 0) end
            end
        end,
    },
    { api = "ScreenConvert.Vector3ToScreen", run = 19,
        limit = function()
            local at = Player.GetEntity().position
            return function(n)
                for _ = 1, n do ScreenConvert.Vector3ToScreen(at) end
            end
        end,
    },
    { api = "ScreenConvert.ScreenToCoordGrid", run = 19,
        limit = function()
            return function(n)
                for _ = 1, n do ScreenConvert.ScreenToCoordGrid(400, 300) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "Camera.GetPosition", run = 19,
        limit = calls(Camera.GetPosition),
    },
}

for _, more in ipairs(MORE) do
    table.move(more.rows, 1, #more.rows, #CATALOG + 1, CATALOG)
end

-- rows to run, false for all
local RUN = APICHECK_SWEEP_RUN
if RUN == nil then RUN = 31 elseif RUN == false then RUN = nil end

function sweep.steps(t)
    return kit.steps(t, CATALOG, RUN)
end

return sweep
