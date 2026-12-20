-- Mouse and keys, delivered as the client does
--
-- Measured 2026-09-25 with qd uiprobe's click lab. Each tick, in order:
--   leaves: ONMOUSELEAVE for what the mouse left, ONRELEASE for a pressed one it left
--   on the release tick, ONRELEASE for every pressed one still under the mouse
--   then per component under the mouse, in paint order:
--     ONCLICK, ONCLICKREPEAT, ONHOLD on the press tick; ONCLICKREPEAT, ONHOLD while held
--     (only ONHOLD on one entered while held), ONMOUSEOVER on entering, ONSCROLLWHEEL,
--     ONMOUSEREPEAT, then the native reactions
-- Under the mouse means top to bottom until one with clickthrough false, which blocks
-- everything below it, its parents included, even with no listeners of its own. Parents
-- clip input as they clip drawing (lab 3).
-- Native reactions, labs 2 and 3: Button (0, 1) and Check (new, old) ONBUTTONPRESSED on the
-- press; Carousel arrows and RadioGroup entries select on the press; List entries and a
-- Slider's value change on the release, the slider only when released on it; each fires
-- ONSELECTIONCHANGED (old, 0) then (new, 1), the slider (value, 1).
-- dragConfig.draggedComponent set: the component takes hover only, no press, hold or
-- release, and nothing moves; ONDRAG and ONDRAGCOMPLETE never fire. Drag by hand instead.
-- Not modelled: ONRELEASE leaking past a blocker, a Button firing again while held, the
-- RadioGroup entry that took no clicks (lab 3, Goblin). Unmeasured: whether a slider
-- released at its unchanged value reports; the model says no.

local input = {}

local fake, Comp
local mx, my = -1, -1
local held, pressEdge, releaseEdge = false, false, false
local wheel = nil
local keys = {}
local hovered, pressed = {}, {}
input.focus = nil

local function hook(name)
    return ui.Hook[name]
end

local function fire(c, name, ...)
    return fake.fire(c, hook(name), ...)
end

local function inside(b, x, y)
    return x >= b.x and y >= b.y and x < b.x + b.w and y < b.y + b.h
end

-- per tick: paint order, boxes, clips
local order, boxes, clips = {}, {}, {}

local function intersect(a, b)
    local x, y = math.max(a.x, b.x), math.max(a.y, b.y)
    return { x = x, y = y, w = math.min(a.x + a.w, b.x + b.w) - x, h = math.min(a.y + a.h, b.y + b.h) - y }
end

-- layouts done and their seconds, for the phase lines
input.layouts, input.layoutSecs = 0, 0

-- fake.version at the last layout; nil after a frame starts
local laidOut = nil

