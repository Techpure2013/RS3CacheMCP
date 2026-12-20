-- The plugin's window, written out for liveview.py while the sim runs.
-- RS3_SIM_LIVE=<dir>: frame.json goes there, control.json is read back for pace and pause.
local S = ...
local c, clientMod, stimulus, keptTotal = S.c, S.clientMod, S.stimulus, S.keptTotal
local fake, Comp = clientMod.fake, clientMod.fake.Comp
local jsonout = dofile(S.HERE .. "jsonout.lua")

local DIR = S.dir:gsub("\\", "/"):gsub("/?$", "/")
local EVERY = 0.15

local live = { phase = "load", event = nil, clicks = 0, action = nil, target = nil, log = {} }
local seq, lastWrite, pace, paused = 0, -1, 250, false

-- props the renderer draws
local DRAWN = { "content", "font", "rgba", "rgb", "alpha", "alignHorizontal", "alignVertical", "maxLines",
    "isShadowed", "sprite", "spriteID", "isTiling", "isFlippedHorizontally", "isFlippedVertical", "fill",
    "associatedObjectID", "associatedObjectQuantity", "associatedObjectQuantityMode", "lineSpacing",
    "emptyText", "emptyTextRGBA", "label", "outlineThickness", "stylesheetID", "isToggled" }

local function node(k, x, y, w, h)
    local n = { kind = k._kind, x = x, y = y, w = w, h = h, sx = k._scrollX, sy = k._scrollY,
        props = {}, kids = {}, ops = rawget(k, "_ops") }
    for _, key in ipairs(DRAWN) do
        local v = k._props[key]
        local t = type(v)
        if t == "number" or t == "string" or t == "boolean" then n.props[key] = v end
    end
    local colour = rawget(k._props, "colour")
    if type(colour) == "table" then n.props.colour = { colour.x, colour.y, colour.z, colour.w } end
    local sub = rawget(k._props, "text")
    if type(sub) == "table" then
        n.props.textFont, n.props.textRgba = rawget(sub, "font"), rawget(sub, "rgba")
        -- a button's label lives on .text
        local label = rawget(sub, "content")
        if type(label) == "string" and label ~= "" then n.props.label = label end
    end
    local entries = rawget(k._props, "entries")
    if type(entries) == "table" then
        n.entries = {}
        for i, e in ipairs(entries) do n.entries[i] = { id = e.id, label = e.label } end
        n.props.selectedID = rawget(k._props, "selectedID")
    end
    for _, ch in ipairs(k._children or {}) do
        if ch._props and not (ch._props.hidden or ch._destroyed) then
            local cx, cy, cw, chh = Comp.placed(ch, w, h)
            n.kids[#n.kids + 1] = node(ch, cx, cy, cw, chh)
        end
    end
    return n
end

-- plugin-made parts with nothing plugin-made above
local function roots()
    local out, hosts, seen = {}, {}, {}
    local function walk(comp, inPanel)
        for _, k in ipairs(comp._children or {}) do
            if k._props and not (seen[k] or k._destroyed or k._props.hidden) then
                seen[k] = true
                if rawget(k, "_creator") then
                    local b = Comp.box(k)
                    if b.w > 0 and b.h > 0 then
                        local n = node(k, b.x, b.y, b.w, b.h)
                        n.panel = inPanel or false
                        out[#out + 1] = n
                    end
                else
                    -- a sim-made host is a plugin panel
                    local host = c.made[k] ~= nil
                    if host then
                        local b = Comp.box(k)
                        hosts[#hosts + 1] = { x = b.x, y = b.y, w = b.w, h = b.h }
                    end
                    walk(k, inPanel or host)
                end
            end
        end
    end
    walk(c.screen)
    local ifaces = {}
    for iface in pairs(c.statics) do ifaces[#ifaces + 1] = iface end
    table.sort(ifaces)
    for _, iface in ipairs(ifaces) do
        local sids = {}
        for sid in pairs(c.statics[iface]) do sids[#sids + 1] = sid end
        table.sort(sids)
        for _, sid in ipairs(sids) do
            local s = c.statics[iface][sid]
            if Comp.visible(s) then walk(s) end
        end
    end
    return out, hosts
end

local function liveParts()
    local n = 0
    for _, p in pairs(c.parts) do n = n + p.live end
    return n
end

local function lastErrors()
    local out = {}
    for i = math.max(1, #c.errors - 5), #c.errors do
        out[#out + 1] = tostring(c.errors[i]):match("^[^\n]*"):sub(1, 240)
    end
    return out
end

local function write()
    seq = seq + 1
    local x, y = c.input.position()
    local rootList, hosts = roots()
    local frame = {
        seq = seq, plugin = S.name, phase = live.phase, event = live.event,
        simS = S.simMs() / 1000, heapMB = collectgarbage("count") / 1024, parts = liveParts(),
        kept = keptTotal(), clicks = live.clicks, errors = #c.errors, lastErrors = lastErrors(),
        cursor = { x = x, y = y }, target = live.target, action = live.action, log = live.log,
        pace = pace, paused = paused, roots = rootList, hosts = hosts,
    }
    local tmp = DIR .. "frame.tmp"
    local f = io.open(tmp, "w")
    if not f then return end
    f:write(jsonout.encode(frame))
    f:close()
    os.remove(DIR .. "frame.json")
    os.rename(tmp, DIR .. "frame.json")
    -- each frame's json is garbage
    if seq % 20 == 0 then collectgarbage() end
    lastWrite = os.clock()
end

-- pace and pause, set from the page
local function readControl()
    local f = io.open(DIR .. "control.json", "r")
    if not f then return end
    local s = f:read("a")
    f:close()
    pace = tonumber(s:match('"pace"%s*:%s*(%d+)')) or pace
    paused = s:match('"paused"%s*:%s*true') ~= nil
end

local function wait(secs)
    local stop = os.clock() + secs
    while os.clock() < stop do end
end

function live.tick()
    if os.clock() - lastWrite >= EVERY then write() end
end

-- first text at or below a part
local function textBelow(k, depth)
    local s = k._props and k._props.content
    if type(s) == "string" and s ~= "" then return s end
    if (depth or 0) > 4 then return nil end
    for _, ch in ipairs(k._children or {}) do
        local found = textBelow(ch, (depth or 0) + 1)
        if found then return found end
    end
end

-- mark the control, then hold or pause
function live.act(t, x, y)
    live.clicks = live.clicks + 1
    local b = Comp.box(t)
    local text = textBelow(t)
    live.target = { x = b.x, y = b.y, w = b.w, h = b.h }
    live.action = ("%s %s"):format(tostring(t._kind), text and ('"' .. text:gsub("<[^>]*>", ""):sub(1, 40) .. '"') or "")
    table.insert(live.log, 1, live.action)
    if #live.log > 14 then live.log[#live.log] = nil end
    readControl()
    write()
    wait(pace / 1000)
    while paused do
        wait(0.2)
        readControl()
        write()
    end
end

-- phase names as the sim marks their ends
local lap = S.fights.lap
S.fights.lap = function(label)
    live.phase = "after " .. label
    live.target = nil
    write()
    return lap(label)
end

stimulus.onAct = live.act
readControl()
return live
