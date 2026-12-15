-- Layout faults in a panel drawn on uifake.
--
-- clipped   single line text wider than its box, or a word wider than a wrapping box
-- cut       wrapped text taller than its box
-- outside   a component past its parent's edge, or off the screen
-- overlap   text over text, sprites or fields
-- clash     two clickable things partly over each other
-- covered   a clickable thing under a later one
-- covers    text drawn over the middle of an item icon

local check = {}

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local fake = dofile(HERE .. "uifake.lua")
check.fake = fake

local Comp = fake.Comp

check.box = Comp.box

-- per run: every box, one walk
local cached = nil

local function fill(c, b)
    for _, k in ipairs(c._children) do
        local x, y, w, h = Comp.placed(k, b.w, b.h)
        local kb = { x = b.x - c._scrollX + x, y = b.y - c._scrollY + y, w = w, h = h }
        cached[k] = kb
        fill(k, kb)
    end
end

local function box(c)
    return (cached and cached[c]) or Comp.box(c)
end

local function short(s, n)
    s = tostring(s or ""):gsub("<[^>]*>", ""):gsub("%s+", " ")
    if #s > n then
        return s:sub(1, n - 3) .. "..."
    end
    return s
end

-- a readable name for a component
local function label(c)
    local p = c._props
    if c._kind == "Text" and p.content ~= "" then
        return 'Text "' .. short(p.content, 30) .. '"'
    end
    if c._kind == "Sprite" and p.associatedObjectID ~= nil then
        return "Sprite obj " .. tostring(p.associatedObjectID)
    end
    if c._kind == "Sprite" and p.sprite ~= nil then
        return "Sprite " .. short(p.sprite, 24)
    end
    -- a layer goes by its label
    for _, k in ipairs(c._children) do
        if k._kind == "Text" and k._props.content ~= "" then
            return c._kind .. ' "' .. short(k._props.content, 30) .. '"'
        end
    end
    return c._kind
end

