-- Game events and clicks for plugin_sim, shaped by the API typings

local stimulus = {}

local function readFile(path)
    local f = io.open(path, "rb")
    if f == nil then return nil end
    local text = f:read("a")
    f:close()
    return text
end

local FILES = { "globals.lua", "game.lua", "ui.lua", "World.lua", "audio.lua" }

-- name and type of each ---@field
local function fieldsOf(body)
    local fields = {}
    for field, kind in body:gmatch("%-%-%-@field (%w+) (%b[]) ") do
        fields[#fields + 1] = { field, kind }
    end
    for field, kind in body:gmatch("%-%-%-@field (%w+) ([%w%.]+)") do
        fields[#fields + 1] = { field, kind }
    end
    return fields
end

--- Enum tables from the typings
function stimulus.enums(typings)
    local out = {}
    for _, file in ipairs(FILES) do
        local text = readFile(typings .. file) or ""
        for name, body in text:gmatch("%-%-%-@enum ([%w_%.]+)%s*\n[%w_%.]+ = (%b{})") do
            local chunk = load("return " .. body, name, "t", {})
            local ok, t = pcall(chunk or function() end)
            if ok and type(t) == "table" then out[name] = t end
        end
    end
    return out
end

--- Payload fields by event, from Event.lua
function stimulus.events(typings)
    local text = readFile(typings .. "Event.lua") or ""
    local out = {}
    for name, body in text:gmatch("%-%-%-@class Event%.(%w+)Payload\n(.-)\nEvent%.") do
        out[name] = fieldsOf(body)
    end
    -- EntityDraw's joined field, split
    if out.EntityDraw then
        local split = {}
        for _, f in ipairs(out.EntityDraw) do
            if f[1] == "npcEntityplayerEntityobjStackEntity" then
                split[#split + 1] = { "npcEntity", "NPCEntity" }
                split[#split + 1] = { "playerEntity", "PlayerEntity" }
                split[#split + 1] = { "objStackEntity", "ObjStackEntity" }
            else
                split[#split + 1] = f
            end
        end
        out.EntityDraw = split
    end
    -- no payload
    out.RegionUpdated, out.WorldUpdated = false, false
    return out
end

--- Fields and methods of each API class
function stimulus.classes(typings)
    local out = {}
    for _, file in ipairs(FILES) do
        local text = readFile(typings .. file) or ""
        for name, body in text:gmatch("%-%-%-@class ([%w_]+)\n(.-)[%w_]+ = {}") do
            local byName = {}
            for _, f in ipairs(fieldsOf(body)) do
                byName[f[1]] = f[2]
            end
            out[name] = { fields = byName, methods = {} }
        end
        for name, m in text:gmatch("\nfunction ([%w_]+)[:%.]([%w_]+)%(") do
            if out[name] then out[name].methods[m] = true end
        end
    end
    return out
end

-- enum values, stable order
local function enumValues(e)
    local vals = {}
    for _, v in pairs(e) do vals[#vals + 1] = v end
    table.sort(vals, function(a, b) return tostring(a) < tostring(b) end)
    return vals
end

-- a fight, a chat and a walk
local VERBS = { "Attack", "Talk to", "Walk here" }
local SUBJECTS = { "Goblin", "Hans", "" }

local function nth(list, i)
    return list[(i - 1) % #list + 1]
end

-- sender name, "" for game messages
local function senderOf(i)
    local rec = stimulus.replay and stimulus.replay.chat
    if rec and #rec > 0 then return "" end
    return (i - 1) % 3 == 1 and "Tester" or ""
end

local BY_FIELD = {
    verbText = function(i) return nth(VERBS, i) end,
    subjectText = function(i) return nth(SUBJECTS, i) end,
    fullText = function(i) return ((nth(VERBS, i) .. " " .. nth(SUBJECTS, i)):gsub(" $", "")) end,
    char = function(i) return 96 + i end,
    timestamp = function(i) return 1765300000 + i end,
    chatMessage = function(i)
        local rec = stimulus.replay and stimulus.replay.chat
        if rec and #rec > 0 then return nth(rec, i).msg end
        return nth({ "You receive 3 x Lobster.", "Tester: hi", "Your loot: 25,000 coins" }, i)
    end,
    chatType = function(i)
        local rec = stimulus.replay and stimulus.replay.chat
        if rec and #rec > 0 then return nth(rec, i).type end
    end,
    -- [docs] "" when no player sent it
    senderNameUnfiltered = function(i) return senderOf(i) end,
    senderNameFiltered = function(i) return senderOf(i) end,
    senderNameSimple = function(i) return senderOf(i) end,
}

-- typed objects nest this deep, stand-ins below
local DEPTH = 4

-- [played] payloads are userdata: fields read, pairs fails
local function noPairs()
    error("bad argument #1 to 'for iterator' (table expected, got userdata)", 2)
end

local value

--- An API class object, fields built lazily
function stimulus.object(kind, i, ctx, depth)
    local cls = ctx.classes[kind]
    local built = {}
    local obj = setmetatable({}, {
        __index = function(_, k)
            local fieldKind = cls.fields[k]
            if fieldKind then
                local v = built[k]
                if v == nil then
                    v = value(k, fieldKind, i, ctx, depth + 1)
                    built[k] = v
                end
                return v
            end
            if cls.methods[k] then
                return ctx.standIn(kind .. ":" .. k)
            end
            ctx.unknown(("%s.%s read, not in the typings"):format(kind, tostring(k)))
            return nil
        end,
        __newindex = built,
        __pairs = noPairs,
    })
    ctx.userdata(obj)
    return obj
end

-- one field's value, variant i
value = function(name, kind, i, ctx, depth)
    local given = BY_FIELD[name] and BY_FIELD[name](i)
    if given ~= nil then
        return given
    elseif kind == "integer" then
        return i
    elseif kind == "number" then
        return i + 0.5
    elseif kind == "boolean" then
        return i % 2 == 1
    elseif kind == "string" then
        return ctx.name
    elseif kind == "IntegerString" then
        -- [played] VarTransmit gave numbers
        return i
    elseif kind:sub(1, 1) == "[" then
        local inner = kind:match("^%[%s*([%w_%.]+)%s*%]$")
        if inner and ctx.classes[inner] and depth < DEPTH then
            return { stimulus.object(inner, 1, ctx, depth), stimulus.object(inner, 2, ctx, depth),
                stimulus.object(inner, 3, ctx, depth) }
        end
        return { 1, 2 }
    elseif ctx.enums[kind] then
        local vals = enumValues(ctx.enums[kind])
        return vals[(i - 1) % #vals + 1]
    elseif ctx.make[kind] then
        return ctx.make[kind](i)
    elseif ctx.classes[kind] and depth < DEPTH then
        return stimulus.object(kind, i, ctx, depth)
    end
    return ctx.standIn("payload." .. kind)
end

--- One event payload, world-filled
function stimulus.payload(fields, i, ctx, ev)
    if not fields then return nil end
    local p = {}
    local over = ctx.world and ev and ctx.world.event(ev, i) or {}
    for _, f in ipairs(fields) do
        local v = over[f[1]]
        if v == nil then
            v = value(f[1], f[2], i, ctx, 1)
        elseif ctx.world and rawequal(v, ctx.world.NIL) then
            v = nil
        end
        p[f[1]] = v
    end
    local payload = setmetatable({}, { __index = p, __newindex = p, __pairs = noPairs })
    ctx.userdata(payload)
    return payload
end

local CLICKY = { "ONCLICK", "ONMOUSEOVER", "ONBUTTONPRESSED", "ONSELECTIONCHANGED", "ONSCROLLWHEEL", "ONHOLD",
    "ONRELEASE", "ONMOUSELEAVE" }

--- Components with pointer listeners
function stimulus.targets(c)
    local hooks = {}
    for _, n in ipairs(CLICKY) do
        local h = c.ui.Hook[n]
        if h ~= nil then hooks[#hooks + 1] = h end
    end
    local out = {}
    stimulus.each(c, function(k)
        if k._destroyed or k._props.hidden then return false end
        for _, h in ipairs(hooks) do
            if k._hooks and k._hooks[h] and #k._hooks[h] > 0 then
                out[#out + 1] = k
                break
            end
        end
    end)
    return out
end

--- Walk screen and hosted interfaces
function stimulus.each(c, visit)
    local seen = {}
    local function walk(comp)
        for _, k in ipairs(comp._children or {}) do
            if not seen[k] then
                seen[k] = true
                if visit(k) ~= false then walk(k) end
            end
        end
    end
    walk(c.screen)
    local ifaces = {}
    for iface in pairs(c.statics) do ifaces[#ifaces + 1] = iface end
    table.sort(ifaces)
    for _, iface in ipairs(ifaces) do
        local comps = c.statics[iface]
        for _, s in pairs(comps) do
            if not seen[s] then
                seen[s] = true
                walk(s)
            end
        end
    end
end

--- Hover and click each target once
function stimulus.clickPass(c, step, cap)
    local clicks, missed = 0, 0
    for _, t in ipairs(stimulus.targets(c)) do
        if clicks >= cap then break end
        if not t._destroyed then
            local x, y = c:centre(t)
            local reached = false
            for _, k in ipairs(c.input.under(x, y)) do
                if k == t then reached = true break end
            end
            if reached then
                c.input.move(x, y)
                step(2)
                c.input.down()
                step(1)
                c.input.up()
                step(2)
                clicks = clicks + 1
            else
                missed = missed + 1
            end
        end
    end
    c.input.move(-1, -1)
    step(2)
    return clicks, missed
end

-- where a component sits, kept across rebuilds
local function signature(t)
    local parts = {}
    local k = t
    while k._parent ~= nil do
        local p, at = k._parent, 0
        for i, sib in ipairs(p._children or {}) do
            if sib == k then at = i break end
        end
        parts[#parts + 1] = tostring(rawget(k, "_kind")) .. at
        k = p
    end
    local text = t._props and t._props.content
    return table.concat(parts, "<") .. "|" .. (type(text) == "string" and text or "")
end

local function reachable(c, t)
    local x, y = c:centre(t)
    for _, k in ipairs(c.input.under(x, y)) do
        if k == t then return x, y end
    end
end

local function hooked(c, t, name)
    local h = c.ui.Hook[name]
    return h ~= nil and t._hooks ~= nil and t._hooks[h] ~= nil and #t._hooks[h] > 0
end

-- what goes into a focused field, cleared between
local TEXTS = { "rune", "1234", "Dragon bones", "x" }

local function typeInto(c, step)
    for _, text in ipairs(TEXTS) do
        for ch in text:gmatch(".") do
            c.input.key(ch:byte(), ch:byte())
        end
        step(1)
        for _ = 1, #text do c.input.key(8, nil) end
        step(1)
    end
end

-- every gesture the target listens for
local function actOn(c, t, x, y, step)
    c.input.move(x, y)
    if stimulus.onAct then stimulus.onAct(t, x, y) end
    step(2)
    if hooked(c, t, "ONSCROLLWHEEL") then
        for _, d in ipairs({ 1, -1, -3, 3 }) do
            c.input.wheel(d)
            step(1)
        end
    end
    if hooked(c, t, "ONHOLD") or hooked(c, t, "ONRELEASE") or t._kind == "Slider" then
        c.input.down()
        step(1)
        for _, d in ipairs({ { 24, 0 }, { -24, 0 }, { 0, 18 }, { 0, -18 }, { 60, 0 } }) do
            c.input.move(x + d[1], y + d[2])
            step(1)
        end
        c.input.move(x, y)
        c.input.up()
        step(2)
    end
    c.input.down()
    step(1)
    c.input.up()
    step(2)
    if c.input.focus ~= nil then typeInto(c, step) end
end

--- Every gesture, newest target first
-- signature minus places and text
local function shape(t)
    local parts = {}
    local k = t
    while k._parent ~= nil do
        parts[#parts + 1] = tostring(rawget(k, "_kind"))
        k = k._parent
    end
    return table.concat(parts, "<")
end

local function signatures(c)
    local out = {}
    for _, t in ipairs(stimulus.targets(c)) do out[signature(t)] = true end
    return out
end

-- step log, set by the caller
stimulus.log = nil
-- every control clicked in this run
stimulus.everClicked = {}

local function note(...)
    if stimulus.log then stimulus.log(...) end
end

-- text under a control
local function textBelow(t, depth)
    depth = depth or 0
    local s = t._props and t._props.content
    local out = type(s) == "string" and s or ""
    if depth < 3 then
        for _, ch in ipairs(t._children or {}) do out = out .. " " .. textBelow(ch, depth + 1) end
    end
    return out
end

-- the nearest parent that takes the wheel
local function scrollerOf(c, t)
    local p = t._parent
    while p ~= nil do
        if hooked(c, p, "ONSCROLLWHEEL") then return p end
        p = p._parent
    end
end

-- a point in the list where the wheel reaches it or one of its own parts
local function wheelPoint(c, scroller)
    local b = c.fake.Comp.box(scroller)
    for _, f in ipairs({ { 0.5, 0.5 }, { 0.25, 0.25 }, { 0.75, 0.25 }, { 0.25, 0.75 }, { 0.75, 0.75 }, { 0.95, 0.5 } }) do
        local x, y = math.floor(b.x + b.w * f[1]), math.floor(b.y + b.h * f[2])
        for _, k in ipairs(c.input.under(x, y)) do
            local p = k
            while p ~= nil and p ~= scroller do p = p._parent end
            if p == scroller and hooked(c, k, "ONSCROLLWHEEL") then return x, y end
        end
    end
end

-- wheel the list until t can be clicked; the list stays there
local function scrollInto(c, t, step)
    local scroller = scrollerOf(c, t)
    if scroller == nil then return nil end
    local sx, sy = wheelPoint(c, scroller)
    if sx == nil then return nil end
    c.input.move(sx, sy)
    step(1)
    local d, flips = 3, 0
    local _, ty = c:centre(t)
    local gap = math.abs(ty - sy)
    for _ = 1, 200 do
        local px, py = reachable(c, t)
        if px then return px, py end
        c.input.wheel(d)
        step(1)
        local _, ny = c:centre(t)
        local now = math.abs(ny - sy)
        if now == gap then return nil end
        if now > gap then
            flips = flips + 1
            if flips > 2 then return nil end
            d = -d
        end
        gap = now
    end
end

--- Every reachable control once, a kind at a time; openers clicked again to get back
function stimulus.explore(c, step, cap)
    local done, tried, clicks, missed = {}, {}, 0, 0
    local openers, isOpener, retries, exhausted = {}, {}, {}, {}
    local ever = stimulus.everClicked
    local function choose()
        local targets = stimulus.targets(c)
        -- the named control first
        if stimulus.first and not stimulus.firstDone then
            -- the named row, after pending layouts run and again after each scroll
            step(2)
            for _ = 1, 4 do
                local best, bestLen
                for _, t in ipairs(stimulus.targets(c)) do
                    local text = textBelow(t):lower()
                    if text:find(stimulus.first, 1, true) and (bestLen == nil or #text < bestLen) then
                        best, bestLen = t, #text
                    end
                end
                if best == nil then break end
                local px, py = reachable(c, best)
                if px then
                    stimulus.firstDone = true
                    local sig = signature(best)
                    note("first", sig, textBelow(best):sub(1, 60))
                    for _, k in ipairs(c.input.under(px, py)) do
                        if hooked(c, k, "ONCLICK") then note("  under", signature(k), textBelow(k):sub(1, 40)) end
                    end
                    return best, sig, px, py
                end
                if not scrollInto(c, best, step) then break end
            end
        end
        -- unclicked this run first
        for pass = 1, 3 do
            for i = #targets, 1, -1 do
                local t = targets[i]
                local sig = signature(t)
                if not done[sig] and (pass == 3 or (not ever[sig] and (pass == 2 or not tried[shape(t)]))) then
                    local px, py = reachable(c, t)
                    if not px then
                        px, py = scrollInto(c, t, step)
                        if px then note("scrolled to", sig) end
                    end
                    if px then
                        if stimulus.log then
                            local at = "-"
                            for _, list in pairs(t._hooks or {}) do
                                local l = list[1]
                                if l and type(l.fn) == "function" then
                                    local info = debug.getinfo(l.fn, "S")
                                    at = info.short_src:match("[^/\\]+$") .. ":" .. info.linedefined
                                    break
                                end
                            end
                            note("pick", sig, #targets, at)
                        end
                        return t, sig, px, py
                    end
                    if stimulus.log then
                        local x, y = c:centre(t)
                        local under = c.input.under(x, y)
                        local p, chain = t, {}
                        while p ~= nil do
                            chain[#chain + 1] = tostring(rawget(p, "_kind")) .. (p._props and p._props.hidden and "(hidden)" or "")
                            p = p._parent
                        end
                        note("unreachable", sig, x, y, #under, under[1] and signature(under[1]) or "-",
                            table.concat(chain, "<"))
                        -- the parent that cuts it off
                        local q = t._parent
                        while q ~= nil and q._parent ~= nil do
                            local b = c.fake.Comp.box(q)
                            if not (x >= b.x and y >= b.y and x < b.x + b.w and y < b.y + b.h) then
                                note("  clipped by", signature(q), ("%d,%d %dx%d"):format(b.x, b.y, b.w, b.h),
                                    scrollerOf(c, t) and "has a scroller" or "no scroller")
                                break
                            end
                            q = q._parent
                        end
                        local top = under[1]
                        while top and top._parent and top._parent._parent do top = top._parent end
                        if top then
                            local n, hooked, texts = 0, 0, {}
                            local function walk(k)
                                for _, ch in ipairs(k._children or {}) do
                                    n = n + 1
                                    if ch._hooks and next(ch._hooks) then hooked = hooked + 1 end
                                    local s = ch._props and ch._props.content
                                    if type(s) == "string" and s ~= "" and #texts < 6 then texts[#texts + 1] = s:sub(1, 40) end
                                    walk(ch)
                                end
                            end
                            walk(top)
                            local b = c:centre(top)
                            note("  covered by", signature(top), n .. " below", hooked .. " hooked",
                                "clickthrough " .. tostring(top._props and top._props.clickthrough), b,
                                table.concat(texts, " | "))
                        end
                    end
                    done[sig] = true
                    missed = missed + 1
                end
            end
        end
        note("nothing left", #targets)
    end
    -- anything on screen not yet acted on
    local function fresh()
        for _, t in ipairs(stimulus.targets(c)) do
            if not done[signature(t)] and reachable(c, t) then return true end
        end
        return false
    end
    -- openers again until nothing new
    local function reopen()
        for _, sig in ipairs(openers) do
            if not exhausted[sig] and (retries[sig] or 0) < 200 then
                for _, t in ipairs(stimulus.targets(c)) do
                    if signature(t) == sig then
                        local px, py = reachable(c, t)
                        if px then
                            retries[sig] = (retries[sig] or 0) + 1
                            note("reopen", sig, retries[sig])
                            actOn(c, t, px, py, step)
                            clicks = clicks + 1
                            if not fresh() then exhausted[sig] = true end
                            return true
                        end
                    end
                end
            end
        end
        return false
    end
    while clicks < cap and not (stimulus.late and stimulus.late()) do
        local t, sig, px, py = choose()
        if t == nil then
            if not reopen() then break end
        else
            local before = signatures(c)
            done[sig], tried[shape(t)], ever[sig] = true, true, true
            local mark = stimulus.beforeAct and stimulus.beforeAct()
            actOn(c, t, px, py, step)
            clicks = clicks + 1
            if stimulus.afterAct then stimulus.afterAct(mark, sig) end
            local after, added, removed = signatures(c), 0, 0
            for s in pairs(after) do
                if not before[s] then added = added + 1 end
            end
            for s in pairs(before) do
                if not after[s] then removed = removed + 1 end
            end
            note("after", added, removed)
            -- opened something, or a toggle still there to click back
            if not isOpener[sig] and (added > 0 or (removed > 0 and after[sig])) then
                isOpener[sig] = true
                openers[#openers + 1] = sig
            end
        end
    end
    note("end", clicks, #openers)
    c.input.move(-1, -1)
    step(2)
    return clicks, missed, #openers
end

--- Live components under the screen
function stimulus.live(c)
    local n = 0
    stimulus.each(c, function(k)
        if k._destroyed then return false end
        n = n + 1
    end)
    return n
end

return stimulus
