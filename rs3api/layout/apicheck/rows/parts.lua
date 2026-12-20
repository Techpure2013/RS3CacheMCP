-- Run 24 rows: combo, sprite, line, model and model group parts

local kit = require("kit")
local ways = require("ways")

local parts = {}

local out = ways.outcome
-- coins and a bronze sword
local COINS, SWORD = 995, 1277

-- hosts go with kit.clear
function parts.clear() end

local function v3(x, y, z) return Vector3.new(x, y, z) end
local function xyz(v) return v and ("%g,%g,%g"):format(v.x, v.y, v.z) or "nil" end

-- as Drop Log 2.0.0 makes one, 24 tall
local function combo(p, count)
    local c = ui.ComboField.new(p)
    c.stylesheetID = id.StyleSheet.COMBO_DEFAULT
    c:SetPos(320, 0)
    c:SetSize(240, 24)
    c.entryHeight = 24
    c.dropdownMaxVisibleEntries = 8
    for i = 1, count or 0 do c:Add("Entry " .. i, i) end
    return c
end

local function line(p, i)
    local l = ui.Line.new(p)
    i = i or 1
    l:SetPos((i - 1) % 10 * 90, (i - 1) // 10 % 11 * 20)
    l:SetSize(80, 18)
    return l
end

local function model(p)
    local m = ui.Model.new(p)
    m:SetSize(100, 100)
    m:SetModel(ui.ModelType.OBJECT, COINS)
    return m
end

local function group(p)
    local g = ui.ModelGroup.new(p)
    g:SetSize(200, 200)
    return g
end

-- creators-kit makes ModelCameraInfo, the docs ModelCamera
local function camera()
    local Cam = ui.ModelCameraInfo or ui.ModelCamera
    local c = Cam.new()
    c:SetPosition(v3(0, 0, -1000), 0)
    c:SetLookAt(v3(0, 0, 0), 0)
    c.useLookAt = true
    return c
end

local function selection(c)
    return ("selectedID %s, hasSelection %s"):format(tostring(c.selectedID), tostring(c.hasSelection))
end

--
-- combo fields
--

local combos = {
    { api = "ui.ComboField.new", run = 24,
        churn = function(p) return combo(p) end, churnAt = { 50, 200 },
    },
    { api = "ui.ComboField#Add", run = 24,
        limit = function(p)
            local c = combo(p)
            return function(n)
                c:Clear()
                for i = 1, n do c:Add("Entry " .. i, i) end
            end
        end,
        at = { 100, 500 },
        limitApis = "ui.ComboField#Clear, ui.ComboField#Add",
        limitWhat = "a Clear, then that many Adds",
    },
    { api = "ui.ComboField#Remove", run = 24,
        limit = function(p)
            local c = combo(p)
            return function(n)
                for i = 1, n do c:Add("Entry " .. i, i) end
                for i = 1, n do c:Remove(i) end
            end
        end,
        at = { 100, 500 },
        limitApis = "ui.ComboField#Add, ui.ComboField#Remove",
        limitWhat = "that many Adds, then as many Removes",
    },
    { api = "ui.ComboField#Select", run = 24,
        limit = function(p)
            local c = combo(p, 100)
            return function(n)
                for i = 1, n do c:Select(i % 100 + 1, false) end
            end
        end,
        limitWhat = "Select with no events, in one frame",
    },
    { api = "ui.ComboField#Select", run = 25,
        answer = { { "ids 1 to 10, Select 5 with and without events: selectedID, label", function()
            local c = combo(kit.host(), 10)
            local quiet = out(function() return c:Select(5, false) end)
            local first = selection(c) .. ", " .. tostring(c.selectedLabel)
            local loud = out(function() return c:Select(7) end)
            return ("Select(5, false) %s: %s; Select(7) %s: %s, %s"):format(quiet, first, loud, selection(c),
                tostring(c.selectedLabel))
        end } },
    },
    -- run 24: UnselectAll() wants a boolean
    { api = "ui.ComboField#UnselectAll", run = 25,
        answer = { { "Select 5, then UnselectAll(false), then again", function()
            local c = combo(kit.host(), 10)
            c:Select(5, false)
            local before = selection(c)
            local got = out(function() return c:UnselectAll(false) end)
            local after = selection(c)
            local again = out(function() return c:UnselectAll(false) end)
            return ("%s; %s, %s; again %s"):format(before, got, after, again)
        end } },
        refuse = { { "no argument", function() return out(function() return combo(kit.host(), 10):UnselectAll() end) end } },
        limit = function(p)
            local c = combo(p, 100)
            return function(n)
                for _ = 1, n do
                    c:Select(5, false)
                    c:UnselectAll(false)
                end
            end
        end,
        limitApis = "ui.ComboField#Select, ui.ComboField#UnselectAll",
        limitWhat = "a Select and an UnselectAll, pairs in one frame",
        ways = { { what = "a combo of 100, cleared every other change", ways = {
            { "UnselectAll every time", "ui.ComboField#UnselectAll", function(p)
                local c = combo(p, 100)
                return function(n)
                    if n % 2 == 0 then c:Select(5, false) else c:UnselectAll(false) end
                end
            end },
            { "UnselectAll only when hasSelection", "ui.ComboField#UnselectAll", function(p)
                local c = combo(p, 100)
                return function(n)
                    if n % 2 == 0 then c:Select(5, false) elseif c.hasSelection then c:UnselectAll(false) end
                end
            end },
        } } },
    },
}

--
-- sprites and lines
--

-- ui.Sprite has no AlignTo in game
local drawn = {
    { api = "ui.Line.new", run = 24,
        answer = { { "SetSize(200, 1), then width = 10: width, height", function()
            local l = ui.Line.new(kit.host())
            l:SetSize(200, 1)
            local sized = ("%s x %s"):format(tostring(l.width), tostring(l.height))
            l.width = 10
            return ("after SetSize %s; after width = 10, %s x %s, invert %s"):format(sized, tostring(l.width),
                tostring(l.height), tostring(l.invert))
        end } },
        churn = line, churnAt = { 100, 500 },
        ways = { { what = "100 strokes drawn and kept", ways = {
            { "a ui.Line each", "ui.Line.new", function(p)
                local list = {}
                for i = 1, 100 do list[i] = line(p, i) end
                return function(n)
                    for i = 1, 100 do list[i].invert = n % 2 == 0 end
                end
            end },
            { "one Canvas, AddLine each", "ui.Canvas#AddLine", function(p)
                local c = ui.Canvas.new(p)
                c:SetSize(900, 220)
                return function(n)
                    c:Clear()
                    for i = 1, 100 do
                        local x, y = (i - 1) % 10 * 90, (i - 1) // 10 % 11 * 20
                        if n % 2 == 0 then c:AddLine(x, y, x + 80, y + 18, 1, 0xFFFFFFFF)
                        else c:AddLine(x, y + 18, x + 80, y, 1, 0xFFFFFFFF) end
                    end
                end
            end },
        } } },
    },
}

--
-- models
--

local models = {
    { api = "ui.Model.new", run = 24,
        answer = { { "made, then SetModel(OBJECT, coins): type, ids, object", function()
            local m = ui.Model.new(kit.host())
            local made = ("%s %s"):format(tostring(m.modelType), tostring(m.modelID1))
            m:SetModel(ui.ModelType.OBJECT, COINS)
            return ("as made %s; then type %s id %s, object %s"):format(made, tostring(m.modelType),
                tostring(m.modelID1), tostring(m.associatedObjectID))
        end } },
        churn = model, churnAt = { 10, 50 },
        ways = { { what = "a model swapped between two items each change", ways = {
            { "SetModel(OBJECT, id)", "ui.Model#SetModel", function(p)
                local m = model(p)
                return function(n) m:SetModel(ui.ModelType.OBJECT, n % 2 == 0 and COINS or SWORD) end
            end },
            { "SetAssociatedObject(id)", "ui.Model#SetAssociatedObject", function(p)
                local m = model(p)
                return function(n) m:SetAssociatedObject(n % 2 == 0 and COINS or SWORD) end
            end },
            { "associatedObjectID written", "ui.Model#SetAssociatedObject", function(p)
                local m = model(p)
                return function(n) m.associatedObjectID = n % 2 == 0 and COINS or SWORD end
            end },
        } } },
    },
    -- run 24: visible read-only, rotation refused
    { api = "ui.Model.new", run = 25,
        answer = { { "rotation read: type, tostring, a field", function()
            local m = model(kit.host())
            local r = m.rotation
            return ("%s; %s; x %s"):format(type(r), out(function() return tostring(r) end),
                out(function() return r.x end))
        end } },
        refuse = {
            { "visible written", function() return out(function() model(kit.host()).visible = false end) end },
            { "rotation written with a Vector3.new", function()
                return out(function() model(kit.host()).rotation = v3(0.5, 0, 0) end)
            end },
        },
    },
    { api = "ui.Model#SetModel", run = 24,
        answer = { { "OBJECT coins, NONE, OBJECT -1: type and id after each", function()
            local m = ui.Model.new(kit.host())
            local seen = {}
            for _, pick in ipairs({ { "OBJECT", COINS }, { "NONE", 0 }, { "OBJECT", -1 } }) do
                local got = out(function() return m:SetModel(ui.ModelType[pick[1]], pick[2]) end)
                seen[#seen + 1] = ("%s %d: %s, type %s id %s"):format(pick[1], pick[2], got, tostring(m.modelType),
                    tostring(m.modelID1))
            end
            return table.concat(seen, "; ")
        end } },
        refuse = { { "a type that isn't one, 99", function()
            return out(function() return model(kit.host()):SetModel(99, COINS) end)
        end } },
        limit = function(p)
            local m = model(p)
            return function(n)
                for i = 1, n do m:SetModel(ui.ModelType.OBJECT, i % 2 == 0 and COINS or SWORD) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "ui.Model#SetAssociatedObject", run = 24,
        answer = { { "coins x1 and x1000: object, quantity, type", function()
            local m = ui.Model.new(kit.host())
            m:SetAssociatedObject(COINS)
            local one = ("%s x%s, type %s"):format(tostring(m.associatedObjectID), tostring(m.associatedObjectQuantity),
                tostring(m.modelType))
            m:SetAssociatedObject(COINS, 1000)
            return ("%s; %s x%s"):format(one, tostring(m.associatedObjectID), tostring(m.associatedObjectQuantity))
        end } },
        refuse = { { "an id that isn't an item, -5", function()
            return out(function() return model(kit.host()):SetAssociatedObject(-5) end)
        end } },
        limit = function(p)
            local m = model(p)
            return function(n)
                for i = 1, n do m:SetAssociatedObject(i % 2 == 0 and COINS or SWORD) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "ui.Model#SetTransform", run = 25,
        answer = { { "position 0,10,0, yaw 0.5, scale 2, over 0 ms: offsets read", function()
            local m = model(kit.host())
            local got = out(function() return m:SetTransform(v3(0, 10, 0), v3(0.5, 0, 0), v3(2, 2, 2), 0) end)
            return ("%s; worldOffset %s, screenOffset %s"):format(got, out(function() return xyz(m.worldOffset) end),
                out(function() return xyz(m.screenOffset) end))
        end } },
        refuse = { { "nil for the scale", function()
            return out(function() return model(kit.host()):SetTransform(v3(0, 0, 0), v3(0, 0, 0), nil, 0) end)
        end } },
        limit = function(p)
            local m = model(p)
            local at, turn, size = v3(0, 0, 0), v3(0, 0, 0), v3(1, 1, 1)
            return function(n)
                for i = 1, n do
                    turn.x = i % 7 * 0.1
                    m:SetTransform(at, turn, size, 0)
                end
            end
        end,
        at = { 100, 1000 },
        ways = { { what = "a model turned each change", ways = {
            { "SetTransform, new Vector3s", "ui.Model#SetTransform", function(p)
                local m = model(p)
                return function(n) m:SetTransform(v3(0, 0, 0), v3(n % 7 * 0.1, 0, 0), v3(1, 1, 1), 0) end
            end },
            { "SetTransform, Vector3s kept", "ui.Model#SetTransform", function(p)
                local m = model(p)
                local at, turn, size = v3(0, 0, 0), v3(0, 0, 0), v3(1, 1, 1)
                return function(n)
                    turn.x = n % 7 * 0.1
                    m:SetTransform(at, turn, size, 0)
                end
            end },
        } } },
    },
    { api = "ui.Model#ResetEnvironment", run = 24,
        answer = { { "ambient 0.5 by SetLighting, then ResetEnvironment: ambient", function()
            local m = model(kit.host())
            local was = m.environment.ambient
            m:SetLighting(0.5, 1, 0, v3(1, 1, 1), v3(0, 0, -1), -1)
            local lit = m.environment.ambient
            local got = out(function() return m:ResetEnvironment() end)
            return ("as made %s, lit %s; %s, then %s"):format(tostring(was), tostring(lit), got,
                tostring(m.environment.ambient))
        end } },
        limit = function(p)
            local m = model(p)
            return function(n)
                for _ = 1, n do m:ResetEnvironment() end
            end
        end,
        at = { 100, 1000 },
        ways = { { what = "a model's lighting put back each change", ways = {
            { "ResetEnvironment", "ui.Model#ResetEnvironment", function(p)
                local m = model(p)
                return function(n)
                    if n % 2 == 0 then m:SetLighting(0.5, 1, 0, v3(1, 1, 1), v3(0, 0, -1), -1)
                    else m:ResetEnvironment() end
                end
            end },
            { "a kept environment written back", "ui.Model#ResetEnvironment", function(p)
                local m = model(p)
                local saved = m.environment
                return function(n)
                    if n % 2 == 0 then m:SetLighting(0.5, 1, 0, v3(1, 1, 1), v3(0, 0, -1), -1)
                    else m.environment = saved end
                end
            end },
        } } },
    },
}

--
-- model groups and their cameras
--

local function cams(g)
    local seen = {}
    for i = -1, 3 do seen[#seen + 1] = ("%d %s"):format(i, tostring(g:IsValidCameraID(i))) end
    return table.concat(seen, ", ")
end

local groups = {
    { api = "ui.ModelGroup.new", run = 24,
        answer = { { "as made: activeCameraID, activeCamera, valid ids", function()
            local g = group(kit.host())
            return ("active %s, camera %s; %s"):format(tostring(g.activeCameraID), out(function() return g.activeCamera end),
                cams(g))
        end } },
        churn = group, churnAt = { 10, 50 },
    },
    -- run 24: AddCamera() with no camera refused
    { api = "ui.ModelGroup#AddCamera", run = 25,
        answer = { { "which camera type exists; one set up camera added twice: indexes", function()
            local g = group(kit.host())
            local cam = camera()
            local a = out(function() return g:AddCamera(cam) end)
            local b = out(function() return g:AddCamera(cam) end)
            return ("ModelCameraInfo %s, ModelCamera %s; %s then %s; %s"):format(
                out(function() return type(ui.ModelCameraInfo) end), out(function() return type(ui.ModelCamera) end),
                a, b, cams(g))
        end } },
        refuse = { { "no camera", function() return out(function() return group(kit.host()):AddCamera() end) end } },
        limit = function(p)
            local g, cam = group(p), camera()
            return function(n)
                for _ = 1, n do g:DeleteCamera(g:AddCamera(cam)) end
            end
        end,
        at = { 10, 100 },
        limitApis = "ui.ModelGroup#AddCamera, ui.ModelGroup#DeleteCamera",
        limitWhat = "an AddCamera and a DeleteCamera, pairs in one frame",
    },
    { api = "ui.ModelGroup#SwitchCamera", run = 24,
        answer = { { "to an added camera, then to 99: returns, activeCameraID", function()
            local g = group(kit.host())
            local k = g:AddCamera(camera())
            local NONE = ui.ModelCameraTransition.NONE
            local first = out(function() return g:SwitchCamera(k, NONE, -1, 0) end)
            local active = tostring(g.activeCameraID)
            local missing = out(function() return g:SwitchCamera(99, NONE, -1, 0) end)
            return ("added %d: %s, active %s; 99: %s, active %s"):format(k, first, active, missing, tostring(g.activeCameraID))
        end } },
        limit = function(p)
            local g = group(p)
            local a, b = g:AddCamera(camera()), g:AddCamera(camera())
            local NONE = ui.ModelCameraTransition.NONE
            return function(n)
                for i = 1, n do g:SwitchCamera(i % 2 == 0 and a or b, NONE, -1, 0) end
            end
        end,
        at = { 100, 1000 },
        ways = { { what = "a model group's view swapped each change", ways = {
            { "two cameras kept, SwitchCamera", "ui.ModelGroup#SwitchCamera", function(p)
                local g = group(p)
                model(g)
                local a, b = g:AddCamera(camera()), g:AddCamera(camera())
                local NONE = ui.ModelCameraTransition.NONE
                return function(n) g:SwitchCamera(n % 2 == 0 and a or b, NONE, -1, 0) end
            end },
            { "DeleteCamera, then AddCamera and SwitchCamera", "ui.ModelGroup#DeleteCamera", function(p)
                local g = group(p)
                model(g)
                local NONE = ui.ModelCameraTransition.NONE
                local k = g:AddCamera(camera())
                g:SwitchCamera(k, NONE, -1, 0)
                return function()
                    g:DeleteCamera(k)
                    k = g:AddCamera(camera())
                    g:SwitchCamera(k, NONE, -1, 0)
                end
            end, most = 256 },
        } } },
    },
    { api = "ui.ModelGroup#DeleteCamera", run = 24,
        answer = { { "the active camera deleted: valid ids, activeCameraID, activeCamera", function()
            local g = group(kit.host())
            local k = g:AddCamera(camera())
            g:SwitchCamera(k, ui.ModelCameraTransition.NONE, -1, 0)
            local got = out(function() return g:DeleteCamera(k) end)
            return ("%s; %s; active %s, camera %s"):format(got, cams(g), tostring(g.activeCameraID),
                out(function() return g.activeCamera end))
        end } },
        refuse = { { "an index never added, 99", function()
            return out(function() return group(kit.host()):DeleteCamera(99) end)
        end } },
    },
}

parts.rows = {}
for _, list in ipairs({ combos, drawn, models, groups }) do
    table.move(list, 1, #list, #parts.rows + 1, parts.rows)
end

return parts