-- the path down to a component
local function where(c)
    local parts = {}
    local k = c
    while k ~= nil and k._parent ~= nil do
        table.insert(parts, 1, label(k))
        k = k._parent
    end
    local out = table.concat(parts, " > ")
    if #parts > 4 then
        out = "... > " .. table.concat({ parts[#parts - 2], parts[#parts - 1], parts[#parts] }, " > ")
    end
    return out
end
check.where = where

local function lineHeight(c)
    local sp = c._props.lineSpacing
    if type(sp) == "number" and sp > 0 then
        return sp
    end
    local f = fake.font(c._props.font)
    return f and f.baseline or 18
end

local function within(a, b)
    return a.x >= b.x and a.y >= b.y and a.x + a.w <= b.x + b.w and a.y + a.h <= b.y + b.h
end

local function crosses(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

-- the central 40% of a box
local function middle(b)
    return { x = b.x + b.w * 0.3, y = b.y + b.h * 0.3, w = b.w * 0.4, h = b.h * 0.4 }
end

-- where a text's letters actually sit
local function inked(c, b)
    local w = 0
    for part in (c._props.content .. "<br>"):gmatch("(.-)<br>") do
        w = math.max(w, fake.lineWidth(c._props.font, part) or 0)
    end
    w = math.min(w, b.w)
    local x = b.x
    local align = tostring(c._props.alignHorizontal or "")
    if align:find("CENTRE", 1, true) then
        x = b.x + math.floor((b.w - w) / 2)
    elseif align:find("RIGHT", 1, true) then
        x = b.x + b.w - w
    end
    local lines = math.max(1, fake.lineCount(c._props.font, c._props.content, math.max(1, b.w)))
    local h = math.min(b.h, lines * lineHeight(c))
    local y = b.y
    local valign = tostring(c._props.alignVertical or "")
    if valign:find("CENTRE", 1, true) then
        y = b.y + math.floor((b.h - h) / 2)
    elseif valign:find("BOTTOM", 1, true) then
        y = b.y + b.h - h
    end
    return { x = x, y = y, w = w, h = h }
end

-- Museo 15 (18 a line) draws whole in drop-log's 16px rows, Full view capture
local SINGLE_LINE_SLACK = 2

-- lab 4: stylesheetID changed nothing on these
local IGNORES_STYLE = { Rectangle = true, Text = true, Layer = true }

-- native fields that draw their own face
local CONTROLS = { ComboField = true, InputField = true }

local function textFaults(c, b, out)
    local p = c._props
    if p.font == nil then
        -- lab 4: drawn as nothing
        out[#out + 1] = { rule = "unseen", at = where(c), detail = "no font, the client draws no text" }
        return
    end
    if fake.font(p.font) == nil then
        return
    end
    local maxLines = p.maxLines or 0
    local longest = 0
    for part in (p.content .. "<br>"):gmatch("(.-)<br>") do
        longest = math.max(longest, fake.lineWidth(p.font, part))
    end
    if maxLines == 1 then
        if longest > b.w then
            out[#out + 1] = { rule = "clipped", at = where(c),
                detail = ("needs %d wide, has %d"):format(longest, math.floor(b.w)) }
        end
        return
    end
    for word in p.content:gsub("<br>", " "):gmatch("%S+") do
        local w = fake.lineWidth(p.font, word)
        if w > b.w then
            out[#out + 1] = { rule = "clipped", at = where(c),
                detail = ('"%s" needs %d wide, has %d'):format(short(word, 20), w, math.floor(b.w)) }
            return
        end
    end
    local lines = fake.lineCount(p.font, p.content, math.max(1, b.w))
    if maxLines > 1 then
        lines = math.min(lines, maxLines)
    end
    local need = lines * lineHeight(c)
    -- one line needs its letters, not the gap under them
    if lines == 1 then
        need = need - SINGLE_LINE_SLACK
    end
    if need > b.h then
        out[#out + 1] = { rule = "cut", at = where(c),
            detail = ("%d lines need %d tall, has %d"):format(lines, need, math.floor(b.h)) }
    end
end

local function canvasFaults(c, b, out, marks)
    for _, op in ipairs(c._ops) do
        if op.op == "text" and op.font ~= nil and fake.font(op.font) ~= nil then
            local w = fake.lineWidth(op.font, op.text)
            local room = (op.w or b.w - op.x)
            if op.x < 0 or w > room then
                out[#out + 1] = { rule = "clipped", at = where(c) .. ' text "' .. short(op.text, 30) .. '"',
                    detail = ("needs %d wide, has %d"):format(w, math.floor(room)) }
            end
            marks[#marks + 1] = { kind = "text", c = c, name = 'canvas text "' .. short(op.text, 30) .. '"',
                box = { x = b.x + op.x, y = b.y + op.y, w = w, h = fake.font(op.font).baseline or 18 } }
        end
    end
end

local function outsideFaults(c, b, out, screen)
    local p = c._parent
    if b.w <= 0 or b.h <= 0 then
        return
    end
    if p == nil or p == fake.area then
        if not within(b, screen) then
            out[#out + 1] = { rule = "outside", at = where(c), detail = "off the screen" }
        end
        return
    end
    local pb = box(p)
    pb.x, pb.y = pb.x + p._scrollX, pb.y + p._scrollY
    local room = { x = pb.x, y = pb.y, w = math.max(pb.w, p._scrollW), h = math.max(pb.h, p._scrollH) }
    if not within({ x = b.x + p._scrollX, y = b.y + p._scrollY, w = b.w, h = b.h }, room) then
        out[#out + 1] = { rule = "outside", at = where(c),
            detail = ("%dx%d at %d,%d in a %dx%d parent"):format(math.floor(b.w), math.floor(b.h),
                math.floor(b.x - pb.x), math.floor(b.y - pb.y), math.floor(room.w), math.floor(room.h)) }
    end
end

-- whether c sits somewhere under outer
local function inside(c, outer)
    local k = c._parent
    while k ~= nil do
        if k == outer then
            return true
        end
        k = k._parent
    end
    return false
end

-- visible parents only
local function walk(c, fn)
    for _, k in ipairs(c._children) do
        if not (k._props.hidden or k._destroyed) then
            fn(k)
            walk(k, fn)
        end
    end
end

local run

--- Every fault under root
---@return table[] findings {rule, at, detail}
function check.run(root)
    root = root or fake.area
    if not Comp.visible(root) then
        return {}
    end
    local screen = Comp.box(fake.area)
    cached = { [fake.area] = screen }
    fill(fake.area, screen)
    local ok, found = pcall(run, root)
    cached = nil
    if not ok then
        error(found, 0)
    end
    return found
end

run = function(root)
    local out, marks = {}, {}
    local screen = box(fake.area)
    walk(root, function(c)
        local b = box(c)
        outsideFaults(c, b, out, screen)
        if IGNORES_STYLE[c._kind] and rawget(c._props, "stylesheetID") ~= nil then
            out[#out + 1] = { rule = "unstyled", at = where(c),
                detail = "the client ignores a style on a " .. c._kind .. ", set rgba and font" }
        end
        if c._kind == "Text" and c._props.content ~= "" then
            textFaults(c, b, out)
            if c._props.font ~= nil then
                marks[#marks + 1] = { kind = "text", c = c, name = where(c), box = inked(c, b) }
            end
        elseif c._kind == "Canvas" then
            canvasFaults(c, b, out, marks)
        elseif c._kind == "Sprite" and (c._props.sprite ~= nil or c._props.associatedObjectID ~= nil) then
            marks[#marks + 1] = { kind = "sprite", c = c, name = where(c), box = b }
        elseif CONTROLS[c._kind] then
            marks[#marks + 1] = { kind = "control", c = c, name = where(c), box = b }
        end
    end)
    -- clickable things partly over each other
    local clicks = {}
    walk(root, function(c)
        if c._hooks[ui.Hook.ONCLICK] ~= nil and c._props.clickthrough ~= true then
            clicks[#clicks + 1] = { c = c, box = box(c) }
        end
    end)
    for i = 1, #clicks do
        for j = i + 1, #clicks do
            local a, m = clicks[i], clicks[j]
            local related = inside(a.c, m.c) or inside(m.c, a.c)
            if not related and crosses(a.box, m.box) and within(a.box, m.box) then
                out[#out + 1] = { rule = "covered", at = where(a.c), detail = "under " .. where(m.c) }
            elseif crosses(a.box, m.box) and not within(a.box, m.box) and not within(m.box, a.box) then
                out[#out + 1] = { rule = "clash", at = where(a.c),
                    detail = ("%d px over %s"):format(math.floor(math.min(a.box.x + a.box.w, m.box.x + m.box.w)
                        - math.max(a.box.x, m.box.x)), where(m.c)) }
            end
        end
    end
    -- later marks paint on top
    for i = 1, #marks do
        local a = marks[i]
        for j = i + 1, #marks do
            local m = marks[j]
            if a.kind == "text" and a.c ~= m.c and crosses(a.box, m.box) then
                out[#out + 1] = { rule = "overlap", at = a.name, detail = "under " .. m.name }
            end
            -- text drawn over a field's face
            if a.kind == "control" and m.kind == "text" and not inside(m.c, a.c) and crosses(a.box, m.box) then
                out[#out + 1] = { rule = "overlap", at = m.name, detail = "over " .. a.name }
            end
            if a.kind == "sprite" and a.c._props.associatedObjectID ~= nil and m.kind == "text"
                and crosses(middle(a.box), m.box) then
                out[#out + 1] = { rule = "covers", at = m.name, detail = "over " .. a.name }
            end
        end
    end
    return out
end

--- Findings as lines for a test log
function check.report(findings)
    local lines = {}
    for _, f in ipairs(findings) do
        lines[#lines + 1] = ("%-8s %s: %s"):format(f.rule, f.at, f.detail)
    end
    return table.concat(lines, "\n")
end

return check
