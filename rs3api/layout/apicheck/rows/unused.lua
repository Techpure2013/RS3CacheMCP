-- Runs 26 and 27: parts no plugin uses yet

local kit = require("kit")
local ways = require("ways")

local unused = {}

local out = ways.outcome
local NAME = "apicheck:u"
local SPRITE = id.Sprite.AIF_PAGINATION_BUTTONS_3
local COINS, SWORD = 995, 1277
local made = {}

-- shapes made here, by name
function unused.clear()
    for name, kind in pairs(made) do
        if kind == "instance" and ShapeList.GetInstance(name) then ShapeList.DestroyInstance(name) end
        if kind == "entity" and ShapeList.GetEntity(name) then ShapeList.DestroyEntity(name) end
        if kind == "data" and ShapeData.IsRegistered(name) then ShapeData.Unregister(name) end
        made[name] = nil
    end
end

local function v3(x, y, z) return Vector3.new(x, y, z) end

--
-- step makers shared by most rows
--

-- n calls on one kept thing
local function each(make, call)
    return function(p)
        local it = make(p)
        return function(n)
            for i = 1, n do call(it, i) end
        end
    end
end

-- 100 reads, client or a Lua copy
local function reread(api, what, make, read)
    return { what = what, ways = {
        { "read from the client each time", api, function(p)
            local it = make(p)
            return function()
                for i = 1, 100 do read(it, i) end
            end
        end },
        { "read once, kept in Lua", api, function(p)
            local it, kept = make(p), {}
            for i = 1, 100 do kept[i] = read(it, i) end
            return function()
                for i = 1, 100 do local _ = kept[i] end
            end
        end },
    } }
end

-- the same value set again, or skipped
local function resend(api, what, make, set)
    return { what = what, ways = {
        { "set every change", api, function(p)
            local it = make(p)
            return function() set(it) end
        end },
        { "skipped when Lua says unchanged", api, function(p)
            local it, done = make(p), false
            return function()
                if not done then
                    set(it)
                    done = true
                end
            end
        end },
    } }
end

--
-- part makers
--

local function list(p, n)
    local l = ui.List.new(p)
    l:SetSize(300, 200)
    l.entryHeight = 20
    for i = 1, n or 100 do l:Add("Entry " .. i, i) end
    return l
end

local function carousel(p, n)
    local c = ui.Carousel.new(p)
    c:SetSize(300, 40)
    for i = 1, n or 100 do c:Add(i, "Entry " .. i) end
    return c
end

-- never drawn empty: a suspected crash
local function radio(p, n)
    local r = ui.RadioGroup.new(p)
    r:SetSize(300, 200)
    for i = 1, n or 10 do r:Add(i, "Option " .. i) end
    return r
end

local function combo(p, n)
    local c = ui.ComboField.new(p)
    c.stylesheetID = id.StyleSheet.COMBO_DEFAULT
    c:SetSize(240, 24)
    for i = 1, n or 100 do c:Add("Entry " .. i, i) end
    return c
end

local function label(p)
    local l = ui.Text.new(p)
    l:SetSize(88, 18)
    l.content = "Item"
    return l
end

local function check(p)
    local c = ui.Check.new(p)
    c:SetSize(88, 18)
    c.label = "Check"
    return c
end

local function icon(p)
    local s = ui.Sprite.new(p)
    s.spriteID = SPRITE
    s:SetSize(18, 18)
    return s
end

local function model(p)
    local m = ui.Model.new(p)
    m:SetSize(100, 100)
    m:SetModel(ui.ModelType.OBJECT, COINS)
    return m
end

local function camera()
    local c = ui.ModelCameraInfo.new()
    c:SetPosition(v3(0, 0, -1000), 0)
    c:SetLookAt(v3(0, 0, 0), 0)
    c.useLookAt = true
    return c
end

-- a group, its camera index, a model
local function group(p)
    local g = ui.ModelGroup.new(p)
    g:SetSize(200, 200)
    local k = g:AddCamera(camera())
    g:SwitchCamera(k, ui.ModelCameraTransition.NONE, -1, 0)
    model(g)
    return g, k
end

-- the group's camera, a copy
local function view(p)
    local g, k = group(p)
    -- docs show GetCamera() with no index
    local ok, cam = pcall(g.GetCamera, g, k)
    if ok and cam then return cam end
    return g.activeCamera
end

local function grid(p)
    local g = ui.Grid.new(p)
    g:SetSize(300, 200)
    return g
end

-- three pages, a rectangle on each
local function paged(p, kind)
    local l = (kind or ui.PagedLayer).new(p)
    l:SetSize(300, 200)
    l.numPages = 3
    for i = 0, 2 do
        l.activePage = i
        ui.Rectangle.new(l):SetSize(100, 50)
    end
    l.activePage = 0
    return l
end

local function overlay(p)
    local o = ui.RadialProgressOverlay.new(p)
    o:SetSize(40, 40)
    return o
end

local function canvas(p)
    local c = ui.Canvas.new(p)
    c:SetSize(300, 200)
    return c
end

--
-- model leftovers and the Select order
--

local models = {
    { api = "ui.ComboField#Select", run = 26,
        answer = { { "labels c, a, b as ids 1, 2, 3: Select 1, 2, 3", function()
            local c = ui.ComboField.new(kit.host())
            c:SetSize(240, 24)
            c:Add("c", 1)
            c:Add("a", 2)
            c:Add("b", 3)
            local seen = {}
            for i = 1, 3 do
                c:Select(i, false)
                seen[i] = ("%d: id %s %s"):format(i, tostring(c.selectedID), tostring(c.selectedLabel))
            end
            return table.concat(seen, "; ")
        end } },
    },
    { api = "ui.Model.new", run = 26,
        ways = { { what = "an item shown, a different one each change", ways = {
            { "one model kept, SetModel", "ui.Model#SetModel", function(p)
                local m = model(p)
                return function(n) m:SetModel(ui.ModelType.OBJECT, n % 2 == 0 and COINS or SWORD) end
            end },
            { "a new model each change, the old destroyed", "ui.Model.new", function(p)
                local m = model(p)
                return function(n)
                    m:Destroy()
                    m = model(p)
                    m:SetModel(ui.ModelType.OBJECT, n % 2 == 0 and COINS or SWORD)
                end
            end, most = 64 },
        } } },
    },
    { api = "ui.ModelGroup.new", run = 26,
        ways = { { what = "a scene's item swapped each change", ways = {
            { "group kept, its model SetModel", "ui.ModelGroup.new", function(p)
                local g = ui.ModelGroup.new(p)
                g:SetSize(200, 200)
                g:SwitchCamera(g:AddCamera(camera()), ui.ModelCameraTransition.NONE, -1, 0)
                local m = model(g)
                return function(n) m:SetModel(ui.ModelType.OBJECT, n % 2 == 0 and COINS or SWORD) end
            end },
            { "group destroyed and made again", "ui.ModelGroup.new", function(p)
                local g = group(p)
                return function()
                    g:Destroy()
                    g = group(p)
                end
            end, most = 32 },
        } } },
    },
    { api = "ui.ModelGroup#AddCamera", run = 26,
        ways = { { what = "a new view each change", ways = {
            { "one kept camera added, switched, the old deleted", "ui.ModelGroup#AddCamera", function(p)
                local g, k = group(p)
                local cam = camera()
                return function()
                    local next = g:AddCamera(cam)
                    g:SwitchCamera(next, ui.ModelCameraTransition.NONE, -1, 0)
                    g:DeleteCamera(k)
                    k = next
                end
            end, most = 256 },
            { "a new camera made each change", "ui.ModelGroup#AddCamera", function(p)
                local g, k = group(p)
                return function()
                    local next = g:AddCamera(camera())
                    g:SwitchCamera(next, ui.ModelCameraTransition.NONE, -1, 0)
                    g:DeleteCamera(k)
                    k = next
                end
            end, most = 256 },
        } } },
    },
    { api = "ui.ModelGroup#GetCamera", run = 26,
        answer = { { "GetCamera(index) and GetCamera(): types; a copy changed, read again", function()
            local g, k = group(kit.host())
            local cam = g:GetCamera(k)
            local none = out(function() return g:GetCamera() end)
            local before = tostring(cam.fov)
            cam:SetFOV(30, 0)
            return ("GetCamera(%d) %s, GetCamera() %s; fov %s, copy set to 30, group's %s, active %s"):format(k,
                type(cam), none, before, tostring(g:GetCamera(k).fov), tostring(g.activeCamera and g.activeCamera.fov))
        end } },
        limit = each(group, function(g) g:GetCamera(0) end),
        ways = { reread("ui.ModelGroup#GetCamera", "the camera's fov read 100 times", group,
            function(g) return g:GetCamera(0).fov end) },
    },
    { api = "ui.ModelGroup#IsValidCameraID", run = 26,
        limit = each(group, function(g, i) g:IsValidCameraID(i % 4) end),
        ways = { reread("ui.ModelGroup#IsValidCameraID", "is camera 0 there, read 100 times", group,
            function(g) return g:IsValidCameraID(0) end) },
    },
    { api = "ui.Model#SetLighting", run = 26,
        answer = { { "ambient 0.5, sun red from above: environment read", function()
            local m = model(kit.host())
            m:SetLighting(0.5, 1.5, 0, v3(1, 0, 0), v3(0, -1, 0), -1)
            local e = m.environment
            return ("ambient %s contrast %s envMap %s"):format(tostring(e.ambient), tostring(e.contrast),
                tostring(e.envMapID))
        end } },
        limit = each(model, function(m, i) m:SetLighting(i % 2 == 0 and 0.5 or 0.9, 1, 0, v3(1, 1, 1), v3(0, 0, -1), -1) end),
        at = { 100, 1000 },
        ways = { resend("ui.Model#SetLighting", "a model's lighting set to the same", model,
            function(m) m:SetLighting(0.5, 1, 0, v3(1, 1, 1), v3(0, 0, -1), -1) end) },
    },
    { api = "ui.Model#SetRecolour", run = 26,
        answer = { { "slot 0 and slot 16: returns", function()
            local m = model(kit.host())
            return ("0 %s; 16 %s"):format(out(function() return m:SetRecolour(0, 100, 200) end),
                out(function() return m:SetRecolour(16, 100, 200) end))
        end } },
        limit = each(model, function(m, i) m:SetRecolour(i % 16, 100, 200) end),
        at = { 100, 1000 },
        ways = { resend("ui.Model#SetRecolour", "a model's recolour set to the same", model,
            function(m) m:SetRecolour(0, 100, 200) end) },
    },
    { api = "ui.Model#SetRematerial", run = 26,
        answer = { { "slot 0 and slot 16: returns", function()
            local m = model(kit.host())
            return ("0 %s; 16 %s"):format(out(function() return m:SetRematerial(0, 1, 2) end),
                out(function() return m:SetRematerial(16, 1, 2) end))
        end } },
        limit = each(model, function(m, i) m:SetRematerial(i % 16, 1, 2) end),
        at = { 100, 1000 },
        ways = { resend("ui.Model#SetRematerial", "a model's rematerial set to the same", model,
            function(m) m:SetRematerial(0, 1, 2) end) },
    },
    { api = "ui.Model#RestartAnimation", run = 26,
        limit = each(model, function(m, i) m:RestartAnimation(i) end),
        at = { 100, 1000 },
        ways = { resend("ui.Model#RestartAnimation", "a model's animation restarted at tick 0", model,
            function(m) m:RestartAnimation(0) end) },
    },
}

