-- The whole api-check run on a fake client with made up costs
-- usage: lua apicheck_run_test.lua [results.txt]

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
package.path = HERE .. "apicheck/?.lua;" .. package.path
math.randomseed(7)

local failed, checked = 0, 0
local function check(name, ok, detail)
    checked = checked + 1
    if not ok then
        failed = failed + 1
        print("FAIL  " .. name .. "  " .. tostring(detail or ""))
    end
end

-- script ms, graphics ms
local script, scene = 0, 0
local function costs(ms) script = script + ms end

--
-- the client
--

local live, highest = 0, 0
local function vector3(x, y, z) return { x = x, y = y, z = z } end

-- a model group's camera copy
local function fakeCamera()
    local cam = { fov = 90, position = vector3(0, 0, -1000), lookAt = vector3(0, 0, 0), yawPitchRoll = vector3(0, 0, 0),
        nearPlane = 1, farPlane = 10000, transitionRatio = 1, transitionType = 0, isTransitionInProgress = false,
        isTransitionComplete = true }
    function cam.SetFOV(_, f, ms) assert(type(f) == "number" and ms, "bad argument") costs(0.001) cam.fov = f end
    function cam.SetPosition(_, v, ms) assert(type(v) == "table" and ms, "bad argument") cam.position = v end
    function cam.SetLookAt(_, v, ms) assert(type(v) == "table" and ms, "bad argument") cam.lookAt = v end
    function cam.SetYawPitchRoll(_, v, ms) assert(type(v) == "table" and ms, "bad argument") cam.yawPitchRoll = v end
    function cam.SetClipPlanes(_, near, far) cam.nearPlane, cam.farPlane = near, far end
    function cam.StartTransition(_, kind, _, ms)
        assert(kind >= 0 and kind <= 2, "bad transition")
        cam.transitionType, cam.isTransitionInProgress, cam.transitionRatio = kind, ms > 0, 0
    end
    function cam.ClearTransition() cam.isTransitionInProgress, cam.transitionRatio = false, 1 end
    return cam
