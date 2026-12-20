-- A client ui that records where everything lands.
--
-- Installs ui, config.Font, id.Font and Event as globals so real PrettyUI and real plugin code
-- run unchanged. Widths come from fontwidths.lua, made by rs3api.fonts off the cache fonts.

local fake = {}
-- bumped by every change to a component, for input's layout cache
fake.version = 0

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local made = dofile(HERE .. "fontwidths.lua")
local widths = made.fonts
fake.fontNames = made.names

-- methods PrettyUI calls that change nothing we measure
local QUIET = {
    SetAspectRatio = true, UpdateLayout = true, FlagRestricted = true, AlignTo = true,
    SetConfig = true, SetRotation = true,
}

fake.unknown = {}
-- documented read-only fields, from apigap.py --lua
do
    local here = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
    local ok, list = pcall(dofile, here .. "readonly_fields.lua")
    fake.READONLY = ok and list or nil
end
fake.all = {}

-- font width, one line, tags out
local function lineWidth(font, text)
    local f = widths[font]
    if f == nil then
        return nil
    end
    text = text:gsub("<[^>]*>", "")
    local total, prev = 0, nil
    for _, code in utf8.codes(text) do
        local ch = utf8.char(code)
        total = total + (f.w[ch] or f.w["?"] or 0)
        if prev ~= nil then
            total = total + (f.kern[prev .. ch] or 0)
        end
        prev = ch
    end
    return math.floor(total + 0.5)
end
fake.lineWidth = lineWidth