--
-- model cameras, through GetCamera copies
--

local function camRow(api, answer, call, bad)
    return { api = api, run = 26,
        answer = { answer },
        refuse = { { bad[1], function()
            local cam = view(kit.host())
            return out(function() return bad[2](cam) end)
        end } },
        limit = each(view, call),
        at = { 100, 1000 },
        ways = { resend(api, "a camera copy set to the same", view, function(cam) call(cam, 0) end) },
    }
end

local cameras = {
    camRow("ui.ModelCamera#SetFOV", { "60 over 0 ms, then 45 over 500 ms: fov after", function()
        local cam = view(kit.host())
        cam:SetFOV(60, 0)
        local now = tostring(cam.fov)
        cam:SetFOV(45, 500)
        return ("%s; then %s, in transition %s"):format(now, tostring(cam.fov), tostring(cam.isTransitionInProgress))
    end }, function(cam, i) cam:SetFOV(60 + i % 2, 0) end, { "a string", function(cam) return cam:SetFOV("x", 0) end }),
    camRow("ui.ModelCamera#SetPosition", { "0,100,-500: position after", function()
        local cam = view(kit.host())
        cam:SetPosition(v3(0, 100, -500), 0)
        local at = cam.position
        return ("%s,%s,%s"):format(tostring(at.x), tostring(at.y), tostring(at.z))
    end }, function(cam, i) cam:SetPosition(v3(0, i % 2, -500), 0) end, { "nil", function(cam) return cam:SetPosition(nil, 0) end }),
    camRow("ui.ModelCamera#SetLookAt", { "0,50,0: lookAt after", function()
        local cam = view(kit.host())
        cam:SetLookAt(v3(0, 50, 0), 0)
        local at = cam.lookAt
        return ("%s,%s,%s"):format(tostring(at.x), tostring(at.y), tostring(at.z))
    end }, function(cam, i) cam:SetLookAt(v3(0, i % 2, 0), 0) end, { "nil", function(cam) return cam:SetLookAt(nil, 0) end }),
    camRow("ui.ModelCamera#SetYawPitchRoll", { "0.5,0,0: yawPitchRoll after", function()
        local cam = view(kit.host())
        cam:SetYawPitchRoll(v3(0.5, 0, 0), 0)
        local at = cam.yawPitchRoll
        return ("%s,%s,%s"):format(tostring(at.x), tostring(at.y), tostring(at.z))
    end }, function(cam, i) cam:SetYawPitchRoll(v3(i % 2 * 0.1, 0, 0), 0) end,
        { "a number", function(cam) return cam:SetYawPitchRoll(5, 0) end }),
    camRow("ui.ModelCamera#SetClipPlanes", { "10 to 5000: nearPlane, farPlane", function()
        local cam = view(kit.host())
        cam:SetClipPlanes(10, 5000)
        return ("%s %s"):format(tostring(cam.nearPlane), tostring(cam.farPlane))
    end }, function(cam, i) cam:SetClipPlanes(10 + i % 2, 5000) end,
        { "far before near, 500 then 10", function(cam)
            cam:SetClipPlanes(500, 10)
            return ("%s %s"):format(tostring(cam.nearPlane), tostring(cam.farPlane))
        end }),
    camRow("ui.ModelCamera#StartTransition", { "FADE, no mask, 500 ms: ratio, type, in progress", function()
        local cam = view(kit.host())
        cam:StartTransition(ui.ModelCameraTransition.FADE, -1, 500)
        return ("ratio %s type %s in progress %s complete %s"):format(tostring(cam.transitionRatio),
            tostring(cam.transitionType), tostring(cam.isTransitionInProgress), tostring(cam.isTransitionComplete))
    end }, function(cam) cam:StartTransition(ui.ModelCameraTransition.NONE, -1, 0) end,
        { "a transition that isn't one, 99", function(cam) return cam:StartTransition(99, -1, 0) end }),
    camRow("ui.ModelCamera#ClearTransition", { "after a 500 ms FADE: ratio, in progress", function()
        local cam = view(kit.host())
        cam:StartTransition(ui.ModelCameraTransition.FADE, -1, 500)
        cam:ClearTransition()
        return ("ratio %s in progress %s complete %s"):format(tostring(cam.transitionRatio),
            tostring(cam.isTransitionInProgress), tostring(cam.isTransitionComplete))
    end }, function(cam) cam:ClearTransition() end,
        { "an extra argument", function(cam) return cam:ClearTransition(5) end }),
}

--
-- npc customisation
--

local function custom() return ui.NPCCustomisation.new(true) end
-- run 26: SetModelSlot wants all five
local ZERO = Vector3.new(0, 0, 0)