-- one walk, parents before children, again only after a change
local function layout()
    if laidOut ~= nil and laidOut == fake.version then return order end
    input.layouts = input.layouts + 1
    local t0 = os.clock()
    order, boxes, clips = {}, {}, {}
    local function walk(c, box, clip)
        for _, k in ipairs(c._children) do
            if not (k._props.hidden or k._destroyed) then
                local x, y, w, h = Comp.placed(k, box.w, box.h)
                local b = { x = box.x - c._scrollX + x, y = box.y - c._scrollY + y, w = w, h = h }
                -- parents clip input as they clip drawing
                local cl = intersect(clip, b)
                order[#order + 1] = k
                boxes[k], clips[k] = b, cl
                walk(k, b, cl)
            end
        end
    end
    local root = Comp.box(fake.area)
    walk(fake.area, root, root)
    input.layoutSecs = input.layoutSecs + os.clock() - t0
    laidOut = fake.version
    return order
end

local function painted()
    return order
end

local function hit(c, x, y)
    local cl = clips[c]
    return cl ~= nil and inside(cl, x, y)
end

-- what the mouse reaches, in paint order
local function reached(x, y)
    local all = order
    local top = {}
    for i = #all, 1, -1 do
        local c = all[i]
        if hit(c, x, y) then
            top[#top + 1] = c
            if c._props.clickthrough == false then
                break
            end
        end
    end
    local out = {}
    for i = #top, 1, -1 do
        out[#out + 1] = top[i]
    end
    return out
end

-- live, a component may move mid tick
local function localOf(c)
    local b = Comp.box(c)
    return mx - b.x, my - b.y
end

function input.attach(f)
    fake, Comp = f, f.Comp
    mx, my = -1, -1
    held, pressEdge, releaseEdge, wheel = false, false, false, nil
    keys, hovered, pressed = {}, {}, {}
    input.focus = nil
end

function input.move(x, y)
    mx, my = x, y
end

function input.position()
    return mx, my
end

function input.down()
    held, pressEdge = true, true
end

function input.up()
    held, releaseEdge = false, true
end

function input.wheel(delta)
    wheel = delta
end

function input.key(code, char)
    keys[#keys + 1] = { code = code, char = char }
end

local function entryIndex(c, entryId)
    for i, e in ipairs(c._props.entries or {}) do
        if e.id == entryId then
            return i
        end
    end
    return nil
end

-- moves the selection, firing old then new
local function select(c, entry)
    local old = c._props.selectedID
    if entry == nil or entry.id == old then
        return
    end
    if old ~= nil then
        fire(c, "ONSELECTIONCHANGED", old, 0)
    end
    c._props.selectedID = entry.id
    fire(c, "ONSELECTIONCHANGED", entry.id, 1)
end

-- entry at a row, sizes from screenshots
local function rowEntry(c, y, top, step)
    local entries = c._props.entries or {}
    return entries[math.floor((y - top) / step) + 1]
end

local function dragging(c)
    local cfg = rawget(c._props, "dragConfig")
    return cfg ~= nil and rawget(cfg, "draggedComponent") ~= nil
end

-- a release on a native component
local function settle(c, x, y)
    if c._kind == "List" then
        select(c, rowEntry(c, y, 6, c._props.entryHeight or 20))
    elseif c._kind == "Slider" and c._props.maxValue ~= nil then
        local lo, hi = c._props.minValue or 0, c._props.maxValue
        local w = Comp.width(c)
        local v = lo + math.floor((x - 8) / math.max(1, w - 16) * (hi - lo) + 0.5)
        v = math.max(lo, math.min(hi, v))
        if v ~= c._props.value then
            c._props.value = v
            fire(c, "ONSELECTIONCHANGED", v, 1)
        end
    end
end

-- a click on a native component
local function react(c)
    local x, y = localOf(c)
    if c._kind == "Carousel" then
        local entries = c._props.entries or {}
        local at = entryIndex(c, c._props.selectedID) or 1
        if x < 40 then
            select(c, entries[at - 1])
        elseif x > Comp.width(c) - 40 then
            select(c, entries[at + 1])
        end
        return
    elseif c._kind == "RadioGroup" then
        select(c, rowEntry(c, y, 11, 22))
        return
    end
    if c._kind == "Button" then
        fire(c, "ONBUTTONPRESSED", 0, 1)
    elseif c._kind == "Check" then
        local old = c._props.value == true and 1 or 0
        c._props.value = old == 0
        fire(c, "ONBUTTONPRESSED", 1 - old, old)
    elseif c._kind == "InputField" then
        input.focus = c
    end
end

local function typeKeys()
    for _, k in ipairs(keys) do
        local f = input.focus
        if f ~= nil then
            if k.char ~= nil and k.char >= 32 then
                f._props.content = (f._props.content or "") .. utf8.char(k.char)
                fire(f, "ONCONTENTCHANGED", 0, f._props.content)
            elseif k.code == 8 and (f._props.content or "") ~= "" then
                -- [inferred] backspace drops the last character
                local text = f._props.content
                f._props.content = text:sub(1, (utf8.offset(text, -1) or #text + 1) - 1)
                fire(f, "ONCONTENTCHANGED", 0, f._props.content)
            end
        else
            for _, c in ipairs(layout()) do
                if c._hooks[hook("ONKEY")] ~= nil then
                    fire(c, "ONKEY", k.code, k.char)
                end
            end
        end
    end
    keys = {}
end

--- One client tick of input
function input.tick()
    laidOut = nil
    -- selection events a plugin asked for, a frame late
    local pending = fake.pending
    if pending and #pending > 0 then
        fake.pending = {}
        for _, ev in ipairs(pending) do
            if not ev[1]._destroyed then fire(ev[1], ev[4] or "ONSELECTIONCHANGED", ev[2], ev[3]) end
        end
    end
    -- idle mouse: no layout
    if mx < 0 and my < 0 and not held and not pressEdge and not releaseEdge and wheel == nil
        and next(hovered) == nil and next(pressed) == nil and next(keys) == nil then
        return
    end
    layout()
    local now = reached(mx, my)
    local here = {}
    for _, c in ipairs(now) do
        here[c] = true
    end
    -- leaves and releases in paint order
    for _, c in ipairs(painted()) do
        if hovered[c] and not here[c] then
            fire(c, "ONMOUSELEAVE", localOf(c))
        end
        if held and pressed[c] and not here[c] then
            fire(c, "ONRELEASE", localOf(c))
            pressed[c] = nil
        end
    end
    if releaseEdge then
        for _, c in ipairs(now) do
            if pressed[c] then
                local x, y = localOf(c)
                fire(c, "ONRELEASE", x, y)
                settle(c, x, y)
            end
        end
    end
    local clicked = {}
    for _, c in ipairs(now) do
        local x, y = localOf(c)
        -- a native drag takes hover only
        local grabs = not dragging(c)
        if grabs and pressEdge then
            fire(c, "ONCLICK", x, y)
            fire(c, "ONCLICKREPEAT", x, y)
            fire(c, "ONHOLD", x, y)
            pressed[c] = true
            clicked[#clicked + 1] = c
        elseif grabs and held then
            if pressed[c] then
                fire(c, "ONCLICKREPEAT", x, y)
            end
            fire(c, "ONHOLD", x, y)
        end
        if not hovered[c] then
            fire(c, "ONMOUSEOVER", x, y)
        end
        if wheel ~= nil then
            fire(c, "ONSCROLLWHEEL", wheel)
        end
        fire(c, "ONMOUSEREPEAT", x, y)
    end
    local focusBefore = input.focus
    for _, c in ipairs(clicked) do
        react(c)
    end
    -- a click elsewhere takes focus away
    if pressEdge and focusBefore ~= nil and not here[focusBefore] then
        if input.focus == focusBefore then
            input.focus = nil
        end
        fire(focusBefore, "ONCONTENTCHANGED", 4, focusBefore._props.content or "")
    end
    if releaseEdge then
        pressed = {}
    end
    hovered = here
    pressEdge, releaseEdge, wheel = false, false, nil
    typeKeys()
end

--- What the mouse is over, top first
function input.under(x, y)
    layout()
    local out = reached(x, y)
    local top = {}
    for i = #out, 1, -1 do
        top[#top + 1] = out[i]
    end
    return top
end

return input