end
local function part(kind)
    return { new = function(parent)
        costs(0.003)
        live = live + 1
        highest = math.max(highest, live)
        local c, inside = {}, {}
        local raw = { dynamicID = 0, children = inside, parent = parent }
        local function drop(of)
            for child in pairs(of) do
                live = live - 1
                drop(child.children)
                of[child] = nil
            end
        end
        raw.x, raw.y, raw.width, raw.height, raw.categoryID = 0, 0, 0, 0, 0
        local hooks = {}
        function raw.SetPos(_, x, y)
            costs(0.001)
            assert(type(x) == "number" and type(y) == "number", "number expected")
            raw.x, raw.y = x, y
        end
        function raw.SetSize(_, w, h)
            costs(0.001)
            -- a Line's width is its stroke
            if kind ~= "Line" then raw.width = w end
            raw.height = h
            for _, fn in pairs(hooks.ONRESIZE or {}) do
                if fn() == false then break end
            end
        end
        function raw.Subscribe(_, hook, key, fn)
            costs(0.002)
            if fn == nil then key, fn = "", key end
            assert(hook and type(fn) == "function", "bad argument")
            hooks[hook] = hooks[hook] or {}
            hooks[hook][key] = fn
        end
        function raw.Unsubscribe(_, hook, key)
            assert(next(hooks), "Component doesn't have any active hooks")
            if key == nil then assert(hooks[hook], "Component doesn't have any active hooks") end
            if hooks[hook] then hooks[hook][key or ""] = nil end
        end
        function raw.MoveToFront() costs(0.001) end
        function raw.MoveToBack() costs(0.001) end
        raw.associatedObjectID, raw.associatedObjectQuantity, raw.numElements = -1, 0, 0
        function raw.SetAssociatedObject(_, obj, quantity)
            costs(0.002)
            raw.associatedObjectID, raw.associatedObjectQuantity = obj, quantity or 1
        end
        function raw.AddText()
            costs(0.002)
            raw.numElements = raw.numElements + 1
        end
        function raw.AddRectangle()
            costs(0.0005)
            raw.numElements = raw.numElements + 1
        end
        function raw.AddLine() costs(0.0005) raw.numElements = raw.numElements + 1 end
        function raw.AddTriangle() costs(0.0005) raw.numElements = raw.numElements + 1 end
        function raw.AddSprite() costs(0.0005) raw.numElements = raw.numElements + 1 end
        function raw.AddOutline() costs(0.0005) raw.numElements = raw.numElements + 1 end
        -- one axis at a time
        function raw.SetX(_, v) costs(0.001) raw.x = v end
        function raw.SetY(_, v) costs(0.001) assert(type(v) == "number", "number expected") raw.y = v end
        function raw.SetWidth(_, v) costs(0.001) raw.width = v end
        function raw.SetHeight(_, v) costs(0.001) raw.height = v end
        raw.scrollable, raw.scrollWidth, raw.scrollHeight, raw.scrollX, raw.scrollY = false, 0, 0, 0, 0
        function raw.SetScrollSize(_, w, h) costs(0.001) raw.scrollWidth, raw.scrollHeight = w, h end
        function raw.SetScrollPos(_, x, y) costs(0.001) raw.scrollX, raw.scrollY = x, y end
        raw.alignHorizontal, raw.alignVertical = 0, 0
        function raw.AlignTo(_, h, v) costs(0.001) raw.alignHorizontal, raw.alignVertical = h, v or h end
        local cursors = {}
        raw.opConfig = { numOpCursors = 0 }
        function raw.opConfig.SetOpCursor(ops, i, cursor)
            costs(0.001)
            cursors[i] = cursor
            ops.numOpCursors = math.max(ops.numOpCursors, i + 1)
        end
        function raw.opConfig.GetOpCursor(_, i) return cursors[i] or -1 end
        function raw.opConfig.ClearOpCursors(ops) cursors, ops.numOpCursors = {}, 0 end
        local hiddenOps = {}
        raw.opConfig.numOpNames, raw.opConfig.opNames, raw.opConfig.opBaseName = 0, {}, ""
        function raw.opConfig.GetOpName(ops, i)
            assert(i >= 0 and i < ops.numOpNames, "op index out of range")
            return ops.opNames[i + 1]
        end
        function raw.opConfig.SetOpIDHidden(_, i, on)
            assert(type(on) == "boolean", "bad argument")
            costs(0.001)
            hiddenOps[i] = on
        end
        function raw.opConfig.GetOpIDHidden(_, i) return hiddenOps[i] == true end
        raw.opConfig.TestOpIsHidden = raw.opConfig.GetOpIDHidden
        function raw.opConfig.HasHiddenTests() return next(hiddenOps) ~= nil end
        function raw.opConfig.ClearHiddenOps() hiddenOps = {} end
        local highOps, filters = {}, {}
        function raw.opConfig.SetOpIDHighPriority(_, i, on)
            assert(type(on) == "boolean", "bad argument")
            costs(0.001)
            highOps[i] = on
        end
        function raw.opConfig.GetOpIDHighPriority(_, i)
            assert(math.type(i) == "integer", "bad argument")
            return highOps[i] == true
        end
        function raw.opConfig.TestOpIsHighPriority() return false end
        function raw.opConfig.HasHighPriorityTests() return next(highOps) ~= nil or filters.high ~= nil end
        function raw.opConfig.ClearHighPriorityOps() highOps, filters.high = {}, nil end
        function raw.opConfig.ClearOpNames(ops) ops.numOpNames, ops.opNames = 0, {} end
        local function setFilter(key)
            return function(_, f)
                assert(type(f) == "table" and f.Test, "bad argument")
                costs(0.001)
                filters[key] = f
            end
        end
        raw.opConfig.SetOpNameHidden, raw.opConfig.SetOpNameHighPriority = setFilter("hidden"), setFilter("high")
        function raw.opConfig.GetOpNameHidden() return filters.hidden end
        function raw.opConfig.GetOpNameHighPriority() return filters.high end
        local hiddenTests = raw.opConfig.HasHiddenTests
        function raw.opConfig.HasHiddenTests() return hiddenTests() or filters.hidden ~= nil end
        function raw.UpdateLayout() costs(0.002) end
        function raw.SetHeaderLayout(_, w, h, x, y, a)
            costs(0.001)
            raw.headerWidth, raw.headerHeight, raw.headerOffsetX, raw.headerOffsetY, raw.headerAlignment = w, h, x, y, a
        end
        raw.xyGlobal = { x = 0, y = 0 }
        raw.rgba = 0xFFFFFFFF
        local function config(of)
            function of.GetConfigCopy() return { rgba = of.rgba or 0xFFFFFFFF, content = of.content } end
            function of.SetConfig(self, cfg)
                assert(type(cfg) == "table", "bad argument")
                costs(0.002)
                self.rgba, self.content = cfg.rgba, cfg.content or self.content
            end
            function of.AlignTo(self, h, v) costs(0.001) self.alignHorizontal, self.alignVertical = h, v or h end
            return of
        end
        config(raw)
        raw.sprite = config({ rgba = 0xFFFFFFFF })
        -- sliders
        raw.minValue, raw.maxValue, raw.rate, raw.scale, raw.numValues, raw.valueLabel = 0, 0, 1, 1, 0, ""
        function raw.SetValue(_, v)
            costs(0.001)
            if v < raw.minValue or v > raw.maxValue or v == raw.value then return false end
            raw.value = v
            return true
        end
        raw.isVertical, raw.spacing = false, 0
        raw.headerHeight, raw.headerWidth, raw.headerOffsetX, raw.headerOffsetY, raw.headerAlignment = 0, 0, 0, 0, 0
        raw.contentMargin = { left = 0, top = 0, right = 0, bottom = 0 }
        function raw.Undo() raw.numElements = math.max(raw.numElements - 1, 0) end
        -- models, model groups and lines
        raw.modelType, raw.modelID1, raw.invert = 0, -1, false
        raw.environment = { ambient = 0.9, contrast = 1, envMapID = -1 }
        raw.rotation, raw.worldOffset, raw.screenOffset = vector3(0, 0, 0), vector3(0, 0, 0), vector3(0, 0, 0)
        function raw.SetModel(_, kind, mid)
            assert(math.type(kind) == "integer" and math.type(mid) == "integer", "bad argument")
            costs(0.004)
            raw.modelType, raw.modelID1 = kind, mid
        end
        function raw.SetTransform(_, at, turn, size, ms)
            assert(at and turn and size and ms, "bad argument")
            costs(0.002)
            raw.rotation = turn
        end
        function raw.SetLighting(_, ambient, contrast)
            costs(0.002)
            raw.environment = { ambient = ambient, contrast = contrast, envMapID = -1 }
        end
        function raw.ResetEnvironment() costs(0.002) raw.environment = { ambient = 0.9, contrast = 1, envMapID = -1 } end
        local cameras, nextCamera = {}, 0
        raw.activeCameraID = -1
        function raw.AddCamera(_, cam)
            assert(cam, "sol: no matching function call takes this number of arguments")
            costs(0.003)
            cameras[nextCamera] = cam or {}
            nextCamera = nextCamera + 1
            return nextCamera - 1
        end
        function raw.DeleteCamera(_, k)
            cameras[k] = nil
            if raw.activeCameraID == k then raw.activeCameraID = -1 end
        end
        function raw.IsValidCameraID(_, k) return cameras[k] ~= nil end
        function raw.GetCamera(_, k)
            assert(k ~= nil, "sol: no matching function call takes this number of arguments")
            costs(0.002)
            if cameras[k] == nil then return nil end
            return fakeCamera()
        end
        function raw.SetRecolour(_, slot) assert(slot >= 0 and slot < 16, "slot out of range") costs(0.001) end
        function raw.SetRematerial(_, slot) assert(slot >= 0 and slot < 16, "slot out of range") costs(0.001) end
        function raw.RestartAnimation() costs(0.001) end
        -- paged layers, grids, progress
        raw.numPages, raw.activePage = 0, 0
        local pages = {}
        local function page(i)
            assert(math.type(i) == "integer" and i >= 0 and i < raw.numPages, "page index out of range")
            pages[i] = pages[i] or { label = "", icon = -1, enabled = true }
            return pages[i]
        end
        function raw.SetPageLabel(_, i, text) assert(type(text) == "string", "bad label") page(i).label = text end
        function raw.GetPageLabel(_, i) return page(i).label end
        function raw.SetPageIcon(_, i, s) assert(math.type(s) == "integer", "bad icon") page(i).icon = s end
        function raw.GetPageIcon(_, i) return page(i).icon end
        function raw.SetPageEnabled(_, i, on) page(i).enabled = on end
        function raw.GetPageEnabled(_, i) return page(i).enabled end
        function raw.AddHeader(_, at)
            local h = ui.Layer.new(at)
            h.isHorizontal, h.target = true, c
            return h
        end
        function raw.SetColumnRows(_, cols, rows) assert(cols > 0 and rows > 0, "bad size") raw.columns, raw.rows = cols, rows end
        function raw.SetCellSize(_, w, h) assert(w >= 0 and h >= 0, "bad size") raw.cellWidth, raw.cellHeight = w, h end
        raw.progress, raw.curValue, raw.endValue = 0, 0, 0
        function raw.Start(_, from, to) costs(0.001) raw.curValue, raw.endValue, raw.progress = from, to, 0 end
        function raw.SetAspectRatio(_, w, h, mode) assert(h ~= 0 and mode, "bad ratio") costs(0.001) end
        function raw.UnsubscribeAll(_, hook)
            assert(hooks[hook] and next(hooks[hook]), "Component doesn't have any active hooks")
            hooks[hook] = nil
        end
        raw.swipeConfig = { SetDeadZone = function() costs(0.001) end }
        function raw.SwitchCamera(_, k)
            costs(0.001)
            if cameras[k] == nil then return false end
            raw.activeCameraID = k
            return true
        end
        -- entries: lists, combos, carousels, radio groups
        local byId = {}
        raw.entries, raw.selectedEntries, raw.numSelectedEntries, raw.selectedID = {}, {}, 0, -1
        local function refresh()
            local chosen, values = {}, {}
            for _, e in ipairs(raw.entries) do
                if e.selected then
                    chosen[#chosen + 1] = e
                    values[#values + 1] = e.id
                end
            end
            raw.selectedEntries, raw.numSelectedEntries, raw.selectedValues = chosen, #chosen, values
            raw.numSelected, raw.numEntries = #chosen, #raw.entries
        end
        local function fire(trigger)
            if trigger == false then return end
            for _, fn in pairs(hooks.ONSELECTIONCHANGED or {}) do
                if fn() == false then break end
            end
        end
        local function add(label, eid)
            assert(type(label) == "string" and math.type(eid) == "integer", "bad argument")
            costs(0.002)
            if byId[eid] then return false end
            local e = { text = label, id = eid, selected = false, enabled = true, visible = true }
            byId[eid] = e
            raw.entries[#raw.entries + 1] = e
            refresh()
            return true
        end
        function raw.Add(_, a, b)
            if kind == "Carousel" or kind == "RadioGroup" then return add(b, a) end
            return add(a, b)
        end
        function raw.Clear()
            raw.numElements = 0
            byId, raw.entries, raw.selectedID = {}, {}, -1
            refresh()
        end
        function raw.SetEntrySelected(_, eid, on, trigger)
            local e = byId[eid]
            if e == nil then return false end
            if on and (raw.maxSelected == 1 or kind == "RadioGroup") then
                for _, other in ipairs(raw.entries) do other.selected = false end
            end
            e.selected = on
            refresh()
            fire(trigger)
            return true
        end
        raw.SetOptionSelected = raw.SetEntrySelected
        function raw.SetEntries(self, list, selected)
            assert(type(list) == "table", "bad argument")
            raw.Clear()
            if #list > 0 then
                for i, label in ipairs(list) do add(label, i - 1) end
            else
                for label, eid in pairs(list) do add(label, eid) end
            end
            if selected then raw.SetEntrySelected(self, selected, true, false) end
            return true
        end
        function raw.UnselectAll(_, trigger)
            -- a combo needs the events flag
            assert(kind ~= "ComboField" or type(trigger) == "boolean", "stack index 2, expected boolean, received no value")
            for _, e in ipairs(raw.entries) do e.selected = false end
            raw.selectedID, raw.hasSelection = -1, false
            refresh()
        end
        function raw.GetEntrySelected(_, eid) return byId[eid] ~= nil and byId[eid].selected end
        function raw.HasEntry(_, eid) return byId[eid] ~= nil end
        -- radio groups have none in game
        if kind == "RadioGroup" then raw.HasEntry = nil end
        function raw.Select(_, eid, trigger)
            if byId[eid] == nil then return false end
            raw.selectedID, raw.selectedLabel, raw.hasSelection = eid, byId[eid].text, true
            fire(trigger)
            return true
        end
        function raw.Remove(_, eid)
            if byId[eid] == nil then return false end
            for i, e in ipairs(raw.entries) do
                if e.id == eid then table.remove(raw.entries, i) break end
            end
            byId[eid] = nil
            if raw.selectedID == eid then raw.selectedID, raw.hasSelection = -1, false end
            refresh()
            return true
        end
        function raw.SetSelectionLimits() end
        function raw.SetVisualParams() end
        function raw.SetEntryIcon() return true end
        function raw.GetSelectedValue(_, i) return raw.selectedValues[i + 1] end
        -- entry flags: lists, carousels, radio groups
        function raw.GetEntryEnabled(_, eid) return byId[eid] ~= nil and byId[eid].enabled end
        function raw.GetEntryVisible(_, eid) return byId[eid] ~= nil and byId[eid].visible end
        function raw.SetEntryEnabled(_, eid, on)
            if byId[eid] == nil then return false end
            byId[eid].enabled = on
            return true
        end
        function raw.SetEntryVisible(_, eid, on)
            if byId[eid] == nil then return false end
            byId[eid].visible = on
            return true
        end
        raw.GetOptionEnabled, raw.SetOptionEnabled = raw.GetEntryEnabled, raw.SetEntryEnabled
        function raw.GetSelectedLabel(_, i)
            local e = raw.selectedEntries[i + 1]
            return e and e.text or ""
        end
        -- buttons, checks, text boxes
        raw.text, raw.content, raw.value = config({ content = "" }), "", kind == "Slider" and 0 or false
        local function slide(a, b, c)
            if type(a) == "table" then
                raw.minValue, raw.maxValue, raw.value, raw.valueLabel = 0, #a - 1, b or 0, a[(b or 0) + 1]
            elseif c == nil then
                assert(math.type(a) == "integer", "bad argument")
                raw.minValue, raw.maxValue, raw.value = 0, a, b
            else
                raw.minValue, raw.maxValue, raw.value = a, b, c
            end
            raw.numValues = raw.maxValue - raw.minValue + 1
            return true
        end
        function raw.Setup(_, visibility, filter, most, ...)
            costs(0.002)
            if kind == "Slider" then return slide(visibility, filter, most, ...) end
            assert(visibility and filter and most, "bad argument")
            raw.visibility, raw.filterMode, raw.maxLength = visibility, filter, most
        end
        function raw.DeleteAll() drop(inside) end
        local function child(cat, dyn)
            for k in pairs(inside) do
                if k.categoryID == cat and k.dynamicID == dyn then return k end
            end
        end
        function raw.GetChild(_, cat, dyn) return child(cat, dyn) end
        function raw.Delete(_, cat, dyn)
            local k = child(cat, dyn)
            if k == nil then return false end
            k:Destroy()
            return true
        end
        function raw.IterateDynamicComponents(_, fn)
            assert(type(fn) == "function", "bad argument")
            for k in pairs(inside) do
                costs(0.0005)
                if fn(k) then break end
            end
        end
        function raw.IterateStaticComponents(_, fn) assert(type(fn) == "function", "bad argument") end
        local function shade() costs(0.0005) raw.numElements = raw.numElements + 1 end
        raw.AddGradientH, raw.AddGradientV = shade, shade
        raw.paramsConfig = { valid = false, CheckExists = function() costs(0.0005) return false end }
        function raw.Destroy(self)
            if raw.gone then return end
            raw.gone = true
            costs(0.003)
            drop(inside)
            live = live - 1
            if parent.children then parent.children[self] = nil end
        end
        if kind == "Line" then raw.width = 1 end
        setmetatable(c, { __index = raw, __newindex = function(_, k, v)
            assert(not (kind == "Model" and k == "visible"), "sol: cannot write to a readonly property")
            costs(0.001)
            raw[k] = v
        end })
        if parent.children then parent.children[c] = true end
        return c
    end }
end
local area = { x = 0, width = 900, height = 600, xyGlobal = { x = 0, y = 0 } }
-- a buff bar slot, params set
local slot = { x = 0, paramsConfig = { valid = true, CheckExists = function() return true end,
    Get = function(_, p) return p == 8106 and 12345 or nil end } }
-- minimap parts the sweep reads
local function static(sid) return { x = 0, staticID = sid } end
local hud = { x = 0, staticID = 12, GetChild = function(_, sid) costs(0.001) return static(sid) end }
function hud.IterateStaticComponents(_, fn)
    assert(type(fn) == "function", "bad argument")
    for sid = 9, 17 do
        costs(0.0005)
        if fn(static(sid)) then break end
    end
end
local withOps = { x = 0, opConfig = { numOpNames = 2, opNames = { "Open World Map", "Clear your marker" },
    opBaseName = "", TestOpIsHidden = function() return false end, GetOpIDHidden = function() return false end,
    HasHiddenTests = function() return false end } }
function withOps.opConfig.GetOpName(ops, i)
    assert(i >= 0 and i < ops.numOpNames, "op index out of range")
    return ops.opNames[i + 1]
end
local function find(_, combined, category)
    costs(0.001)
    if combined == 284 then return slot end
    if combined == 11 then return withOps end
    if combined == 12 then return hud end
    if combined == 13 then return static(13) end
    if category then return { x = 0 } end
    return combined > 0 and area or nil
end
-- [played] run 13: (static) or (static, category, dynamic)
local iface = { GetComponent = function(_, ...)
    local n = select("#", ...)
    assert(n == 1 or n == 3, "sol: no matching function call takes this number of arguments and the specified types")
    costs(0.001)
    local static, category = ...
    if static > 1000 then return nil end
    return category and { x = 0 } or area
end }
ui = { Interfaces = { GetComponent = find, GetInterface = function(_, i)
    costs(0.001)
    return i >= 0 and i < 4000 and iface or nil
end }, Hook = { ONCLICK = "ONCLICK", ONRESIZE = "ONRESIZE", ONSELECTIONCHANGED = "ONSELECTIONCHANGED",
    ONCONTENTCHANGED = "ONCONTENTCHANGED", ONBUTTONPRESSED = "ONBUTTONPRESSED" },
    ObjectQuantityDisplayMode = { ALWAYS = 1 },
    TextContentVisibilityMode = { VISIBLE = 0, HIDDEN = 1 },
    InputFieldFilterMode = { NONE = 0, NUMERIC = 1, QUANTITY = 2 },
    AlignMode = { TOPLEFT = 0, CENTRE = 1, BOTTOMRIGHT = 2, JUSTIFY = 3 },
    GroupBoxHeaderAlignMode = { LEFT = 0, CENTRE = 1, RIGHT = 2 },
    Margin = { new = function(l, t, r, b)
        if t == nil then
            l = l or 0
            t, r, b = l, l, l
        end
        return { left = l, top = t, right = r or 0, bottom = b or 0 }
    end },
    Pos = { new = function(x, y, ...)
        assert(select("#", ...) ~= 1, "sol: no matching function call takes this number of arguments")
        if type(x) == "table" then x, y = x.x, x.y end
        return { x = x or 0, y = y or 0 }
    end },
    Size = { new = function(w, h, ...)
        assert(select("#", ...) ~= 1, "sol: no matching function call takes this number of arguments")
        if type(w) == "table" then w, h = w.width, w.height end
        return { width = w or 0, height = h or 0 }
    end } }
for _, kind in ipairs({ "Layer", "Text", "Canvas", "Rectangle", "Sprite", "List", "ComboField", "Carousel",
    "RadioGroup", "Button", "Check", "InputField", "Panel", "GroupBox", "Slider", "Line", "Model",
    "ModelGroup", "Grid", "PagedLayer", "PagedCarousel", "RadialProgressOverlay" }) do ui[kind] = part(kind) end
ui.AspectRatioMode = { NO_SCALING = 0, SCALE_WIDTH = 1, SCALE_HEIGHT = 2 }
ui.OpNameFilter = { new = function(text, exact, invert)
    costs(0.001)
    local f = { filterString = text or "", exactMatch = exact or false, invertFilter = invert or false }
    function f.Test(_, s)
        assert(type(s) == "string", "bad argument")
        local hit = f.exactMatch and s == f.filterString or s:find(f.filterString, 1, true) ~= nil
        return hit ~= f.invertFilter
    end
    return f
end }
ui.NPCCustomisation = { new = function(a)
    assert(a ~= nil, "bad argument")
    costs(0.002)
    local c = { isPlayerClone = false, modelList = {}, modelRecolourList = {}, modelRematerialList = {} }
    -- every argument needed, as in game
    function c.SetModelSlot(_, slot, mid, scale, at, turn)
        assert(scale and at and turn, "stack index 4, expected number, received no value")
        if slot < 0 or slot >= 12 then return false end
        c.modelList[slot + 1] = mid
        return true
    end
    function c.SetModelSlotRecolour(_, slot, r, a, b)
        if r < 0 or r >= 16 then return false end
        c.modelRecolourList[slot] = { a, b }
        return true
    end
    function c.SetModelSlotRematerial(_, slot, r, a, b)
        if r < 0 or r >= 16 then return false end
        c.modelRematerialList[slot] = { a, b }
        return true
    end
    return c
end }
ui.ModelType = { NONE = 0, MODEL = 1, NPC_HEAD = 2, OBJECT = 4 }
ui.ModelCameraTransition = { NONE = 0, FADE = 1, CROSSFADE = 2 }
-- creators-kit's name for the camera
ui.ModelCameraInfo = { new = function()
    local c = { useLookAt = false }
    function c.SetPosition(_, v, ms) assert(v and ms, "bad argument") end
    function c.SetLookAt(_, v, ms) assert(v and ms, "bad argument") end
    return c
end }
id = { Component = { TOPLEVEL_V2__GAME_AREA = 1, TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM = 2,
    TOPLEVEL_V2_MINIMAP__WORLD_MAP = 11, TOPLEVEL_V2_MINIMAP__MINIMAP_HUD_MIXED = 12,
    TOPLEVEL_V2_MINIMAP__XP_TRACKER = 13 },
    Font = { MUSEO_SANS_13PT_REGULAR = 1 }, Sprite = { AIF_PAGINATION_BUTTONS_3 = 3, AIF_PAGINATION_BUTTONS_4 = 4 },
    StyleSheet = { COMBO_DEFAULT = 7, INPUT_DEFAULT = 8, BUTTON_DEFAULT_LEGACY = 9, CHECKBOX_DEFAULT = 10 } }

local function vector(x, y, z, w) return { x = x, y = y, z = z, w = w } end
Vector3, Vector4 = { new = vector }, { new = vector }
CoordFine = { new = function(level, x, y, z) return { level = level, x = x, y = y, z = z } end }
World = { GetGroundHeight = function() return 100 end }

-- a small world the fake moves through
local me, cam = { x = 3200, z = 3200 }, vector(0, 2000, 0)
local function grid(x, z) return { x = x, z = z, level = 0 } end
Player = { GetEntity = function()
    return { coordGrid = grid(me.x, me.z), position = vector(me.x * 512, 100, me.z * 512), facing = 0 }
end }
local function npc(i)
    costs(0.0005)
    return { displayName = "Man", configID = 3, parentConfigID = -1, isMultiNPC = false, uid = i, facing = 0,
        facingTarget = 0, coordGrid = grid(me.x + i, me.z), position = vector(0, 0, 0), route = {},
        aabb = { minimum = vector(0, 0, 0), maximum = vector(1, 1, 1) }, config = { configName = "MAN" } }
end
local function loc(i)
    costs(0.0005)
    return { displayName = "Door", configID = 1530, parentConfigID = -1, isMultiLoc = false, width = 1, length = 1,
        coordGrid = grid(me.x, me.z + i), position = vector(0, 0, 0), rotationType = 0, shapeType = 0,
        isHidden = false, isRoofRemoved = false, config = { configName = "DOOR" } }
end
local function many(make, n)
    return function()
        local out = {}
        for i = 1, n do out[i] = make(i) end
        return out
    end
end
local stack = { coordGrid = grid(3201, 3201), position = vector(0, 0, 0), stackSize = 1,
    GetEntry = function(_, i)
        assert(i == 1, ("Invalid ObjStack entry index %s, valid index for this ObjStack is 1"):format(i))
        return { configID = 526, count = 1, config = { name = "Bones" } }
    end }
NPCList = { All = many(npc, 20), ByName = many(npc, 3), ByDistance = many(npc, 10) }
LocList = { All = many(loc, 400), ByDistance = many(loc, 40), ByName = many(loc, 5) }
ObjStackList = { All = function() return { stack } end, ByDistance = function() return { stack } end }
-- searches by config, id, uid and filter
local function search(make, n)
    return function(a)
        assert(a ~= nil, "bad argument")
        costs(0.01)
        return many(make, n)()
    end
end
for _, k in ipairs({ "ByConfig", "ByParentConfig", "ByConfigID", "ByParentConfigID", "ByUID", "Filter" }) do
    NPCList[k] = search(npc, 1)
    LocList[k] = search(loc, 2)
    ObjStackList[k] = search(function() return stack end, 1)
end
function stack.HasObj(_, c) assert(type(c) == "table", "bad config") return true end
ObjStackList.ByName = search(function() return stack end, 1)
MiniMenu = { IsOpen = function(...) assert(select("#", ...) == 0 or true) return false end }
Camera = { GetPosition = function() return vector(cam.x, cam.y, cam.z) end,
    GetFocusPosition = function() return vector(me.x * 512, 100, me.z * 512) end }
local function onScreen() return { x = 400, y = 300 } end
ScreenConvert = { CoordGridToScreen = onScreen, CoordFineToScreen = onScreen, Vector3ToScreen = onScreen,
    ScreenToCoordGrid = function() return grid(me.x, me.z) end }
MiniMenuEntryType = { NONE = 0, INTERFACE = 1, OBJ = 2, LOC = 3, NPC = 4, OTHER = 5, PLAYER = 7 }

-- configs: one object answers for every kind
local function cfg(id)
    local c = { id = id, name = "Thing", category = 1, configName = "THING" }
    local function count() costs(0.0005) return 1 end
    function c.GetParamValue(_, p) assert(p ~= nil and type(p) ~= "number", "bad param") costs(0.0005) return 4 end
    function c.HasParam(_, p) assert(p ~= nil, "bad param") costs(0.0005) return true end
    c.GetOpCursor, c.GetGroundOpCursor, c.GetInterfaceOpCursor = count, count, count
    function c.GetModelIDs() costs(0.0005) return { 1, 2 } end
    function c.GetOutputValue(_, n) assert(type(n) == "number", "bad input") costs(0.0005) return "th" end
    function c.GetInputValues() return { 1, 21 } end
    function c.HasOutputValue(_, v) return v == "st" end
    function c.GetColumnValues(_, i) assert(i < 20, "bad column") costs(0.0005) return { 1 } end
    c.GetColumnValueCount, c.GetColumnHasDefaultValues = count, function() return false end
    function c.GetColumnValueTypes() return { 0 } end
    function c.GetColumnDefaultValues() return {} end
    function c.GetStringWidth(_, s) assert(type(s) == "string", "bad text") costs(0.0005) return #s * 7 end
    function c.GetStringLineCount(_, s, w) costs(0.001) return #s * 7 // w + 1 end
    function c.GetStringHeightAndLineCount(_, s, w) costs(0.001) return 20, #s * 7 // w + 1 end
    function c.GetStringWidthMultiline(_, s, w) assert(type(s) == "string", "bad text") costs(0.001) return w end
    function c.SplitString(_, s) costs(0.002) return { s:sub(1, 10), s:sub(11) } end
    function c.GetSplitStringLine(_, s) return s:sub(11) end
    c.prereqGroupCount, c.requirementGroupCount, c.isComplete, c.progress = 1, 2, true, 10000
    local function group(_, g) assert(math.type(g) == "integer" and g >= 0, "bad group") return g < 2 end
    c.GetPrereqGroupComplete, c.GetSubItemCompletionCountForPrereqGroup = group, group
    c.GetSubItemCompletionCountForRequirementGroup = group
    return c
end
config = setmetatable({}, { __index = function(all, kind)
    local list = setmetatable({ FromID = cfg }, { __index = function() return cfg(1) end })
    rawset(all, kind, list)
    return list
end })
local slots = {}
for i = 0, 27 do slots[i + 1] = { obj = i == 0 and cfg(995) or nil, count = i == 0 and 5 or 0 } end
local backpack = { id = 93, slotCount = 28, usedSlotCount = 1, freeSlotCount = 27 }
function backpack.GetSlot(_, i) assert(i >= 0 and i < 28, "bad slot") costs(0.0005) return slots[i + 1] end
function backpack.GetSlots() costs(0.003) return slots end
function backpack.GetTotal(_, x) assert(type(x) ~= "string", "bad id") costs(0.0005) return 5 end
function backpack.GetCategoryTotal() costs(0.0005) return 5 end
Inventory = { Find = function(x) costs(0.001) return x == 99999 and nil or backpack end }
function stack.HasObjID(_, i) assert(type(i) == "number", "bad id") return i == 526 end
function stack.HasObj() return true end

-- coords with their methods
local coordFine
local function coord(x, z, level)
    local c = { x = x, z = z, level = level or 0, mapSquareX = x // 64, mapSquareZ = z // 64, localX = x % 64, localZ = z % 64 }
    function c.ToPacked() return (c.level << 28) | (x << 14) | z end
    function c.ToCoordFine(_, centre) return coordFine(c.level, x * 512 + (centre and 256 or 0), 0, z * 512 + (centre and 256 or 0)) end
    return c
end
function coordFine(level, x, y, z)
    local f = { level = level, x = x, y = y, z = z }
    function f.ToCoordGrid() return coord(x // 512, z // 512, level) end
    return f
end
grid = function(x, z) return coord(x, z, 0) end
CoordGrid = {
    new = function(a, sx, sz, lx, lz)
        if type(a) == "table" then return coord(a.x, a.z, a.level) end
        if sx == nil then return coord(a >> 14 & 0x3FFF, a & 0x3FFF, a >> 28) end
        return coord(sx * 64 + (lx or 0), sz * 64 + (lz or 0), a)
    end,
    FromCoordFine = function(f) return f.ToCoordGrid() end,
}
CoordFine = {
    new = function(level, x, y, z)
        if type(level) == "table" then return level.ToCoordFine(nil, x) end
        if type(x) == "table" then return coordFine(level, x.x, x.y, x.z) end
        if z == nil then return coordFine(level, x, 0, y) end
        return coordFine(level, x, y, z)
    end,
    FromCoordGrid = function(c, centre) return c.ToCoordFine(nil, centre) end,
}
-- as in game: pairs sees only FromID
local SKILL_NAMES = { [0] = "ATTACK", "DEFENCE", "STRENGTH", "CONSTITUTION", "RANGED", "PRAYER", "MAGIC" }
SkillType = setmetatable({ FromID = function(id) return SKILL_NAMES[id] end }, {
    __index = function(_, k)
        for id, name in pairs(SKILL_NAMES) do if name == k then return id end end
    end,
})
LocShapeType = { WALL_STRAIGHT = 0, CENTREPIECE_STRAIGHT = 10 }
GameKey = { SHIFT = 81 }
local function yes() return true end
local function no() return false end
local function five() costs(0.0002) return 5 end
for k, fn in pairs({ IsAvailable = yes, GetCombatLevel = five, GetRunEnergy = five, GetWeight = five,
    GetTrackingID = function() return nil end, GetLevelGameplay = five, GetLevelCapped = five, GetLevelUncapped = five,
    GetXPCapped = five, GetXPUncapped = five }) do Player[k] = fn end
local self = Player.GetEntity
Player.GetEntity = function()
    local e = self()
    e.coordGrid, e.uid, e.displayName = grid(me.x, me.z), 1, "Me"
    return e
end
PlayerList = { All = function() return { Player.GetEntity() } end, ByDistance = function() return { Player.GetEntity() } end,
    ByName = function() return { Player.GetEntity() } end, ByUID = function() return { Player.GetEntity() } end,
    Filter = function() return { Player.GetEntity() } end,
    Self = Player.GetEntity }
Keyboard = { IsAvailable = yes, IsBlocked = no, IsAltDown = no, IsShiftDown = no, IsControlDown = no, IsMetaDown = no,
    GetGameKeysDown = function() return {} end, IsGameKeyDown = no }
Mouse = { IsAvailable = yes, GetPosition = function() return { x = 10, y = 20 } end, GetX = five, GetY = five }
for k, fn in pairs({ IsAvailable = yes, IsRegion = no, IsMembers = yes, GetPing = five, GetRebootTimer = five,
    GetMapSquareBounds = function() return 0, 0, 199, 199 end, GetRegionSourceForCoordGrid = function(c) return c end }) do
    World[k] = fn
end
World.RemoveRoof = { Add = function(name) assert(type(name) == "string", "bad name") return true end,
    Remove = function() return true end }
Camera.IsAvailable = yes
ScreenConvert.ScreenToCoordFine = function() costs(0.0005) return coordFine(0, 1000, 0, 2000) end

-- maths values with their methods
local FIELDS = { x = true, y = true, z = true, w = true, width = true, height = true, minimum = true, maximum = true }
local function v3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, { __index = function(_, k)
    if FIELDS[k] then return nil end
    return function(self, o)
        if k == "Dot" then return self.x * o.x + self.y * o.y + self.z * o.z end
        if k == "Max" or k == "Min" or k == "Cross" or k == "Rotate" then assert(type(o) == "table", "bad argument") end
        costs(0.0003)
        return v3(self.x, self.y, self.z)
    end
end }) end
Vector2, Vector3, Vector4 = { new = vector }, { new = v3 }, { new = vector }
local function shape(t) return setmetatable(t, { __index = function(_, k)
    if FIELDS[k] then return nil end
    return function(self, a)
        assert(type(a) ~= "string", "bad argument")
        costs(0.0003)
        return self
    end
end }) end
AABB = { new = function(a, b) return shape({ minimum = a, maximum = b }) end }
Rect = { new = function(x, y, w, h) return shape({ x = x or 0, y = y or 0, width = w or 0, height = h or 0 }) end }
Quaternion = { fromYawPitchRoll = function() return shape({ x = 0, y = 0.7, z = 0, w = 0.7 }) end,
    fromMatrix = function() return shape({ x = 0, y = 0.7, z = 0, w = 0.7 }) end }
Matrix33 = { rotationY = function() return shape({}) end, fromQuaternion = function() return shape({}) end }

-- the documented data rules
local function valid(d)
    local p, l, t, c = d.positions or {}, d.lines or {}, d.tris or {}, d.rgba or {}
    assert(#p > 0, "no positions provided")
    assert(#l + #t > 0, "no triangles and no lines")
    assert(#l % 2 == 0 and #t % 3 == 0, "bad index count")
    assert(#c == 0 or #c == #p, "colour count")
    for _, list in ipairs({ l, t }) do
        for _, i in ipairs(list) do assert(i >= 0 and i < #p, "index out of range") end
    end
    return true
end

local registered, drawEvent, mostShapes = {}, false, 0
ShapeData = {
    new = function() return {} end,
    IsRegistered = function(name) return registered[name] ~= nil end,
    Register = function(name, data)
        if registered[name] then return false end
        registered[name] = valid(data) and data
        return true
    end,
    GetAllRegistered = function()
        local out = {}
        for name in pairs(registered) do out[#out + 1] = name end
        return out
    end,
}
local bags = { instance = {}, entity = {} }
local function count(bag)
    local n = 0
    for _ in pairs(bag) do n = n + 1 end
    return n
end
local function create(kind)
    local bag = bags[kind]
    return function(name)
        assert(type(name) == "string", "string expected")
        if bag[name] then return nil end
        costs(0.2)
        local raw = { name = name, isValid = true, visible = true, hasData = false, lineWidth = 2 }
        local shape = {}
        function raw.Destroy()
            if not raw.isValid then return false end
            costs(0.2)
            raw.isValid, bag[name] = false, nil
            return true
        end
        function raw.SetShapeData(_, data)
            costs(0.04)
            raw.hasData = valid(data)
            return true
        end
        function raw.SetShapeDataName(_, n)
            if not registered[n] then return false end
            raw.hasData, raw.uses = true, n
            return true
        end
        function raw.SetDrawDistance(_, a, b) raw.near, raw.far = b and a or 0, b or a end
        setmetatable(shape, {
            __index = function(_, k)
                if k == "drawDistances" then return raw.near or 0 end
                return raw[k]
            end,
            __newindex = function(_, k, v)
                costs(k == "coordFine" and 0.05 or 0.002)
                raw[k] = v
            end,
        })
        bag[name] = shape
        mostShapes = math.max(mostShapes, count(bag))
        return shape
    end
end
local function all(kind)
    return function()
        local out = {}
        for _, shape in pairs(bags[kind]) do out[#out + 1] = shape end
        return out
    end
end
local function destroyNamed(kind)
    return function(name)
        local shape = type(name) == "table" and name or bags[kind][name]
        return shape ~= nil and shape:Destroy()
    end
end
ShapeData.Unregister = function(name)
    if not registered[name] then return false end
    registered[name] = nil
    for _, kind in ipairs({ "instance", "entity" }) do
        for _, shape in ipairs(all(kind)()) do
            if shape.uses == name then shape:Destroy() end
        end
    end
    return true
end
ShapeList = {
    CreateInstance = create("instance"), CreateEntity = create("entity"),
    GetInstance = function(name) costs(0.001) return bags.instance[name] end,
    GetEntity = function(name) return bags.entity[name] end,
    GetAllInstances = all("instance"), GetAllEntities = all("entity"),
    DestroyInstance = destroyNamed("instance"), DestroyEntity = destroyNamed("entity"),
    Draw = function(s)
        assert(drawEvent, "Draw can only be called in a draw event")
        costs(0.006)
        if s.shapeDataName then assert(registered[s.shapeDataName], "not registered")
        else valid(s.shapeData or { positions = s.shapePositions, lines = s.shapeLines, tris = s.shapeTris,
            rgba = s.shapeRGBA }) end
        scene = scene + 0.004
    end,
    DrawLine = function(s)
        assert(drawEvent and #s.positions > 1, "two positions needed")
        costs(0.005)
    end,
}

local handlers, saved, lines = {}, {}, {}
-- each key in the order it first subscribed
local function event(name)
    local subs, order, known = {}, {}, {}
    local function fire(p)
        for _, key in ipairs(order) do
            if subs[key] then subs[key](p) end
        end
    end
    return {
        Subscribe = function(key, fn)
            if not known[key] then order[#order + 1], known[key] = key, true end
            subs[key], handlers[name] = fn, fire
        end,
        Unsubscribe = function(key)
            subs[key] = nil
            if next(subs) == nil then handlers[name] = nil end
        end,
    }
end
Event = setmetatable({}, { __index = function(all, name)
    rawset(all, name, event(name))
    return all[name]
end })

-- one scripted happening every 40 frames
local function menuOf(kind)
    return { miniMenu = { entryCount = 2, entries = {
        { verbText = "Use", subjectText = "Thing", actionEntryType = kind, actionType = 1, opIndex = 1,
            coordGridX = me.x, coordGridZ = me.z, fromMiniMap = false },
        { verbText = "Follow", subjectText = "Someone", actionEntryType = 7, actionType = 2, opIndex = 2 } } } }
end
local function ugVar(id, old, new)
    return { var = { id = id, configName = "QUEST_FORT_SLAYER", isVarBit = true, baseVar = { id = 10818 },
        varBitMask = 3 }, oldValue = old, newValue = new }
end
local SCRIPT = {
    function() return "MiniMenuOpened", menuOf(4) end,
    function() return "MiniMenuOpened", menuOf(3) end,
    function() return "MiniMenuOpened", menuOf(2) end,
    function() return "InventoryUpdated", { inv = { id = 93 }, slotsUpdated = { 0, 1 } } end,
    function() return "ChatMessage", { chatType = 0, chatMessage = "hello", senderNameSimple = "" } end,
    function()
        if handlers.VarTransmit then handlers.VarTransmit(ugVar(-52847, 0, 1)) end
        return "VarTransmit", ugVar(-52853, 0, 1)
    end,
    function()
        me.x, cam.x = me.x + 100, cam.x + 400
        return "RegionCreated", { regionGridCorner = grid(me.x, me.z), regionGridWidth = 104, regionGridLength = 104,
            mapSquareMinX = 49, mapSquareMaxX = 51, mapSquareMinZ = 49, mapSquareMaxZ = 51 }
    end,
    function() return "WorldCreated", { mapSquareMinX = 49, mapSquareMaxX = 51, mapSquareMinZ = 49, mapSquareMaxZ = 51 } end,
}
-- requests finish 3 frames after they start
local requests = {}
local function answer(r)
    r.finished = true
    if r.cancelled then
        r.failed = true
    elseif r.baseURL.closed then
        r.failed, r.errorInfo = true, "connection refused"
    else
        r.responseCode = r.url:find("nothere") and 404 or 200
        r.successful = r.responseCode == 200
        r.header, r.data = "HTTP/1.0 200", r.successful and ("x"):rep(20480) or ""
        r.downloadedBytes, r.downloadTotalBytes, r.progress = #r.data, #r.data, 1
        if r.onProgress then r.onProgress(r) end
    end
    if r.onDone then r.onDone(r) end
end
-- permissions by number, set by ppe and ppd
local allowed = {}
-- plugin chat lines, sent next frame
local chatQueue = {}
Chat = { AddMessage = function(text)
    assert(type(text) == "string", "bad message")
    assert(allowed[2], "chatAccess not granted")
    chatQueue[#chatQueue + 1] = text
end }
ChatType = { PLUGIN = 33 }
local function tickRequests()
    for i = 1, #chatQueue do
        if handlers.ChatMessage then handlers.ChatMessage({ chatType = 33, chatMessage = chatQueue[i] }) end
        chatQueue[i] = nil
    end
    for r, left in pairs(requests) do
        if left <= 1 then
            requests[r] = nil
            answer(r)
        else
            requests[r] = left - 1
        end
    end
end
local function send(r, done, progress)
    assert(allowed[1], "httpAccess not granted")
    assert(not r.started, "already sent")
    r.started, r.onDone, r.onProgress = true, done, progress
    requests[r] = 3
end
HTTPRequest = { new = function(base, path)
    assert(type(base) == "table", "stack index 1, expected userdata, received " .. type(base))
    local r = { baseURL = base, path = path, url = base.url .. (path or ""), finished = false, successful = false,
        failed = false, timedOut = false, cancelled = false, responseCode = 0, errorCode = 0, errorInfo = "",
        header = "", data = "", downloadedBytes = 0, downloadTotalBytes = 0 }
    function r.Get(self, done, progress) send(self, done, progress) end
    function r.Post(self, body, done, progress)
        assert(type(body) == "string", "bad body")
        send(self, done, progress)
    end
    function r.AddHeader(_, k, v) assert(type(k) == "string" and type(v) == "string", "bad header") end
    function r.Cancel(self)
        if self.finished then return end
        requests[self] = nil
        self.cancelled = true
        answer(self)
    end
    return r
end }

local function happen(frame)
    tickRequests()
    if handlers.Logic then handlers.Logic({ logicTick = frame }) end
    if frame % 40 ~= 0 then return end
    local name, payload = SCRIPT[frame // 40 % #SCRIPT + 1]()
    if handlers[name] then handlers[name](payload) end
end
-- typed setters check their value
local function setter(check)
    return function(_, k, v)
        assert(type(k) == "string", "bad key")
        assert(check(v), "bad value")
        costs(0.002)
        saved[k] = v
        return true
    end
end
local function getter(_, k)
    assert(type(k) == "string", "bad key")
    costs(0.001)
    return saved[k]
end
local function any(v) return v ~= nil and type(v) ~= "function" and type(v) ~= "userdata" end
PersistentDB = {
    CheckExists = function(_, k) assert(type(k) == "string", "bad key") return saved[k] ~= nil end,
    CheckExistsTyped = function(_, k) return saved[k] ~= nil end,
    GetString = getter, GetInt = getter, GetFloat = getter, GetBool = getter, Get = getter, GetStructuredData = getter,
    SetString = setter(function(v) return type(v) == "string" end),
    SetInt = setter(function(v) return math.type(v) == "integer" end),
    SetFloat = setter(function(v) return type(v) == "number" end),
    SetBool = setter(function(v) return type(v) == "boolean" end),
    SetStructuredData = setter(function(v) return type(v) == "table" end),
    Set = setter(any),
    Clear = function() saved = {} end,
    Delete = function(_, k)
        assert(type(k) == "string", "bad key")
        local had = saved[k] ~= nil
        saved[k] = nil
        return had
    end,
    IterateEntries = function(_, fn)
        assert(type(fn) == "function", "bad argument")
        local n = 0
        for k, v in pairs(saved) do
            n = n + 1
            costs(0.0002)
            if fn(k, v) then break end
        end
        return n
    end,
}
PersistentDBType = { BOOL = 0, INT = 1, FLOAT = 2, STRING = 3, STRUCTURED_DATA = 4 }
function log(text) lines[#lines + 1] = text end

local timing = require("timing")
timing.spin = function(units) costs(units * 0.012) end

--
-- the run
--

-- run 22: permissions, console, options, sounds, files
PluginPermissions = { httpAccess = 1, chatAccess = 2, trackingAccess = 3 }
local consoleSaid = {}
Plugin = { urls = { harvest = { url = "http://127.0.0.1:8777" }, closed = { url = "http://127.0.0.1:9", closed = true } } }
function Plugin.HasPermission(p) assert(type(p) == "number", "bad permission") return allowed[p] == true end

-- api-check-clear on a store of its own
local sideOn = false
local function sidecar()
    local store = {}
    local db = {
        SetInt = function(_, k, v) store[k] = v end, GetInt = function(_, k) return store[k] end,
        SetString = function(_, k, v) store[k] = v end, GetString = function(_, k) return store[k] end,
        Clear = function() store = {} end,
        IterateEntries = function(_, fn)
            for k, v in pairs(store) do
                if fn(k, v) then break end
            end
        end,
    }
    return function()
        local env = setmetatable({ PersistentDB = db }, { __index = _G })
        assert(loadfile(HERE .. "clearcheck/main.lua", "t", env))()
    end
end
local runSide = sidecar()
function ExecuteConsoleCommand(cmd)
    assert(type(cmd) == "string", "bad command")
    consoleSaid[#consoleSaid + 1] = cmd
    local verb, name = cmd:match("^(pp[ed]) api%-check (%a+)$")
    if verb then allowed[PluginPermissions[name]] = verb == "ppe" or nil end
    if cmd == "prl api-check-clear" or (cmd == "pon api-check-clear" and not sideOn) then
        sideOn = true
        runSide()
    end
    if cmd == "poff api-check-clear" then sideOn = false end
end

local function option(name)
    local o = { setting = 5, min = 0, max = 10, isToggle = false, hasLabels = true, isModifiable = true }
    function o.CheckIsValidSetting(_, v) assert(type(v) == "number", "bad setting") return v >= o.min and v <= o.max end
    function o.GetLabel(_, v) return o:CheckIsValidSetting(v) and name .. v or nil end
    function o.Set(self, v)
        if math.type(v) ~= "integer" or not self:CheckIsValidSetting(v) then return false end
        self.setting = v
        return true
    end
    return o
end
game = { options = setmetatable({}, { __index = function(all, name)
    local o = option(name)
    rawset(all, name, o)
    return o
end }) }

-- as in game: id first, then name
id.Sound = { [9] = "CLICK", [2] = "BEEP", [40] = "HUM" }
local soundIds = 0
audio = { SoundPlaybackParams = { new = function()
    return { type = 7, audioBus = 1, volume = 1, numLoops = 0, delayTick = 0, samplingRate = 0, emitterShape = 4,
        level = -1, minDistance = 0, maxDistance = 0, origin = vector(0, 0, 0) }
end } }
function audio.Play(res, p)
    assert(type(res) == "number" or type(res) == "table", "bad resource")
    if type(res) == "table" and res.broken then return nil end
    soundIds = soundIds + 1
    local s = { id = soundIds, isPlaying = (p and p.delayTick or 0) == 0, isPaused = false }
    function s.Pause(self) self.isPaused = self.isPlaying end
    function s.Resume(self) self.isPaused = false end
    function s.Stop(self) self.isPlaying, self.isPaused = false, false end
    function s.Start(self) self.isPlaying = true end
    return s
end
function audio.Stop(i) assert(type(i) == "number", "bad id") end
function audio.StopSoundsUsingResource(res) assert(res ~= nil, "bad resource") end

PluginResourceLoadResult = { success = 0, errorFilesystem = 1, errorDecode = 2, errorExceedsLimits = 3, errorConstruction = 4 }
local function resource(file, code)
    local r = { path = "C:/plugins/api-check/resources/" .. file, loaded = false, inUse = false, broken = code ~= 0 }
    function r.Load(self)
        self.loaded = code == 0
        return code
    end
    function r.Unload(self) self.loaded = false end
    return r
end
Plugin.resources = { dot = resource("dot.png", 0), wide = resource("wide.png", 3), bad_image = resource("bad_image.png", 2),
    bad_sound = resource("bad_sound.ogg", 2), more = { dot = resource("more/dot.png", 0) } }

APICHECK_SWEEP_RUN = false
APICHECK_SUITES = { "world", "sweep", "layout", "strokes", "lookups", "canvas", "interfaces", "parts", "limits", "controls", "collections", "sprites", "components", "drawing", "shapes", "saves" }
dofile(HERE .. "apicheck/main.lua")
local ms, clock, frames, slowest, slowStep = 20, 0, 0, 0, nil
-- main.lua's own last words, matched whole
local DONE = "[apicheck] finished, results are saved"
local function ended(line)
    return line == DONE or line:find("^%[apicheck%] run stopped") or line:find("^%[apicheck%] can't time")
end
while not ended(lines[#lines])
    and frames < 900000 do
    script, scene, drawEvent = 0, 0, true
    if handlers.Draw then handlers.Draw({ timeDeltaSecs = ms / 1000 }) end
    drawEvent = false
    happen(frames)
    if script > slowest then slowest, slowStep = script, lines[#lines] end
    for _, bag in pairs(bags) do
        for _, shape in pairs(bag) do
            if shape.visible then scene = scene + 0.003 end
        end
    end
    frames = frames + 1
    ms = math.max(6 + script, 14 + scene + 2 * math.sin(frames / 90)) + math.random() * 2
    if math.random() < 0.02 then ms = ms + math.random() * 40 end
    clock = clock + ms
end

local results, stopped, out = 0, 0, {}
for _, line in ipairs(lines) do
    -- main.lua's runStep line only
    if line:find(" stopped: ", 1, true) then
        stopped = stopped + 1
        print(line)
    end
end
for key, line in pairs(saved) do
    if key:match("result %d+$") then
        results = results + 1
        out[#out + 1] = key:match("result %d+$") .. " " .. line
    end
end
table.sort(out)

check("the run finishes", lines[#lines] == DONE, lines[#lines])
check("no step stops early", stopped == 0, stopped)
check("no frame nears the 1000 ms limit", slowest < 500, ("%.0f ms in %s"):format(slowest, slowStep))
check("nothing is left on screen", live == 0 and count(bags.instance) + count(bags.entity) == 0, live)
check("no names left registered", next(registered) == nil)
check("never more than 2000 shapes", mostShapes <= 2000, mostShapes)
check("window parts stay under 4096", highest < 2100, highest)
-- costs planted above, ms
for what, want in pairs({
    ["100 tiles, all change colour: instances, colour"] = 0.2,
    ["100 tiles, all moved: instances, SetShapeData with new points"] = 4,
    ["100 tiles, hidden and shown: instances, visible"] = 0.2,
    ["100 instances found again: GetInstance by name"] = 0.1,
    ["500 tiles on screen, nothing changes: an instance each"] = 1.5,
}) do
    local got
    for _, line in ipairs(out) do
        if line:find(what, 1, true) then got = tonumber(line:match("| (%-?[%d.]+) ms [^|]*$")) end
    end
    check(what, got and math.abs(got - want) < 0.35 * want, got)
end
print(("%d results, %d frames, %.1f minutes in game, slowest frame %.0f ms"):format(results, frames, clock / 60000,
    slowest))

if arg and arg[1] then
    local f = assert(io.open(arg[1], "w"))
    for _, line in ipairs(out) do f:write("[apicheck] ", (line:gsub("^result %d+ ", "")), "\n") end
    f:close()
end
local function said(text)
    for _, line in ipairs(out) do
        if line:find(text, 1, true) then return true end
    end
end
check("launch ran ppr, then ppe", consoleSaid[1] == "ppr api-check" and consoleSaid[2] == "ppe api-check httpAccess",
    table.concat(consoleSaid, "; "))
check("Clear ran on the sidecar's save", said("after prl 1 keys, the one written after yes, ended at done"))
check("the sidecar ends off", not sideOn)
check("every permission given back after ppd", allowed[1] and allowed[2] and allowed[3])
check("probe lines heard, edited by the first handler", said("1 of 1 heard") and said("5 of 5 heard") and said("saw it edited"))
check("no option left stashed", saved["apicheck:option"] == nil)
check("no sound left playing", said("then playing false"))
print(("%d passed, %d failed"):format(checked - failed, failed))
os.exit(failed == 0 and 0 or 1)