local npcs = {
    { api = "ui.NPCCustomisation.new", run = 26,
        answer = { { "new(true), new(npc, false): player clone, models", function()
            local body = ui.NPCCustomisation.new(true)
            local npc = config.NPC.BURTHORPE_MAN3
            local head = out(function() return ui.NPCCustomisation.new(npc.id, false) end)
            return ("body: clone %s, models %s; from an npc: %s"):format(tostring(body.isPlayerClone),
                ways.plain(body.modelList), head)
        end } },
        limit = function()
            return function(n)
                for _ = 1, n do ui.NPCCustomisation.new(true) end
            end
        end,
        at = { 100, 1000 },
        ways = { { what = "a model's customisation swapped each change", ways = {
            { "two kept, written in turn", "ui.NPCCustomisation.new", function(p)
                local m, a, b = model(p), custom(), custom()
                return function(n) m.npcCustomisation = n % 2 == 0 and a or b end
            end },
            { "a new one each change", "ui.NPCCustomisation.new", function(p)
                local m = model(p)
                return function() m.npcCustomisation = custom() end
            end },
        } } },
    },
    { api = "ui.NPCCustomisation#SetModelSlot", run = 26, again = true,
        answer = { { "slot 0 model 100 scale 2, slot 12: model list", function()
            local c = custom()
            c:SetModelSlot(0, 100, 2.0, ZERO, ZERO)
            local high = out(function() return c:SetModelSlot(12, 100, 1.0, ZERO, ZERO) end)
            return ("%s; slot 12 %s"):format(ways.plain(c.modelList), high)
        end } },
        refuse = { { "a negative slot", function() return out(function() return custom():SetModelSlot(-1, 100, 1.0, ZERO, ZERO) end) end } },
        limit = each(custom, function(c, i) c:SetModelSlot(i % 12, 100, 1.0, ZERO, ZERO) end),
        ways = { resend("ui.NPCCustomisation#SetModelSlot", "slot 0 set to the same model", custom,
            function(c) c:SetModelSlot(0, 100, 1.0, ZERO, ZERO) end) },
    },
    { api = "ui.NPCCustomisation#SetModelSlotRecolour", run = 26, again = true,
        answer = { { "slot 0, recolour 0, 100 to 200: recolour list", function()
            local c = custom()
            c:SetModelSlot(0, 100, 1.0, ZERO, ZERO)
            c:SetModelSlotRecolour(0, 0, 100, 200)
            return ways.plain(c.modelRecolourList and c.modelRecolourList[0])
        end } },
        refuse = { { "recolour slot 16", function() return out(function() return custom():SetModelSlotRecolour(0, 16, 1, 2) end) end } },
        limit = each(custom, function(c, i) c:SetModelSlotRecolour(0, i % 16, 100, 200) end),
        ways = { resend("ui.NPCCustomisation#SetModelSlotRecolour", "a recolour set to the same", custom,
            function(c) c:SetModelSlotRecolour(0, 0, 100, 200) end) },
    },
    { api = "ui.NPCCustomisation#SetModelSlotRematerial", run = 26, again = true,
        answer = { { "slot 0, rematerial 0, 1 to 2: rematerial list", function()
            local c = custom()
            c:SetModelSlot(0, 100, 1.0, ZERO, ZERO)
            c:SetModelSlotRematerial(0, 0, 1, 2)
            return ways.plain(c.modelRematerialList and c.modelRematerialList[0])
        end } },
        refuse = { { "rematerial slot 16", function() return out(function() return custom():SetModelSlotRematerial(0, 16, 1, 2) end) end } },
        limit = each(custom, function(c, i) c:SetModelSlotRematerial(0, i % 16, 1, 2) end),
        ways = { resend("ui.NPCCustomisation#SetModelSlotRematerial", "a rematerial set to the same", custom,
            function(c) c:SetModelSlotRematerial(0, 0, 1, 2) end) },
    },
}

--
-- lists, carousels, radio groups, combos
--