-- splits an overlong word by characters
local function chunks(font, word, wrap)
    local out, cur = {}, ""
    for _, code in utf8.codes(word) do
        local ch = utf8.char(code)
        if cur ~= "" and lineWidth(font, cur .. ch) > wrap then
            out[#out + 1] = cur
            cur = ch
        else
            cur = cur .. ch
        end
    end
    out[#out + 1] = cur
    return out
end

-- greedy word wrap, br forces a break
local function lineCount(font, text, wrap)
    local n = 0
    for part in (text .. "<br>"):gmatch("(.-)<br>") do
        local line = ""
        n = n + 1
        for word in part:gmatch("%S+") do
            local pieces = { word }
            if lineWidth(font, word) > wrap then
                pieces = chunks(font, word, wrap)
            end
            for _, piece in ipairs(pieces) do
                local next = line == "" and piece or line .. " " .. piece
                if line ~= "" and lineWidth(font, next) > wrap then
                    n = n + 1
                    line = piece
                else
                    line = next
                end
            end
        end
    end
    return n
end
fake.lineCount = lineCount

-- one metatable, so type() reads userdata
local fontMeta = {}
local function fontObject(fontId)
    local f = widths[fontId]
    if f == nil then
        return nil
    end
    local configName
    for n, id in pairs(fake.fontNames or {}) do
        if id == fontId then configName = n break end
    end
    return setmetatable({
        id = fontId,
        configName = configName,
        typeName = "Font",
        baseline = f.baseline,
        -- the client sums across a br
        GetStringWidth = function(_, text)
            return lineWidth(fontId, tostring(text))
        end,
        GetStringLineCount = function(_, text, wrap)
            return lineCount(fontId, tostring(text), wrap)
        end,
        GetStringWidthMultiline = function(_, text, wrap)
            local most = 0
            for part in (tostring(text) .. "<br>"):gmatch("(.-)<br>") do
                most = math.max(most, math.min(wrap, lineWidth(fontId, part)))
            end
            return most
        end,
    }, fontMeta)
end
fake.font = fontObject

-- enum values name themselves on read
local function enum(name)
    return setmetatable({}, { __index = function(t, k)
        local v = name .. "." .. k
        rawset(t, k, v)
        return v
    end })
end

-- text, sprite and scrollbar parts, per ui.d.ts
local SUBS = {
    Button = { "text", "sprite", "contentMargin" },
    Check = { "text", "sprite" },
    InputField = { "text", "containerSprite", "scrollbar", "contentMargin" },
    ComboField = { "entryText", "entrySprite", "buttonSprite", "headerSprite", "scrollbar", "contentMargin", "headerMargin" },
    List = { "entryText", "entrySprite", "buttonSprite", "headerSprite", "scrollbar", "contentMargin", "headerMargin" },
    Slider = { "labelsText", "thumbSprite", "trackSprite", "notchSprite" },
    GroupBox = { "headerText", "contentBackgroundSprite", "headerBackgroundSprite", "contentMargin" },
    RadioGroup = { "labelsText", "buttonSprite", "entryMargin" },
    Carousel = { "entryText", "buttonSprite", "backgroundSprite", "contentMargin" },
    PagedLayer = { "backgroundSprite", "contentMargin" },
    PagedCarousel = { "backgroundSprite", "contentMargin", "buttonSprite", "pageBackgroundSprite", "pageContentMargin" },
    RadialProgressOverlay = { "maskSprite" },
}

local Comp = {}
local compMeta

-- a part's config copies across
local subMethods = {
    SetConfig = function(sub, cfg)
        for k, v in pairs(cfg or {}) do
            rawset(sub, k, v)
        end
    end,
}
local subMeta = {
    __index = function(_, k)
        if subMethods[k] ~= nil then
            return subMethods[k]
        end
        if type(k) == "string" and k:match("^%u") then
            fake.unknown["part:" .. k] = true
            return function() end
        end
    end,
}
fake.subMeta = subMeta

-- [played] api-check run 9 (952-4): controls as made
local MADE = {
    Button = { canToggle = false, isToggled = false, mode = 1, associatedObjectID = -1 },
    Check = { value = false, buttonSize = 0, alignment = -1 },
    InputField = { maxLength = 0, filterMode = 0, visibility = 0, inputMode = 0, emptyText = "" },
}

local function new(kind, parent)
    fake.version = fake.version + 1
    local c = setmetatable({
        _kind = kind, _parent = parent, _children = {}, _hooks = {},
        _pos = { x = 0, y = 0, xp = 0, yp = 0, xs = 0, ys = 0 },
        _size = { w = 0, h = 0, wp = 0, hp = 0 },
        _props = { hidden = false, alpha = 1, content = "", maxLines = 0 },
        _ops = {}, _scrollX = 0, _scrollY = 0, _scrollW = 0, _scrollH = 0,
        -- raw fields, not in _props
        _destroyed = false, _hostedRoot = false, _creator = false,
    }, compMeta)
    if parent ~= nil then
        parent._children[#parent._children + 1] = c
    end
    for _, name in ipairs(SUBS[kind] or {}) do
        c._props[name] = setmetatable({ content = "" }, subMeta)
    end
    for k, v in pairs(MADE[kind] or {}) do
        c._props[k] = v
    end
    fake.all[#fake.all + 1] = c
    return c
end

-- one walk up, not two per level
local function parentSize(c)
    local p = c._parent
    if p == nil then
        return 0, 0
    end
    local _, _, w, h = Comp.placed(p, parentSize(p))
    return w, h
end

-- percentages round half up, as measured
local function pc(v)
    return math.floor(v + 0.5)
end

--- placement in a parent that size
-- self part subtracted, docs say added
function Comp.placed(c, pw, ph)
    local w = c._size.w + pc(c._size.wp * pw)
    local h = c._size.h + pc(c._size.hp * ph)
    return c._pos.x + pc(c._pos.xp * pw) - pc(c._pos.xs * w), c._pos.y + pc(c._pos.yp * ph) - pc(c._pos.ys * h), w, h
end

function Comp.width(c)
    local _, _, w = Comp.placed(c, parentSize(c))
    return w
end

function Comp.height(c)
    local _, _, _, h = Comp.placed(c, parentSize(c))
    return h
end

function Comp.x(c)
    return (Comp.placed(c, parentSize(c)))
end

function Comp.y(c)
    local _, y = Comp.placed(c, parentSize(c))
    return y
end

-- screen box, scroll offsets taken off
function Comp.box(c)
    local x, y = 0, 0
    local k = c
    while k ~= nil do
        x = x + Comp.x(k)
        y = y + Comp.y(k)
        local p = k._parent
        if p ~= nil then
            x = x - p._scrollX
            y = y - p._scrollY
        end
        k = p
    end
    return { x = x, y = y, w = Comp.width(c), h = Comp.height(c) }
end

function Comp.visible(c)
    while c ~= nil do
        if c._props.hidden or c._destroyed then
            return false
        end
        c = c._parent
    end
    return true
end

local methods = {}

-- set in place, no new table
-- [played] run 10: a wrapped 32-bit int
local function int32(v)
    return math.tointeger((math.floor((v or 0) + 0.5) + 2 ^ 31) % 2 ^ 32 - 2 ^ 31)
end

function methods:SetPos(x, y, xp, yp, xs, ys)
    local p = self._pos
    p.x, p.y, p.xp, p.yp, p.xs, p.ys = int32(x), int32(y), xp or 0, yp or 0, xs or 0, ys or 0
end

function methods:SetX(x, xp, xs)
    self._pos.x, self._pos.xp, self._pos.xs = x or 0, xp or 0, xs or 0
end

function methods:SetY(y, yp, ys)
    self._pos.y, self._pos.yp, self._pos.ys = y or 0, yp or 0, ys or 0
end

function methods:SetSize(w, h, wp, hp)
    local s = self._size
    s.w, s.h, s.wp, s.hp = int32(w), int32(h), wp or 0, hp or 0
end

function methods:SetWidth(w, wp)
    self._size.w, self._size.wp = w or 0, wp or 0
end

function methods:SetHeight(h, hp)
    self._size.h, self._size.hp = h or 0, hp or 0
end

local function unlink(c)
    local p = c._parent
    if p == nil then
        return nil
    end
    -- a parent cut down by luaKB
    if p._children == nil then return p end
    for i, k in ipairs(p._children) do
        if k == c then
            table.remove(p._children, i)
            return p
        end
    end
    return p
end

function methods:Destroy()
    unlink(self)
    self._destroyed = true
end

-- store the part, not the handle
function methods:MoveToFront()
    local c = fake.unwrap(self)
    local p = unlink(c)
    if p ~= nil then
        p._children[#p._children + 1] = c
    end
end

function methods:MoveToBack()
    local c = fake.unwrap(self)
    local p = unlink(c)
    if p ~= nil then
        table.insert(p._children, 1, c)
    end
end

-- listeners per hook in order; one per id
function methods:Subscribe(hook, a, b)
    local key, fn = "", a
    if b ~= nil then
        key, fn = a, b
    end
    local list = self._hooks[hook] or {}
    for _, l in ipairs(list) do
        if l.id == key then
            l.fn = fn
            self._hooks[hook] = list
            return
        end
    end
    list[#list + 1] = { id = key, fn = fn }
    self._hooks[hook] = list
end

function methods:Unsubscribe(hook, key)
    local list = self._hooks[hook]
    if list == nil then
        return
    end
    for i, l in ipairs(list) do
        if l.id == (key or "") then
            table.remove(list, i)
            break
        end
    end
    if #list == 0 then
        self._hooks[hook] = nil
    end
end

function methods:UnsubscribeAll(hook)
    self._hooks[hook] = nil
end

function methods:SetScrollPos(x, y)
    self._scrollX, self._scrollY = x or 0, y or 0
end

function methods:SetScrollSize(w, h)
    self._scrollW, self._scrollH = w or 0, h or 0
end

function methods:DeleteAll()
    for _, k in ipairs(self._children) do
        k._destroyed = true
    end
    self._children = {}
end

function methods:IterateStaticComponents(fn)
    for _, k in ipairs(self._children) do
        if fn(k, Comp.visible(k)) == false then
            return
        end
    end
end
methods.IterateDynamicComponents = methods.IterateStaticComponents

-- [played] api-check run 8 (952-4): entries, selection, events
-- events from triggerEvents wait for input.tick, two a change
fake.pending = {}
local function queue(c, old, new)
    fake.pending[#fake.pending + 1] = { c, old or new, 0 }
    fake.pending[#fake.pending + 1] = { c, new, 1 }
end

local function entryOf(c, entryId)
    for i, e in ipairs(c._props.entries or {}) do
        if e.id == entryId then return e, i end
    end
end

-- entries by id, arrays from 0
function methods:SetEntries(entries, selected)
    local list = {}
    if #entries > 0 then
        for i, label in ipairs(entries) do
            list[#list + 1] = { id = i - 1, label = label }
        end
    else
        for label, entryId in pairs(entries) do
            list[#list + 1] = { id = entryId, label = label }
        end
        table.sort(list, function(a, b) return a.id < b.id end)
    end
    self._props.entries = list
    self._props.selectedID = selected
    return true
end

-- argument order differs by kind; a list takes a repeated id, a combo refuses it
function methods:Add(a, b)
    local list = self._props.entries or {}
    local entryId, label = b, a
    if self._kind == "RadioGroup" or self._kind == "Carousel" then entryId, label = a, b end
    if self._kind ~= "List" and entryOf(self, entryId) then return false end
    list[#list + 1] = { id = entryId, label = label }
    self._props.entries = list
    -- [played] carousels and radio groups pick their first; combos and lists do not
    if self._props.selectedID == nil and (self._kind == "Carousel" or self._kind == "RadioGroup") then
        self._props.selectedID = list[1].id
        list[1].selected = self._kind == "RadioGroup" or nil
    end
    return true
end

-- a combo: nil back, events only when asked
function methods:Select(entryId, trigger)
    if entryOf(self, entryId) == nil then return nil end
    local old = self._props.selectedID
    self._props.selectedID = entryId
    if trigger == true then queue(self, old, entryId) end
end

-- a list or radio group: maxSelected 1 as made
function methods:SetEntrySelected(entryId, selected, trigger)
    local e = entryOf(self, entryId)
    if e == nil then return nil end
    if selected and not e.selected then
        local chosen = 0
        for _, other in ipairs(self._props.entries) do
            if other.selected then chosen = chosen + 1 end
        end
        local most = self._props.maxSelected or 1
        if self._kind == "RadioGroup" then
            -- [inferred] the newest replaces the oldest at the limit
            if chosen >= (self._props.radioMost or 1) then
                for _, other in ipairs(self._props.entries) do other.selected = false end
            end
        elseif chosen >= most then
            -- [inferred] a full list keeps what it has
            return true
        end
    end
    e.selected = selected and true or false
    if self._kind == "RadioGroup" and selected then self._props.selectedID = entryId end
    if trigger == true then queue(self, nil, entryId) end
    return true
end
methods.SetOptionSelected = methods.SetEntrySelected

function methods:GetEntrySelected(entryId)
    local e = entryOf(self, entryId)
    return e ~= nil and e.selected == true
end

function methods:UnselectAll()
    for _, e in ipairs(self._props.entries or {}) do e.selected = false end
    if self._kind == "ComboField" then self._props.selectedID = -1 end
end

function methods:HasEntry(entryId)
    return entryOf(self, entryId) ~= nil
end

-- the selected entry removed: the selection moves on
function methods:Remove(entryId)
    local _, i = entryOf(self, entryId)
    if i == nil then return false end
    table.remove(self._props.entries, i)
    if self._props.selectedID == entryId then
        local first = self._props.entries[1]
        self._props.selectedID = first and first.id or -1
    end
    return true
end

function methods:SetSelectionLimits(least, most)
    if least > most then return false end
    self._props.radioMost = most
    return true
end

-- out of range reads -1
function methods:GetSelectedValue(index)
    local n = 0
    for _, e in ipairs(self._props.entries or {}) do
        if e.selected then
            if n == index then return e.id end
            n = n + 1
        end
    end
    return -1
end

-- a slider's range, a text box's length
function methods:Setup(a, b, c)
    if self._kind == "InputField" then
        if c == nil then error("stack index 2, expected number, received no value", 2) end
        -- [played] 0 reads 255, -1 reads 9999
        local most = c == 0 and 255 or c
        if most < 0 or most > 9999 then most = 9999 end
        self._props.visibility, self._props.filterMode, self._props.maxLength = a, b, most
        return true
    end
    if self._kind ~= "Slider" then
        return true
    end
    if c == nil then
        self._props.minValue, self._props.maxValue, self._props.value = 0, a, b
    else
        self._props.minValue, self._props.maxValue, self._props.value = a, b, c
    end
    return true
end

function methods:SetAssociatedObject(objId, quantity)
    self._props.associatedObjectID = objId
    self._props.associatedObjectQuantity = quantity
end

function methods:AddText(x, y, a, b, c, d)
    if type(a) == "number" then
        -- area form, width and height first
        self._ops[#self._ops + 1] = { op = "text", x = x, y = y, w = a, h = b, text = c, font = d and d.font,
            colour = d and d.rgba }
    elseif type(b) == "table" then
        self._ops[#self._ops + 1] = { op = "text", x = x, y = y, text = a, font = b.font, colour = b.rgba }
    else
        self._ops[#self._ops + 1] = { op = "text", x = x, y = y, text = a, font = b, colour = c }
    end
end

function methods:AddRectangle(x, y, w, h, colour)
    self._ops[#self._ops + 1] = { op = "rect", x = x, y = y, w = w, h = h, colour = colour }
end

function methods:AddOutline(x, y, w, h, thickness, colour)
    self._ops[#self._ops + 1] = { op = "outline", x = x, y = y, w = w, h = h, thickness = thickness, colour = colour }
end

function methods:AddSprite(x, y, w, h, sprite)
    self._ops[#self._ops + 1] = { op = "sprite", x = x, y = y, w = w, h = h, sprite = sprite }
end

function methods:AddLine(x, y, x2, y2)
    self._ops[#self._ops + 1] = { op = "line", x = x, y = y, x2 = x2, y2 = y2 }
end

methods.AddGradientH = methods.AddRectangle
methods.AddGradientV = methods.AddRectangle

function methods:AddTriangle() end

-- a canvas's drawing, or a list's entries
function methods:Clear()
    self._ops = {}
    self._props.entries = nil
    -- a combo reads -1 after, a carousel 0
    if self._kind == "ComboField" then self._props.selectedID = -1 end
    if self._kind == "Carousel" then self._props.selectedID = 0 end
end

-- ui.ComponentType names, per ui.d.ts
local TYPE_NAMES = {
    Layer = "LAYER", Sprite = "SPRITE", Text = "LABEL", Rectangle = "RECTANGLE", Canvas = "CANVAS", Line = "LINE",
    Button = "BUTTON", Check = "CHECK", InputField = "INPUTFIELD", ComboField = "COMBO", List = "LIST",
    Slider = "SLIDER", Model = "MODEL", Panel = "PANEL", Grid = "GRID", GroupBox = "GROUP_BOX",
    RadioGroup = "RADIO_GROUP", Carousel = "CAROUSEL", PagedLayer = "PAGED_LAYER", PagedCarousel = "PAGED_CAROUSEL",
    RadialProgressOverlay = "RADIAL_PROGRESS_OVERLAY", CutsceneLayer = "CUTSCENE_LAYER", ModelGroup = "MODEL_GROUP",
}

-- read back the way the client answers
local reads = {
    x = Comp.x, y = Comp.y, width = Comp.width, height = Comp.height, visible = Comp.visible,
    visibleGlobal = Comp.visible,
    -- [docs] absolute position, a Vector2
    xyGlobal = function(c)
        local b = Comp.box(c)
        return { x = b.x, y = b.y }
    end,
    -- [docs] position in its parent, a Vector2
    xyLocal = function(c)
        local b = Comp.box(c)
        local p = c._parent and c._parent._props and Comp.box(c._parent) or { x = 0, y = 0 }
        return { x = b.x - p.x, y = b.y - p.y }
    end,
    -- [docs] nil above the top
    parent = function(c)
        if c._parent == fake.area then return nil end
        return c._parent
    end,
    -- [docs] nearest static above, else nil
    parentStatic = function(c)
        local p = c._parent
        while p ~= nil and not (p._props and p._props.categoryID == -1) do p = p._parent end
        return p
    end,
    position = function(c)
        local p = c._pos
        return { x = p.x, y = p.y, xParentPc = p.xp, yParentPc = p.yp, xSelfPc = p.xs, ySelfPc = p.ys }
    end,
    size = function(c)
        local s = c._size
        return { width = s.w, height = s.h, widthParentPc = s.wp, heightParentPc = s.hp }
    end,
    scrollX = function(c) return c._scrollX end,
    scrollY = function(c) return c._scrollY end,
    scrollWidth = function(c) return c._scrollW end,
    scrollHeight = function(c) return c._scrollH end,
    scrollable = function(c) return c._scrollH > Comp.height(c) end,
    isMouseOver = function() return false end,
    isClicked = function() return false end,
    numElements = function(c) return #c._ops end,
    type = function(c) return "ui.ComponentType." .. (TYPE_NAMES[c._kind] or c._kind) end,
    -- a new table of new entries each read
    entries = function(c)
        local out = {}
        for i, e in ipairs(c._props.entries or {}) do
            out[i] = { text = e.label, id = e.id, selected = e.selected == true, enabled = e.enabled ~= false,
                visible = e.visible ~= false }
        end
        return out
    end,
    selectedEntries = function(c)
        local out = {}
        for _, e in ipairs(c._props.entries or {}) do
            if e.selected then out[#out + 1] = { text = e.label, id = e.id, selected = true } end
        end
        return out
    end,
    numSelectedEntries = function(c)
        local n = 0
        for _, e in ipairs(c._props.entries or {}) do
            if e.selected then n = n + 1 end
        end
        return n
    end,
    selectedValues = function(c)
        local out = {}
        for _, e in ipairs(c._props.entries or {}) do
            if e.selected then out[#out + 1] = e.id end
        end
        return out
    end,
    numEntries = function(c) return #(c._props.entries or {}) end,
    maxSelected = function(c) return c._props.maxSelected or 1 end,
    selectedID = function(c) return c._props.selectedID or -1 end,
    hasSelection = function(c) return (c._props.selectedID or -1) ~= -1 end,
    selectedLabel = function(c)
        local e = entryOf(c, c._props.selectedID)
        return e and e.label or ""
    end,
}

-- [played] run 9: a hidden box reads empty
reads.content = function(c)
    if c._props.visibility == "ui.TextContentVisibilityMode.HIDDEN" then return "" end
    return c._props.content
end
reads.contentQuantity = function(c)
    if c._props.filterMode == "ui.InputFieldFilterMode.NUMERIC" then return tonumber(c._props.content) or 0 end
    return c._props.contentQuantity
end
-- [played] 12-20 dump: white unless set
reads.rgba = function(c)
    local p = c._props
    if type(p.rgba) == "number" then return p.rgba end
    local v = rawget(p, "colour")
    if type(v) == "table" then
        local function ch(x) return math.floor(math.max(0, math.min(1, tonumber(x) or 0)) * 255) end
        return (ch(rawget(v, "x")) << 24) | (ch(rawget(v, "y")) << 16) | (ch(rawget(v, "z")) << 8) | ch(rawget(v, "w"))
    end
    return 0xFFFFFFFF
end
-- [played] 12-20 dump: unset text reads TOPLEFT
reads.alignHorizontal = function(c) return c._props.alignHorizontal or (c._kind == "Text" and "ui.AlignMode.TOPLEFT" or nil) end
reads.alignVertical = function(c) return c._props.alignVertical or (c._kind == "Text" and "ui.AlignMode.TOPLEFT" or nil) end

-- a button's or check's label is its text
reads.label = function(c)
    if c._kind == "Button" or c._kind == "Check" then return c._props.text.content end
    return c._props.label
end

-- [played] run 9: what a control's fields take
local TYPES = {
    InputField = { content = "string" },
    Check = { value = "boolean", label = "string" },
    Button = { isToggled = "boolean", label = "string" },
}

-- true when the write is handled here
local function controlWrite(c, k, v)
    local want = TYPES[c._kind][k]
    if want ~= nil and type(v) ~= want then
        error(("stack index 3, expected %s, received %s"):format(want, v == nil and "nil" or type(v)), 3)
    end
    local p = c._props
    if c._kind == "InputField" and (k == "filterMode" or k == "maxLength") then
        error("sol: cannot write to a readonly property", 3)
    elseif k == "label" then
        p.text.content = v
    elseif k == "isToggled" then
        p.isToggled = p.canToggle and v
    elseif k == "buttonSize" then
        p.buttonSize = v % 256
    elseif k == "content" and c._kind == "InputField" then
        -- before Setup nothing fits
        if p.maxLength == 0 then return true end
        if p.filterMode == "ui.InputFieldFilterMode.NUMERIC" then
            v = v:match("^%d*")
            if v == "" then v = "0" end
        end
        p.content = v:sub(1, p.maxLength)
        -- heard a frame late, even unchanged
        fake.pending[#fake.pending + 1] = { c, 0, p.content, "ONCONTENTCHANGED" }
    else
        return false
    end
    return true
end

-- documented but absent in the client
local MISSING = { RadioGroup = { SetEntries = true } }

compMeta = {
    __index = function(c, k)
        -- cut down to its callbacks by luaKB
        if rawget(c, "_props") == nil then
            return nil
        end
        if reads[k] ~= nil then
            return reads[k](c)
        end
        local kind = rawget(c, "_kind")
        if MISSING[kind] ~= nil and MISSING[kind][k] then
            return nil
        end
        if methods[k] ~= nil then
            return methods[k]
        end
        if QUIET[k] then
            return function() end
        end
        local v = c._props[k]
        if v ~= nil then
            return v
        end
        if type(k) == "string" and k:match("Config$") then
            -- op, cursor and drag settings, kept not read
            local cfg = setmetatable({}, { __index = function() return function() end end })
            c._props[k] = cfg
            return cfg
        end
        if type(k) == "string" and k:match("^%u") then
            fake.unknown[c._kind .. ":" .. k] = true
            return function() end
        end
        -- unmodelled read-only field, flagged
        local ro = fake.READONLY and fake.READONLY[c._kind]
        if ro and ro[k] then
            fake.unknown[c._kind .. "." .. k .. " (read-only, not modelled)"] = true
        end
        return nil
    end,
    __newindex = function(c, k, v)
        fake.version = fake.version + 1
        if k == "position" then
            methods.SetPos(c, v.x, v.y, v.xParentPc, v.yParentPc, v.xSelfPc, v.ySelfPc)
        elseif k == "size" then
            methods.SetSize(c, v.width, v.height, v.widthParentPc, v.heightParentPc)
        elseif TYPES[c._kind] ~= nil and controlWrite(c, k, v) then
            return
        else
            -- one colour, two views
            if k == "colour" then c._props.rgba = nil elseif k == "rgba" then c._props.colour = nil end
            c._props[k] = v
        end
    end,
}

-- [played] fresh handles, none kept
local realOf = setmetatable({}, { __mode = "k" })
local handleMeta = {
    __index = function(h, k) return realOf[h][k] end,
    __newindex = function(h, k, v) realOf[h][k] = v end,
    __eq = function(a, b) return rawequal(realOf[a] or a, realOf[b] or b) end,
    __tostring = function(h) return "handle of " .. tostring(rawget(realOf[h], "_kind")) end,
}

--- New handle on a component
function fake.handle(c)
    if c == nil then
        return nil
    end
    local h = setmetatable({}, handleMeta)
    realOf[h] = c
    return h
end

--- Component behind a handle
function fake.unwrap(x)
    return realOf[x] or x
end

local KINDS = { "Layer", "Sprite", "Text", "Rectangle", "Canvas", "Line", "Button", "Check",
    "InputField", "ComboField", "List", "Slider", "Model", "Panel", "Grid", "GroupBox", "RadioGroup",
    "Carousel", "PagedLayer", "PagedCarousel", "RadialProgressOverlay", "CutsceneLayer", "ModelGroup" }

--- Install the globals, return the game area
---@param screenW integer? interface units, 1600 when left out
---@param screenH integer? 900 when left out
function fake.install(screenW, screenH)
    fake.unknown = {}
    fake.all = {}
    local area = new("Layer", nil)
    methods.SetSize(area, screenW or 1600, screenH or 900)
    fake.area = area

    local u = {}
    for _, kind in ipairs(KINDS) do
        u[kind] = { new = function(parent) return new(kind, parent) end }
    end
    -- new(other) copies, per ui.d.ts
    u.Pos = { new = function(x, y, xp, yp, xs, ys)
        if type(x) == "table" then
            x, y, xp, yp, xs, ys = x.x, x.y, x.xParentPc, x.yParentPc, x.xSelfPc, x.ySelfPc
        end
        return { x = x or 0, y = y or 0, xParentPc = xp or 0, yParentPc = yp or 0, xSelfPc = xs or 0, ySelfPc = ys or 0 }
    end }
    u.Size = { new = function(w, h, wp, hp)
        if type(w) == "table" then
            w, h, wp, hp = w.width, w.height, w.widthParentPc, w.heightParentPc
        end
        return { width = w or 0, height = h or 0, widthParentPc = wp or 0, heightParentPc = hp or 0 }
    end }
    u.Margin = { new = function(l, t, r, b)
        return { left = l or 0, top = t or l or 0, right = r or l or 0, bottom = b or l or 0 }
    end }
    u.TextDataConfig = { new = function() return {} end }
    u.SpriteDataConfig = { new = function() return {} end }
    u.Interfaces = {
        GetComponent = function() return area end,
        GetInterface = function() return nil end,
    }
    for _, name in ipairs({ "Hook", "ComponentType", "AlignMode", "AspectRatioMode", "SelectionChangeEvent",
        "InputFieldKeyHandlingMode", "InputFieldFilterMode", "InputFieldActionResult",
        "TextContentVisibilityMode", "ObjectQuantityDisplayMode", "DragRenderBehaviour" }) do
        u[name] = enum("ui." .. name)
    end
    _G.ui = setmetatable(u, { __index = function(t, k)
        local e = enum("ui." .. k)
        rawset(t, k, e)
        return e
    end })

    _G.config = _G.config or {}
    -- [played] pairs yields id, font
    local fontIds
    _G.config.Font = setmetatable({ FromID = fontObject }, {
        __index = function(_, name)
            local fid = fake.fontNames[name]
            if fid == nil then
                return nil
            end
            return fontObject(fid)
        end,
        __pairs = function()
            if fontIds == nil then
                fontIds = {}
                for _, fid in pairs(fake.fontNames) do
                    if fontObject(fid) ~= nil then fontIds[#fontIds + 1] = fid end
                end
                table.sort(fontIds)
            end
            local n = 0
            return function()
                n = n + 1
                local fid = fontIds[n]
                if fid == nil then return nil end
                return fid, fontObject(fid)
            end
        end,
    })
    return area
end

--- Fire a hook like a click would
function fake.fire(c, hook, ...)
    local list = c._hooks[hook]
    if list == nil then
        return nil
    end
    -- copied first, listeners may unsubscribe
    local copy = {}
    for i, l in ipairs(list) do
        copy[i] = l.fn
    end
    local last = nil
    for _, fn in ipairs(copy) do
        last = fn(c, ...)
        -- nil counts as true, per the docs
        if last == false then
            return false
        end
    end
    return last
end

fake.Comp = Comp
-- every method call counts as a change
for name, fn in pairs(methods) do
    methods[name] = function(...)
        fake.version = fake.version + 1
        return fn(...)
    end
end
-- for client.lua, which adds the lifecycle
fake.methods = methods
fake.new = new
fake.KINDS = KINDS
fake.reads = reads
-- userdata in game
fake.metas = { compMeta, handleMeta, fontMeta }

return fake