local entries = {
    { api = "ui.List.new", run = 26, churn = function(p) return list(p, 10) end, churnAt = { 50, 200 } },
    { api = "ui.List#Add", run = 26,
        limit = function(p)
            local l = list(p, 0)
            return function(n)
                l:Clear()
                for i = 1, n do l:Add("Entry " .. i, i) end
            end
        end,
        at = { 100, 500 },
        limitApis = "ui.List#Clear, ui.List#Add",
        limitWhat = "a Clear, then that many Adds",
    },
    { api = "ui.List#HasEntry", run = 26,
        limit = each(list, function(l, i) l:HasEntry(i % 100 + 1) end),
        ways = { reread("ui.List#HasEntry", "a list of 100, each entry asked for", list,
            function(l, i) return l:HasEntry(i) end) },
    },
    { api = "ui.List#GetEntryEnabled", run = 26,
        limit = each(list, function(l, i) l:GetEntryEnabled(i % 100 + 1) end),
        ways = { reread("ui.List#GetEntryEnabled", "a list of 100, each entry's enabled read", list,
            function(l, i) return l:GetEntryEnabled(i) end) },
    },
    { api = "ui.List#GetEntryVisible", run = 26,
        limit = each(list, function(l, i) l:GetEntryVisible(i % 100 + 1) end),
        ways = { reread("ui.List#GetEntryVisible", "a list of 100, each entry's visible read", list,
            function(l, i) return l:GetEntryVisible(i) end) },
    },
    { api = "ui.List#GetEntrySelected", run = 26,
        limit = each(list, function(l, i) l:GetEntrySelected(i % 100 + 1) end),
    },
    { api = "ui.List#SetEntrySelected", run = 26,
        limit = each(list, function(l, i) l:SetEntrySelected(i % 100 + 1, i % 2 == 0, false) end),
        limitWhat = "SetEntrySelected with no events, in one frame",
    },
    { api = "ui.List#UnselectAll", run = 26,
        limit = each(list, function(l) l:UnselectAll() end),
    },
    { api = "ui.List#SetEntryEnabled", run = 26,
        answer = { { "entry 5 off, then 99: returns, read back", function()
            local l = list(kit.host(), 10)
            local got = l:SetEntryEnabled(5, false)
            return ("%s, enabled %s; 99 %s"):format(tostring(got), tostring(l:GetEntryEnabled(5)),
                out(function() return l:SetEntryEnabled(99, false) end))
        end } },
        limit = each(list, function(l, i) l:SetEntryEnabled(i % 100 + 1, i % 2 == 0) end),
        ways = { resend("ui.List#SetEntryEnabled", "entry 5 disabled again", list,
            function(l) l:SetEntryEnabled(5, false) end) },
    },
    { api = "ui.List#SetEntryVisible", run = 26,
        answer = { { "entry 5 hidden: returns, read back, how many entries", function()
            local l = list(kit.host(), 10)
            local got = l:SetEntryVisible(5, false)
            return ("%s, visible %s, entries %d"):format(tostring(got), tostring(l:GetEntryVisible(5)), #l.entries)
        end } },
        limit = each(list, function(l, i) l:SetEntryVisible(i % 100 + 1, i % 2 == 0) end),
        ways = { resend("ui.List#SetEntryVisible", "entry 5 hidden again", list,
            function(l) l:SetEntryVisible(5, false) end) },
    },
    { api = "ui.List#SetEntryIcon", run = 26,
        answer = { { "entry 5 an icon, then 99: returns", function()
            local l = list(kit.host(), 10)
            return ("%s; 99 %s"):format(out(function() return l:SetEntryIcon(5, SPRITE) end),
                out(function() return l:SetEntryIcon(99, SPRITE) end))
        end } },
        limit = each(list, function(l, i) l:SetEntryIcon(i % 100 + 1, SPRITE) end),
        ways = { resend("ui.List#SetEntryIcon", "entry 5 given the same icon", list,
            function(l) l:SetEntryIcon(5, SPRITE) end) },
    },
    { api = "ui.Carousel.new", run = 26, churn = function(p) return carousel(p, 10) end, churnAt = { 50, 200 } },
    { api = "ui.Carousel#Add", run = 26,
        limit = function(p)
            local c = carousel(p, 0)
            return function(n)
                c:Clear()
                for i = 1, n do c:Add(i, "Entry " .. i) end
            end
        end,
        at = { 100, 500 },
        limitApis = "ui.Carousel#Clear, ui.Carousel#Add",
        limitWhat = "a Clear, then that many Adds",
    },
    { api = "ui.Carousel#HasEntry", run = 26,
        limit = each(carousel, function(c, i) c:HasEntry(i % 100 + 1) end),
        ways = { reread("ui.Carousel#HasEntry", "a carousel of 100, each entry asked for", carousel,
            function(c, i) return c:HasEntry(i) end) },
    },
    { api = "ui.Carousel#GetEntryEnabled", run = 26,
        limit = each(carousel, function(c, i) c:GetEntryEnabled(i % 100 + 1) end),
        ways = { reread("ui.Carousel#GetEntryEnabled", "a carousel of 100, each entry's enabled read", carousel,
            function(c, i) return c:GetEntryEnabled(i) end) },
    },
    { api = "ui.Carousel#SetEntryEnabled", run = 26,
        answer = { { "entry 5 off, then 99: returns, read back", function()
            local c = carousel(kit.host(), 10)
            local got = c:SetEntryEnabled(5, false)
            return ("%s, enabled %s; 99 %s"):format(tostring(got), tostring(c:GetEntryEnabled(5)),
                out(function() return c:SetEntryEnabled(99, false) end))
        end } },
        limit = each(carousel, function(c, i) c:SetEntryEnabled(i % 100 + 1, i % 2 == 0) end),
        ways = { resend("ui.Carousel#SetEntryEnabled", "entry 5 disabled again", carousel,
            function(c) c:SetEntryEnabled(5, false) end) },
    },
    { api = "ui.ComboField#HasEntry", run = 26,
        limit = each(combo, function(c, i) c:HasEntry(i % 100 + 1) end),
        ways = { reread("ui.ComboField#HasEntry", "a combo of 100, each entry asked for", combo,
            function(c, i) return c:HasEntry(i) end) },
    },
    { api = "ui.RadioGroup.new", run = 26,
        churn = function(p) return radio(p, 3) end, churnAt = { 20, 100 },
        ways = { { what = "a radio group of 10, its labels renamed", ways = {
            { "Remove and Add each", "ui.RadioGroup#Remove, ui.RadioGroup#Add", function(p)
                local r = radio(p)
                return function(n)
                    for i = 1, 10 do
                        r:Remove(i)
                        r:Add(i, ("Option %d %d"):format(i, n % 2))
                    end
                end
            end, most = 128 },
            { "made again", "ui.RadioGroup.new", function(p)
                local r = radio(p)
                return function(n)
                    r:Destroy()
                    r = ui.RadioGroup.new(p)
                    r:SetSize(300, 200)
                    for i = 1, 10 do r:Add(i, ("Option %d %d"):format(i, n % 2)) end
                end
            end, most = 32 },
        } } },
    },
    { api = "ui.RadioGroup#Add", run = 26, again = true,
        answer = { { "ids 1 to 3, then 2 again, then 0: returns, chosen count", function()
            local r = radio(kit.host(), 3)
            return ("again %s; 0 %s; chosen %s"):format(out(function() return r:Add(2, "Again") end),
                out(function() return r:Add(0, "Zero") end), tostring(#r.selectedValues))
        end } },
        limit = function(p)
            local r = radio(p, 1)
            return function(n)
                for i = 2, n + 1 do r:Add(i, "Option " .. i) end
                for i = 2, n + 1 do r:Remove(i) end
            end
        end,
        at = { 10, 50 },
        limitApis = "ui.RadioGroup#Add, ui.RadioGroup#Remove",
        limitWhat = "that many Adds, then as many Removes",
        ways = { resend("ui.RadioGroup#Add", "option 5 added again", radio, function(r) r:Add(5, "Option 5") end) },
    },
    { api = "ui.RadioGroup#Remove", run = 26,
        ways = { { what = "option 10 taken out and put back", ways = {
            { "Remove and Add", "ui.RadioGroup#Remove", function(p)
                local r = radio(p)
                return function()
                    r:Remove(10)
                    r:Add(10, "Option 10")
                end
            end },
            { "SetOptionEnabled off and on", "ui.RadioGroup#SetOptionEnabled", function(p)
                local r = radio(p)
                return function(n) r:SetOptionEnabled(10, n % 2 == 0) end
            end },
        } } },
    },
    -- ui.RadioGroup has no HasEntry in game
    { api = "ui.RadioGroup#GetOptionEnabled", run = 26,
        limit = each(radio, function(r, i) r:GetOptionEnabled(i % 10 + 1) end),
        ways = { reread("ui.RadioGroup#GetOptionEnabled", "a radio group of 10, enabled read", radio,
            function(r, i) return r:GetOptionEnabled(i % 10 + 1) end) },
    },
    { api = "ui.RadioGroup#SetOptionEnabled", run = 26,
        answer = { { "option 5 off, then 99: returns, read back", function()
            local r = radio(kit.host())
            local got = r:SetOptionEnabled(5, false)
            return ("%s, enabled %s; 99 %s"):format(tostring(got), tostring(r:GetOptionEnabled(5)),
                out(function() return r:SetOptionEnabled(99, false) end))
        end } },
        limit = each(radio, function(r, i) r:SetOptionEnabled(i % 10 + 1, i % 2 == 0) end),
        ways = { resend("ui.RadioGroup#SetOptionEnabled", "option 5 disabled again", radio,
            function(r) r:SetOptionEnabled(5, false) end) },
    },
    { api = "ui.RadioGroup#SetOptionSelected", run = 26,
        limit = each(radio, function(r, i) r:SetOptionSelected(i % 10 + 1, true, false) end),
        limitWhat = "SetOptionSelected with no events, in one frame",
        ways = { resend("ui.RadioGroup#SetOptionSelected", "option 5 chosen again", radio,
            function(r) r:SetOptionSelected(5, true, false) end) },
    },
    { api = "ui.RadioGroup#GetSelectedValue", run = 26,
        limit = each(function(p)
            local r = radio(p)
            r:SetOptionSelected(5, true, false)
            return r
        end, function(r) r:GetSelectedValue(0) end),
        ways = { reread("ui.RadioGroup#GetSelectedValue", "the chosen value read 100 times", function(p)
            local r = radio(p)
            r:SetOptionSelected(5, true, false)
            return r
        end, function(r) return r:GetSelectedValue(0) end) },
    },
    { api = "ui.RadioGroup#GetSelectedLabel", run = 26,
        limit = each(function(p)
            local r = radio(p)
            r:SetOptionSelected(5, true, false)
            return r
        end, function(r) r:GetSelectedLabel(0) end),
        ways = { reread("ui.RadioGroup#GetSelectedLabel", "the chosen label read 100 times", function(p)
            local r = radio(p)
            r:SetOptionSelected(5, true, false)
            return r
        end, function(r) return r:GetSelectedLabel(0) end) },
    },
    { api = "ui.RadioGroup#SetSelectionLimits", run = 26,
        answer = { { "0 to 3, then 3 chosen and a 4th: returns, how many chosen", function()
            local r = radio(kit.host())
            local got = r:SetSelectionLimits(0, 3)
            for i = 1, 4 do r:SetOptionSelected(i, true, false) end
            return ("%s; chosen %s, values %s"):format(tostring(got), tostring(r.numSelected), ways.plain(r.selectedValues))
        end } },
        limit = each(radio, function(r, i) r:SetSelectionLimits(0, i % 3 + 1) end),
        ways = { resend("ui.RadioGroup#SetSelectionLimits", "limits set to the same", radio,
            function(r) r:SetSelectionLimits(1, 1) end) },
    },
    { api = "ui.RadioGroup#SetVisualParams", run = 26,
        answer = { { "2 columns, spacing 4, buttons 16, label gap 4: returns, size", function()
            local r = radio(kit.host())
            local got = out(function() return r:SetVisualParams(2, 4, 16, 4) end)
            return ("%s; %s"):format(got, kit.pos(r))
        end } },
        limit = each(radio, function(r, i) r:SetVisualParams(i % 2 + 1, 4, 16, 4) end),
        at = { 100, 1000 },
        ways = { resend("ui.RadioGroup#SetVisualParams", "visual params set to the same", radio,
            function(r) r:SetVisualParams(1, 4, 16, 4) end) },
    },
}

--
-- grids, paged layers, progress, canvas undo
--

local layouts = {
    { api = "ui.Grid.new", run = 26,
        churn = grid, churnAt = { 50, 200 },
        ways = { resend("ui.Grid#SetColumnRows", "a grid's columns set to the same", grid,
            function(g) g:SetColumnRows(4, 3) end) },
    },
    { api = "ui.Grid#SetColumnRows", run = 26,
        answer = { { "4 by 3 with 12 labels: where label 5 sits", function()
            local g = grid(kit.host())
            local got = out(function() return g:SetColumnRows(4, 3) end)
            local five
            for i = 1, 12 do
                local l = label(g)
                if i == 5 then five = l end
            end
            g:UpdateLayout()
            return ("%s; label 5 at %s"):format(got, kit.pos(five))
        end } },
        refuse = { { "0 columns", function() return out(function() return grid(kit.host()):SetColumnRows(0, 3) end) end } },
        limit = each(grid, function(g, i) g:SetColumnRows(i % 4 + 1, 3) end),
        ways = { resend("ui.Grid#SetColumnRows", "4 by 3 set again", grid, function(g) g:SetColumnRows(4, 3) end) },
    },
    { api = "ui.Grid#SetCellSize", run = 26,
        answer = { { "60 by 30 with 12 labels: where label 5 sits", function()
            local g = grid(kit.host())
            g:SetColumnRows(4, 3)
            local got = out(function() return g:SetCellSize(60, 30) end)
            local five
            for i = 1, 12 do
                local l = label(g)
                if i == 5 then five = l end
            end
            g:UpdateLayout()
            return ("%s; label 5 at %s"):format(got, kit.pos(five))
        end } },
        refuse = { { "a negative width", function() return out(function() return grid(kit.host()):SetCellSize(-5, 30) end) end } },
        limit = each(grid, function(g, i) g:SetCellSize(60 + i % 2, 30) end),
        ways = { resend("ui.Grid#SetCellSize", "60 by 30 set again", grid, function(g) g:SetCellSize(60, 30) end) },
    },
    { api = "ui.PagedLayer.new", run = 26,
        churn = function(p) return paged(p) end, churnAt = { 20, 100 },
        ways = { { what = "the shown page changed each change", ways = {
            { "activePage written", "ui.PagedLayer.new", function(p)
                local l = paged(p)
                return function(n) l.activePage = n % 3 end
            end },
            { "three layers, one shown by size", "ui.PagedLayer.new", function(p)
                local pages = {}
                for i = 1, 3 do pages[i] = ui.Layer.new(p) end
                return function(n)
                    for i = 1, 3 do pages[i]:SetSize(i == n % 3 + 1 and 300 or 0, 200) end
                end
            end },
        } } },
    },
    { api = "ui.PagedLayer#SetPageLabel", run = 26,
        answer = { { "page 1 labelled B, then page 9: label read", function()
            local l = paged(kit.host())
            l:SetPageLabel(1, "B")
            return ("%s; page 9 %s"):format(tostring(l:GetPageLabel(1)), out(function() return l:SetPageLabel(9, "X") end))
        end } },
        refuse = { { "a number label", function() return out(function() return paged(kit.host()):SetPageLabel(0, 5) end) end } },
        limit = each(paged, function(l, i) l:SetPageLabel(i % 3, "Page " .. i % 2) end),
        ways = { resend("ui.PagedLayer#SetPageLabel", "page 0 labelled the same", paged,
            function(l) l:SetPageLabel(0, "A") end) },
    },
    { api = "ui.PagedLayer#GetPageLabel", run = 26,
        answer = { { "as made, and page 9", function()
            local l = paged(kit.host())
            return ("%q; page 9 %s"):format(tostring(l:GetPageLabel(0)), out(function() return l:GetPageLabel(9) end))
        end } },
        limit = each(paged, function(l, i) l:GetPageLabel(i % 3) end),
        ways = { reread("ui.PagedLayer#GetPageLabel", "page labels read 100 times", paged,
            function(l, i) return l:GetPageLabel(i % 3) end) },
    },
    { api = "ui.PagedLayer#SetPageIcon", run = 26,
        answer = { { "page 1 an icon: GetPageIcon", function()
            local l = paged(kit.host())
            l:SetPageIcon(1, SPRITE)
            return ("%s (sprite %d)"):format(tostring(l:GetPageIcon(1)), SPRITE)
        end } },
        refuse = { { "a string", function() return out(function() return paged(kit.host()):SetPageIcon(0, "x") end) end } },
        limit = each(paged, function(l, i) l:SetPageIcon(i % 3, SPRITE) end),
        ways = { resend("ui.PagedLayer#SetPageIcon", "page 0 given the same icon", paged,
            function(l) l:SetPageIcon(0, SPRITE) end) },
    },
    { api = "ui.PagedLayer#GetPageIcon", run = 26,
        limit = each(paged, function(l, i) l:GetPageIcon(i % 3) end),
        ways = { reread("ui.PagedLayer#GetPageIcon", "page icons read 100 times", paged,
            function(l, i) return l:GetPageIcon(i % 3) end) },
    },
    { api = "ui.PagedLayer#SetPageEnabled", run = 26,
        answer = { { "page 1 off: GetPageEnabled, then activePage = 1", function()
            local l = paged(kit.host())
            l:SetPageEnabled(1, false)
            local off = tostring(l:GetPageEnabled(1))
            l.activePage = 1
            return ("enabled %s; switched to %s"):format(off, tostring(l.activePage))
        end } },
        refuse = { { "page 9", function() return out(function() return paged(kit.host()):SetPageEnabled(9, false) end) end } },
        limit = each(paged, function(l, i) l:SetPageEnabled(i % 3, i % 2 == 0) end),
        ways = { resend("ui.PagedLayer#SetPageEnabled", "page 2 disabled again", paged,
            function(l) l:SetPageEnabled(2, false) end) },
    },
    { api = "ui.PagedLayer#GetPageEnabled", run = 26,
        limit = each(paged, function(l, i) l:GetPageEnabled(i % 3) end),
        ways = { reread("ui.PagedLayer#GetPageEnabled", "pages' enabled read 100 times", paged,
            function(l, i) return l:GetPageEnabled(i % 3) end) },
    },
    { api = "ui.PagedLayer#AddHeader", run = 26,
        answer = { { "AddHeader on the host: type, horizontal, its target", function()
            local p = kit.host()
            local l = paged(p)
            local h = l:AddHeader(p)
            return ("%s; horizontal %s, target is the layer %s"):format(type(h), out(function() return h.isHorizontal end),
                out(function() return h.target == l end))
        end } },
        limit = function(p)
            local l = paged(p)
            return function(n)
                for _ = 1, n do l:AddHeader(p):Destroy() end
            end
        end,
        at = { 10, 50 },
        limitApis = "ui.PagedLayer#AddHeader, ui.Component#Destroy",
        limitWhat = "a header made and destroyed, in one frame",
        ways = { { what = "a page header shown and hidden", ways = {
            { "made and destroyed", "ui.PagedLayer#AddHeader", function(p)
                local l, h = paged(p), nil
                return function(n)
                    if n % 2 == 0 then h = l:AddHeader(p) elseif h then
                        h:Destroy()
                        h = nil
                    end
                end
            end, most = 64 },
            { "kept, sized to nothing", "ui.PagedLayer#AddHeader", function(p)
                local h = paged(p):AddHeader(p)
                return function(n) h:SetSize(n % 2 == 0 and 300 or 0, 24) end
            end },
        } } },
    },
    { api = "ui.PagedCarousel.new", run = 26,
        churn = function(p) return paged(p, ui.PagedCarousel) end, churnAt = { 20, 100 },
        ways = { { what = "the shown page changed each change", ways = {
            { "activePage written", "ui.PagedCarousel.new", function(p)
                local l = paged(p, ui.PagedCarousel)
                return function(n) l.activePage = n % 3 end
            end },
            { "made again on that page", "ui.PagedCarousel.new", function(p)
                local l = paged(p, ui.PagedCarousel)
                return function(n)
                    l:Destroy()
                    l = paged(p, ui.PagedCarousel)
                    l.activePage = n % 3
                end
            end, most = 32 },
        } } },
    },
    { api = "ui.RadialProgressOverlay.new", run = 26,
        churn = overlay, churnAt = { 50, 200 },
        ways = { { what = "a cooldown shown again", ways = {
            { "one kept, Start", "ui.RadialProgressOverlay#Start", function(p)
                local o = overlay(p)
                return function() o:Start(0, 1, 0) end
            end },
            { "made again", "ui.RadialProgressOverlay.new", function(p)
                local o = overlay(p)
                return function()
                    o:Destroy()
                    o = overlay(p)
                    o:Start(0, 1, 0)
                end
            end, most = 128 },
        } } },
    },
    { api = "ui.RadialProgressOverlay#Start", run = 26,
        answer = { { "0 to 1, flags 0: progress now and 30 frames on", function(t)
            local o = overlay(kit.host())
            o:Start(0, 1, 0)
            local now = ("%s %s %s"):format(tostring(o.progress), tostring(o.curValue), tostring(o.endValue))
            t.frames(30)
            return ("%s; 30 frames on %s %s"):format(now, tostring(o.progress), tostring(o.curValue))
        end } },
        limit = each(overlay, function(o, i) o:Start(0, 1 + i % 2, 0) end),
        ways = { resend("ui.RadialProgressOverlay#Start", "Start with the same values", overlay,
            function(o) o:Start(0, 1, 0) end) },
    },
    { api = "ui.Canvas#Undo", run = 26,
        limit = function(p)
            local c = canvas(p)
            return function(n)
                for _ = 1, n do
                    c:AddLine(0, 0, 50, 50, 1, 0xFFFFFFFF)
                    c:Undo()
                end
            end
        end,
        limitApis = "ui.Canvas#AddLine, ui.Canvas#Undo",
        limitWhat = "an AddLine and an Undo, pairs in one frame",
        ways = { { what = "the last of 100 strokes swapped each change", ways = {
            { "Undo, then AddLine", "ui.Canvas#Undo", function(p)
                local c = canvas(p)
                for i = 1, 100 do c:AddLine(i * 2, 0, i * 2, 100, 1, 0xFFFFFFFF) end
                return function(n)
                    c:Undo()
                    c:AddLine(0, n % 2 * 50, 200, 100, 1, 0xFFFFFFFF)
                end
            end },
            { "Clear, then all 100 again", "ui.Canvas#Clear", function(p)
                local c = canvas(p)
                return function(n)
                    c:Clear()
                    for i = 1, 99 do c:AddLine(i * 2, 0, i * 2, 100, 1, 0xFFFFFFFF) end
                    c:AddLine(0, n % 2 * 50, 200, 100, 1, 0xFFFFFFFF)
                end
            end, most = 256 },
        } } },
    },
}

--
-- components: aspect, unsubscribe, swipe, ops, copies
--

local function ops(p)
    local l = label(p)
    return l.opConfig
end

local function filter() return ui.OpNameFilter.new("Examine", true, false) end

local components = {
    { api = "ui.Component#SetAspectRatio", run = 26,
        answer = { { "16:9 SCALE_WIDTH on a 100 by 90 part: size after a frame", function(t)
            local l = label(kit.host())
            l:SetSize(100, 90)
            local got = out(function() return l:SetAspectRatio(16, 9, ui.AspectRatioMode.SCALE_WIDTH) end)
            t.frames(1)
            return ("%s; %s"):format(got, kit.pos(l))
        end } },
        refuse = { { "a 0 height ratio", function()
            return out(function() return label(kit.host()):SetAspectRatio(16, 0, ui.AspectRatioMode.SCALE_WIDTH) end)
        end } },
        limit = each(label, function(l, i) l:SetAspectRatio(16, 9 + i % 2, ui.AspectRatioMode.SCALE_WIDTH) end),
        ways = { resend("ui.Component#SetAspectRatio", "16:9 set again", label,
            function(l) l:SetAspectRatio(16, 9, ui.AspectRatioMode.SCALE_WIDTH) end) },
    },
    { api = "ui.Component#UnsubscribeAll", run = 26,
        answer = { { "two click hooks, then UnsubscribeAll(ONCLICK), then again", function()
            local l = label(kit.host())
            l:Subscribe(ui.Hook.ONCLICK, "a", function() end)
            l:Subscribe(ui.Hook.ONCLICK, "b", function() end)
            return ("%s; again %s"):format(out(function() return l:UnsubscribeAll(ui.Hook.ONCLICK) end),
                out(function() return l:UnsubscribeAll(ui.Hook.ONCLICK) end))
        end } },
        refuse = { { "a hook never subscribed, ONRESIZE", function()
            local l = label(kit.host())
            l:Subscribe(ui.Hook.ONCLICK, "a", function() end)
            return out(function() return l:UnsubscribeAll(ui.Hook.ONRESIZE) end)
        end } },
        limit = function(p)
            local l = label(p)
            local fn = function() end
            return function(n)
                for _ = 1, n do
                    l:Subscribe(ui.Hook.ONCLICK, "a", fn)
                    l:UnsubscribeAll(ui.Hook.ONCLICK)
                end
            end
        end,
        limitApis = "ui.Component#Subscribe, ui.Component#UnsubscribeAll",
        limitWhat = "a Subscribe and an UnsubscribeAll, pairs in one frame",
        at = { 100, 1000 },
        ways = { { what = "three click hooks taken off and put back", ways = {
            { "UnsubscribeAll", "ui.Component#UnsubscribeAll", function(p)
                local l, fn = label(p), function() end
                return function()
                    for _, k in ipairs({ "a", "b", "c" }) do l:Subscribe(ui.Hook.ONCLICK, k, fn) end
                    l:UnsubscribeAll(ui.Hook.ONCLICK)
                end
            end },
            { "Unsubscribe each key", "ui.Component#Unsubscribe", function(p)
                local l, fn = label(p), function() end
                return function()
                    for _, k in ipairs({ "a", "b", "c" }) do l:Subscribe(ui.Hook.ONCLICK, k, fn) end
                    for _, k in ipairs({ "a", "b", "c" }) do l:Unsubscribe(ui.Hook.ONCLICK, k) end
                end
            end },
        } } },
    },
    { api = "ui.ComponentSwipeConfig#SetDeadZone", run = 26,
        answer = { { "10 by 20 on a label's swipeConfig: returns", function()
            local s = label(kit.host()).swipeConfig
            return ("%s; %s"):format(type(s), out(function() return s:SetDeadZone(10, 20) end))
        end } },
        limit = each(function(p) return label(p).swipeConfig end, function(s, i) s:SetDeadZone(10 + i % 2, 20) end),
        ways = { resend("ui.ComponentSwipeConfig#SetDeadZone", "the dead zone set again",
            function(p) return label(p).swipeConfig end, function(s) s:SetDeadZone(10, 20) end) },
    },
    { api = "ui.OpNameFilter.new", run = 26,
        answer = { { "new() and new(\"Examine\", true, false): fields", function()
            local blank = ui.OpNameFilter.new()
            local f = filter()
            return ("blank %q %s %s; %q %s %s"):format(tostring(blank.filterString), tostring(blank.exactMatch),
                tostring(blank.invertFilter), tostring(f.filterString), tostring(f.exactMatch), tostring(f.invertFilter))
        end } },
        limit = function()
            return function(n)
                for _ = 1, n do filter() end
            end
        end,
        ways = { { what = "an op name tested", ways = {
            { "an OpNameFilter kept, Test", "ui.OpNameFilter#Test", function()
                local f = filter()
                return function(n) f:Test(n % 2 == 0 and "Examine" or "Take") end
            end },
            { "a Lua string compare", "ui.OpNameFilter.new", function()
                return function(n)
                    local name = n % 2 == 0 and "Examine" or "Take"
                    local _ = name == "Examine"
                end
            end },
        } } },
    },
    { api = "ui.OpNameFilter#Test", run = 26,
        answer = { { "exact Examine: Examine, examine, Examine all; contains, then inverted", function()
            local f = filter()
            local part = ui.OpNameFilter.new("Exam", false, false)
            local inverted = ui.OpNameFilter.new("Examine", true, true)
            return ("%s %s %s; contains %s; inverted %s"):format(tostring(f:Test("Examine")), tostring(f:Test("examine")),
                tostring(f:Test("Examine all")), tostring(part:Test("Examine all")), tostring(inverted:Test("Examine")))
        end } },
        limit = each(filter, function(f, i) f:Test(i % 2 == 0 and "Examine" or "Take") end),
        ways = { reread("ui.OpNameFilter#Test", "one name tested 100 times", filter,
            function(f) return f:Test("Examine") end) },
    },
    { api = "ui.ComponentOpConfig#SetOpNameHidden", run = 26,
        answer = { { "an Examine filter: HasHiddenTests, GetOpNameHidden's string", function()
            local o = ops(kit.host())
            local before = tostring(o:HasHiddenTests())
            o:SetOpNameHidden(filter())
            local back = o:GetOpNameHidden()
            return ("before %s, after %s; back %q"):format(before, tostring(o:HasHiddenTests()),
                tostring(back and back.filterString))
        end } },
        refuse = { { "a string", function() return out(function() return ops(kit.host()):SetOpNameHidden("Examine") end) end } },
        limit = each(ops, function(o) o:SetOpNameHidden(filter()) end),
        ways = { resend("ui.ComponentOpConfig#SetOpNameHidden", "the same filter set again",
            function(p) return { o = ops(p), f = filter() } end, function(it) it.o:SetOpNameHidden(it.f) end) },
    },
    { api = "ui.ComponentOpConfig#GetOpNameHidden", run = 26,
        answer = { { "none set: what comes back", function() return out(function() return ops(kit.host()):GetOpNameHidden() end) end } },
        refuse = { { "an extra argument", function() return out(function() return ops(kit.host()):GetOpNameHidden(5) end) end } },
        limit = each(ops, function(o) o:GetOpNameHidden() end),
        ways = { reread("ui.ComponentOpConfig#GetOpNameHidden", "the hidden filter read 100 times", ops,
            function(o) return o:GetOpNameHidden() end) },
    },
    { api = "ui.ComponentOpConfig#HasHiddenTests", run = 26,
        answer = { { "as made, after SetOpIDHidden(0), after ClearHiddenOps", function()
            local o = ops(kit.host())
            local made = tostring(o:HasHiddenTests())
            o:SetOpIDHidden(0, true)
            local set = tostring(o:HasHiddenTests())
            o:ClearHiddenOps()
            return ("%s, %s, %s"):format(made, set, tostring(o:HasHiddenTests()))
        end } },
        refuse = { { "an extra argument", function() return out(function() return ops(kit.host()):HasHiddenTests(5) end) end } },
        limit = each(ops, function(o) o:HasHiddenTests() end),
        ways = { reread("ui.ComponentOpConfig#HasHiddenTests", "read 100 times", ops,
            function(o) return o:HasHiddenTests() end) },
    },
    { api = "ui.ComponentOpConfig#GetOpIDHidden", run = 26,
        answer = { { "op 2 hidden: ops 1, 2, 3", function()
            local o = ops(kit.host())
            o:SetOpIDHidden(2, true)
            return ("%s %s %s"):format(tostring(o:GetOpIDHidden(1)), tostring(o:GetOpIDHidden(2)), tostring(o:GetOpIDHidden(3)))
        end } },
        refuse = { { "op -1", function() return out(function() return ops(kit.host()):GetOpIDHidden(-1) end) end } },
        limit = each(ops, function(o, i) o:GetOpIDHidden(i % 5) end),
        ways = { reread("ui.ComponentOpConfig#GetOpIDHidden", "ops' hidden read 100 times", ops,
            function(o, i) return o:GetOpIDHidden(i % 5) end) },
    },
    { api = "ui.ComponentOpConfig#SetOpIDHighPriority", run = 26,
        answer = { { "op 2 high: GetOpIDHighPriority 1 and 2, HasHighPriorityTests, Test 2", function()
            local o = ops(kit.host())
            o:SetOpIDHighPriority(2, true)
            return ("%s %s; tests %s; test %s"):format(tostring(o:GetOpIDHighPriority(1)), tostring(o:GetOpIDHighPriority(2)),
                tostring(o:HasHighPriorityTests()), out(function() return o:TestOpIsHighPriority(2) end))
        end } },
        refuse = { { "a string for high", function() return out(function() return ops(kit.host()):SetOpIDHighPriority(0, "yes") end) end } },
        limit = each(ops, function(o, i) o:SetOpIDHighPriority(i % 5, i % 2 == 0) end),
        ways = { resend("ui.ComponentOpConfig#SetOpIDHighPriority", "op 2 set high again", ops,
            function(o) o:SetOpIDHighPriority(2, true) end) },
    },
    { api = "ui.ComponentOpConfig#GetOpIDHighPriority", run = 26,
        answer = { { "as made, op 0 and 99", function()
            local o = ops(kit.host())
            return ("%s %s"):format(out(function() return o:GetOpIDHighPriority(0) end), out(function() return o:GetOpIDHighPriority(99) end))
        end } },
        refuse = { { "a string", function() return out(function() return ops(kit.host()):GetOpIDHighPriority("0") end) end } },
        limit = each(ops, function(o, i) o:GetOpIDHighPriority(i % 5) end),
        ways = { reread("ui.ComponentOpConfig#GetOpIDHighPriority", "ops' priority read 100 times", ops,
            function(o, i) return o:GetOpIDHighPriority(i % 5) end) },
    },
    { api = "ui.ComponentOpConfig#HasHighPriorityTests", run = 26,
        answer = { { "as made, after an Examine filter, after ClearHighPriorityOps", function()
            local o = ops(kit.host())
            local made = tostring(o:HasHighPriorityTests())
            o:SetOpNameHighPriority(filter())
            local set = tostring(o:HasHighPriorityTests())
            o:ClearHighPriorityOps()
            return ("%s, %s, %s"):format(made, set, tostring(o:HasHighPriorityTests()))
        end } },
        refuse = { { "an extra argument", function() return out(function() return ops(kit.host()):HasHighPriorityTests(5) end) end } },
        limit = each(ops, function(o) o:HasHighPriorityTests() end),
        ways = { reread("ui.ComponentOpConfig#HasHighPriorityTests", "read 100 times", ops,
            function(o) return o:HasHighPriorityTests() end) },
    },
    { api = "ui.ComponentOpConfig#SetOpNameHighPriority", run = 26,
        answer = { { "an Examine filter: GetOpNameHighPriority's string", function()
            local o = ops(kit.host())
            o:SetOpNameHighPriority(filter())
            local back = o:GetOpNameHighPriority()
            return ("%q"):format(tostring(back and back.filterString))
        end } },
        refuse = { { "nil", function() return out(function() return ops(kit.host()):SetOpNameHighPriority(nil) end) end } },
        limit = each(ops, function(o) o:SetOpNameHighPriority(filter()) end),
        ways = { resend("ui.ComponentOpConfig#SetOpNameHighPriority", "the same filter set again",
            function(p) return { o = ops(p), f = filter() } end, function(it) it.o:SetOpNameHighPriority(it.f) end) },
    },
    { api = "ui.ComponentOpConfig#GetOpNameHighPriority", run = 26,
        answer = { { "none set: what comes back", function() return out(function() return ops(kit.host()):GetOpNameHighPriority() end) end } },
        refuse = { { "an extra argument", function() return out(function() return ops(kit.host()):GetOpNameHighPriority(5) end) end } },
        limit = each(ops, function(o) o:GetOpNameHighPriority() end),
        ways = { reread("ui.ComponentOpConfig#GetOpNameHighPriority", "the priority filter read 100 times", ops,
            function(o) return o:GetOpNameHighPriority() end) },
    },
    { api = "ui.ComponentOpConfig#TestOpIsHighPriority", run = 26,
        answer = { { "op 2 high on a part with no ops: test 2, test 3", function()
            local o = ops(kit.host())
            o:SetOpIDHighPriority(2, true)
            return ("%s %s"):format(out(function() return o:TestOpIsHighPriority(2) end), out(function() return o:TestOpIsHighPriority(3) end))
        end } },
        refuse = { { "op -1", function() return out(function() return ops(kit.host()):TestOpIsHighPriority(-1) end) end } },
        limit = each(ops, function(o, i) o:TestOpIsHighPriority(i % 5) end),
        ways = { reread("ui.ComponentOpConfig#TestOpIsHighPriority", "ops tested 100 times", ops,
            function(o, i) return o:TestOpIsHighPriority(i % 5) end) },
    },
    { api = "ui.ComponentOpConfig#ClearHighPriorityOps", run = 26,
        limit = each(ops, function(o, i)
            o:SetOpIDHighPriority(i % 5, true)
            o:ClearHighPriorityOps()
        end),
        limitApis = "ui.ComponentOpConfig#SetOpIDHighPriority, ui.ComponentOpConfig#ClearHighPriorityOps",
        limitWhat = "a set and a clear, pairs in one frame",
        ways = { resend("ui.ComponentOpConfig#ClearHighPriorityOps", "cleared again with nothing set", ops,
            function(o) o:ClearHighPriorityOps() end) },
    },
    { api = "ui.ComponentOpConfig#ClearOpNames", run = 26,
        answer = { { "on a part with no ops: numOpNames before and after", function()
            local o = ops(kit.host())
            local before = tostring(o.numOpNames)
            return ("%s; %s, then %s"):format(before, out(function() return o:ClearOpNames() end), tostring(o.numOpNames))
        end } },
        refuse = { { "an extra argument", function() return out(function() return ops(kit.host()):ClearOpNames(5) end) end } },
        limit = each(ops, function(o) o:ClearOpNames() end),
        ways = { resend("ui.ComponentOpConfig#ClearOpNames", "cleared again with nothing set", ops,
            function(o) o:ClearOpNames() end) },
    },
    { api = "ui.ComponentOpConfig#GetOpCursor", run = 26,
        answer = { { "op 1 set to cursor 5: ops 0, 1, 2", function()
            local o = ops(kit.host())
            o:SetOpCursor(1, 5)
            return ("%s %s %s"):format(out(function() return o:GetOpCursor(0) end), out(function() return o:GetOpCursor(1) end),
                out(function() return o:GetOpCursor(2) end))
        end } },
        limit = each(ops, function(o, i) o:GetOpCursor(i % 5) end),
    },
    { api = "ui.Text#GetConfigCopy", run = 26,
        limit = each(label, function(l) l:GetConfigCopy() end),
    },
    { api = "ui.TextData#GetConfigCopy", run = 26,
        answer = { { "a check's text: type, rgba, alignHorizontal", function()
            local cfg = check(kit.host()).text:GetConfigCopy()
            return ("%s; %x %s"):format(type(cfg), cfg.rgba, tostring(cfg.alignHorizontal))
        end } },
        refuse = { { "called with a dot", function() return out(function() return check(kit.host()).text.GetConfigCopy() end) end } },
        limit = each(function(p) return check(p).text end, function(text) text:GetConfigCopy() end),
    },
    { api = "ui.Sprite#GetConfigCopy", run = 26,
        limit = each(icon, function(s) s:GetConfigCopy() end),
        ways = { reread("ui.Sprite#GetConfigCopy", "a sprite's rgba read 100 times", icon,
            function(s) return s:GetConfigCopy().rgba end) },
    },
    { api = "ui.SpriteData#GetConfigCopy", run = 26,
        limit = each(function(p) return check(p).sprite end, function(sprite) sprite:GetConfigCopy() end),
        ways = { reread("ui.SpriteData#GetConfigCopy", "a check box's rgba read 100 times", function(p) return check(p).sprite end,
            function(sprite) return sprite:GetConfigCopy().rgba end) },
    },
}

--
-- world shapes: lists, destroys, unregister
--

-- a tile's outline, near me
local function spot(i)
    local me = Player.GetEntity()
    local at = me.position
    return v3(at.x + (i % 10) * 512, at.y + 30, at.z + (i // 10 % 10) * 512), me.coordGrid.level
end

local function outline()
    local data = ShapeData.new()
    data.positions = { v3(-250, 0, -250), v3(250, 0, -250), v3(250, 0, 250), v3(-250, 0, 250) }
    data.lines = { 0, 1, 1, 2, 2, 3, 3, 0 }
    return data
end

local function instance(i)
    local name = NAME .. "i" .. i
    local s = ShapeList.CreateInstance(name)
    s.translation = (spot(i))
    s:SetShapeData(outline())
    made[name] = "instance"
    return s, name
end

local function entity(i)
    local name = NAME .. "e" .. i
    local s = ShapeList.CreateEntity(name)
    local at, level = spot(i)
    s.coordFine = CoordFine.new(level, at.x, at.y, at.z)
    s:SetShapeData(outline())
    made[name] = "entity"
    return s, name
end

local function register(i)
    local name = NAME .. "d" .. i
    ShapeData.Register(name, outline())
    made[name] = "data"
    return name
end

local function some(make, n)
    for i = 1, n or 10 do make(i) end
    return n or 10
end

local shapes = {
    { api = "ShapeList.GetAllInstances", run = 26,
        refuse = { { "an extra argument", function() return out(function() return #ShapeList.GetAllInstances(5) end) end } },
        limit = each(function() return some(instance) end, function() ShapeList.GetAllInstances() end),
        at = { 10, 100 },
        ways = { { what = "10 instances found again", ways = {
            { "GetAllInstances", "ShapeList.GetAllInstances", function()
                some(instance)
                return function() ShapeList.GetAllInstances() end
            end },
            { "kept in a Lua table", "ShapeList.GetAllInstances", function()
                local kept = {}
                for i = 1, 10 do kept[i] = (instance(i)) end
                return function()
                    for i = 1, 10 do local _ = kept[i] end
                end
            end },
        } } },
    },
    { api = "ShapeList.GetAllEntities", run = 26,
        refuse = { { "an extra argument", function() return out(function() return #ShapeList.GetAllEntities(5) end) end } },
        limit = each(function() return some(entity) end, function() ShapeList.GetAllEntities() end),
        at = { 10, 100 },
        ways = { { what = "10 entities found again", ways = {
            { "GetAllEntities", "ShapeList.GetAllEntities", function()
                some(entity)
                return function() ShapeList.GetAllEntities() end
            end },
            { "kept in a Lua table", "ShapeList.GetAllEntities", function()
                local kept = {}
                for i = 1, 10 do kept[i] = (entity(i)) end
                return function()
                    for i = 1, 10 do local _ = kept[i] end
                end
            end },
        } } },
    },
    { api = "ShapeData.GetAllRegistered", run = 26,
        refuse = { { "an extra argument", function() return out(function() return #ShapeData.GetAllRegistered(5) end) end } },
        limit = each(function() return some(register) end, function() ShapeData.GetAllRegistered() end),
        at = { 10, 100 },
        ways = { { what = "is a name registered", ways = {
            { "GetAllRegistered, then looked for", "ShapeData.GetAllRegistered", function()
                local name = register(1)
                return function()
                    for _, got in ipairs(ShapeData.GetAllRegistered()) do
                        if got == name then break end
                    end
                end
            end },
            { "IsRegistered", "ShapeData.IsRegistered", function()
                local name = register(1)
                return function() ShapeData.IsRegistered(name) end
            end },
        } } },
    },
    { api = "ShapeData.Unregister", run = 26,
        ways = { { what = "a registered shape swapped each change", ways = {
            { "Unregister, then Register", "ShapeData.Unregister", function()
                local name = register(1)
                return function()
                    ShapeData.Unregister(name)
                    ShapeData.Register(name, outline())
                end
            end },
            { "two names kept, the instance pointed at one", "ShapeInstance#SetShapeDataName", function()
                local a, b = register(1), register(2)
                local s = instance(1)
                return function(n) s:SetShapeDataName(n % 2 == 0 and a or b) end
            end },
        } } },
    },
    { api = "ShapeList.DestroyInstance", run = 26,
        refuse = { { "a name never made", function() return out(function() return ShapeList.DestroyInstance(NAME .. "never") end) end } },
        limit = function()
            return function(n)
                for i = 1, n do
                    local _, name = instance(i)
                    ShapeList.DestroyInstance(name)
                    made[name] = nil
                end
            end
        end,
        at = { 10, 50 },
        limitApis = "ShapeList.CreateInstance, ShapeList.DestroyInstance",
        limitWhat = "made and destroyed by name, in one frame",
        ways = { { what = "an instance taken away", ways = {
            { "DestroyInstance by name", "ShapeList.DestroyInstance", function()
                return function()
                    local _, name = instance(1)
                    ShapeList.DestroyInstance(name)
                end
            end },
            { "DestroyInstance by the instance", "ShapeList.DestroyInstance", function()
                return function()
                    local s = instance(1)
                    ShapeList.DestroyInstance(s)
                end
            end },
            { "the instance's own Destroy", "ShapeInstance#Destroy", function()
                return function()
                    local s = instance(1)
                    s:Destroy()
                end
            end },
        } } },
    },
    { api = "ShapeList.DestroyEntity", run = 26,
        refuse = { { "a name never made", function() return out(function() return ShapeList.DestroyEntity(NAME .. "never") end) end } },
        limit = function()
            return function(n)
                for i = 1, n do
                    local _, name = entity(i)
                    ShapeList.DestroyEntity(name)
                    made[name] = nil
                end
            end
        end,
        at = { 10, 50 },
        limitApis = "ShapeList.CreateEntity, ShapeList.DestroyEntity",
        limitWhat = "made and destroyed by name, in one frame",
        ways = { { what = "an entity taken away", ways = {
            { "DestroyEntity by name", "ShapeList.DestroyEntity", function()
                return function()
                    local _, name = entity(1)
                    ShapeList.DestroyEntity(name)
                end
            end },
            { "DestroyEntity by the entity", "ShapeList.DestroyEntity", function()
                return function()
                    local s = entity(1)
                    ShapeList.DestroyEntity(s)
                end
            end },
        } } },
    },
    { api = "ShapeList.DrawLine", run = 26,
        limit = function()
            local at = spot(0)
            local settings = { positions = { v3(0, 0, 0), v3(500, 0, 0), v3(500, 0, 500) }, translation = at, colour = 0xFF4040FF }
            return function(n)
                for _ = 1, n do ShapeList.DrawLine(settings) end
            end
        end,
        at = { 100, 1000 },
    },
}

-- one limit size each, at most 1000
local function oneSize(row)
    if not row.limit then return end
    local at = row.at or { 1000, 5000 }
    row.at = { at[#at] <= 1000 and at[#at] or at[1] }
end

--
-- run 29: grid cells and an op refusal
--

-- twelve labels on a grid or layer
local function cells(p, byHand)
    local g = byHand and ui.Layer.new(p) or grid(p)
    g:SetSize(300, 200)
    if not byHand then g:SetColumnRows(4, 3) end
    local got = {}
    for i = 1, 12 do got[i] = label(g) end
    return g, got
end

local later = {
    { api = "ui.Grid.new", run = 29,
        ways = { { what = "12 labels moved to a new cell width", ways = {
            { "a grid, SetCellSize", "ui.Grid.new", function(p)
                local g = cells(p)
                return function(n) g:SetCellSize(60 + n % 2, 30) end
            end },
            { "a layer, each label SetPos", "ui.Layer.new", function(p)
                local _, got = cells(p, true)
                return function(n)
                    local w = 60 + n % 2
                    for i, l in ipairs(got) do l:SetPos((i - 1) % 4 * w, (i - 1) // 4 * 30) end
                end
            end },
        } } },
    },
    { api = "ui.Grid#SetCellSize", run = 29,
        answer = { { "60 by 30 after 4 by 3, on a 300 then a 240 wide grid: where label 5 and 12 sit", function(t)
            local g, got = cells(kit.host())
            g:SetCellSize(60, 30)
            g:UpdateLayout()
            local wide = ("%s, %s"):format(kit.pos(got[5]), kit.pos(got[12]))
            g:SetSize(240, 200)
            t.frames(1)
            g:UpdateLayout()
            return ("300 wide %s; 240 wide %s, %s"):format(wide, kit.pos(got[5]), kit.pos(got[12]))
        end } },
    },
    { api = "ui.ComponentOpConfig#GetOpCursor", run = 29,
        refuse = { { "a string op", function() return out(function() return ops(kit.host()):GetOpCursor("1") end) end } },
    },
}

unused.rows = {}
for _, row in ipairs(later) do unused.rows[#unused.rows + 1] = row end
for _, split in ipairs({ { 26, { models, cameras, npcs, entries } }, { 27, { layouts, components, shapes } } }) do
    for _, group in ipairs(split[2]) do
        for _, row in ipairs(group) do
            row.run = row.again and 27 or split[1]
            oneSize(row)
            unused.rows[#unused.rows + 1] = row
        end
    end
end

return unused
