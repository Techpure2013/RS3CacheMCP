-- The world as the client reports it: entities, events, menus, camera
-- Steps wait for you to do something, with a prompt in the console.
-- Every entity is read in the frame it was found: handles dangle.

local world = { name = "world" }

local SPOTS = 3
local MOVED = 30
local NEAR = 10
local MOST = { npc = 60, loc = 80, stack = 30 }
local UG = { [10818] = true, [10819] = true }
local TILE = 512
local KEEP = 3
local LINE = 280

function world.clear() end

-- a field, or "?" when reading it throws
local function get(fn)
    local ok, v = pcall(fn)
    if not ok then return "?" end
    return v
end

local function tile(c)
    if c == nil or c == "?" then return tostring(c) end
    return ("%d,%d,%d"):format(c.x, c.z, c.level)
end

local function vec(v)
    if v == nil or v == "?" then return tostring(v) end
    return ("%.0f,%.0f,%.0f"):format(v.x, v.y, v.z)
end

local function cut(s) return #s > LINE and s:sub(1, LINE) .. "..." or s end

-- seconds of waiting, prompting every 15
local function waitFor(t, seconds, ready, prompt)
    local left, nag = seconds * 1000, 0
    while left > 0 do
        if ready() then return true end
        if nag <= 0 then
            t.print(("%s (%d s left)"):format(prompt, left // 1000))
            nag = 15000
        end
        local ms = coroutine.yield() or 16
        left, nag = left - ms, nag - ms
    end
    return false
end

--
-- entities
--

local function npcLine(n)
    return cut(("%s | cfg %s parent %s multi %s | uid %s | %s | pos %s | face %s>%s | route %s end %s | box %s..%s | %s"):format(
        get(function() return n.displayName end), get(function() return n.configID end),
        get(function() return n.parentConfigID end), tostring(get(function() return n.isMultiNPC end)),
        get(function() return n.uid end), tile(get(function() return n.coordGrid end)),
        vec(get(function() return n.position end)), get(function() return n.facing end),
        get(function() return n.facingTarget end), get(function() return #n.route end),
        tile(get(function() return n.routeEnd end)), vec(get(function() return n.aabb.minimum end)),
        vec(get(function() return n.aabb.maximum end)), get(function() return n.config.configName end)))
end

local function locLine(l)
    return cut(("%s | cfg %s parent %s multi %s | %s | pos %s | %sx%s rot %s shape %s | hidden %s roof %s | anim %s | %s"):format(
        get(function() return l.displayName end), get(function() return l.configID end),
        get(function() return l.parentConfigID end), tostring(get(function() return l.isMultiLoc end)),
        tile(get(function() return l.coordGrid end)), vec(get(function() return l.position end)),
        get(function() return l.width end), get(function() return l.length end),
        get(function() return l.rotationType end), get(function() return l.shapeType end),
        tostring(get(function() return l.isHidden end)), tostring(get(function() return l.isRoofRemoved end)),
        tostring(get(function() return l.currentAnimation and l.currentAnimation.id end)),
        get(function() return l.config.configName end)))
end

local function stackLine(s)
    local items = {}
    local size = get(function() return s.stackSize end)
    for i = 1, math.min(tonumber(size) or 0, 5) do
        items[i] = get(function()
            local e = s:GetEntry(i)
            return ("%d x%d %s"):format(e.configID, e.count, e.config.name)
        end)
    end
    return cut(("%s | pos %s | %s entries: %s"):format(tile(get(function() return s.coordGrid end)),
        vec(get(function() return s.position end)), tostring(size), table.concat(items, "; ")))
end

local function snapshot(t, spot)
    local me = Player.GetEntity()
    local here = me.coordGrid
    local npcs, locs, stacks = NPCList.All(), LocList.ByDistance(here, NEAR, true), ObjStackList.All()
    t.say("record", "world", ("spot %d"):format(spot), ("me %s pos %s face %s; npcs %d, locs within %d %d, all locs %d, stacks %d"):format(
        tile(here), vec(me.position), get(function() return me.facing end), #npcs, NEAR, #locs, #LocList.All(), #stacks))
    for i = 1, math.min(#npcs, MOST.npc) do t.say("record", "npc", "spot " .. spot, npcLine(npcs[i])) end
    for i = 1, math.min(#locs, MOST.loc) do t.say("record", "loc", "spot " .. spot, locLine(locs[i])) end
    for i = 1, math.min(#stacks, MOST.stack) do t.say("record", "stack", "spot " .. spot, stackLine(stacks[i])) end
    return here.x, here.z
end

local function far(x, z)
    return function()
        local c = Player.GetEntity().coordGrid
        return math.abs(c.x - x) + math.abs(c.z - z) >= MOVED
    end
end

local function entities(t)
    local x, z = snapshot(t, 1)
    for spot = 2, SPOTS do
        local moved = waitFor(t, 180, far(x, z),
            ("entities: go somewhere new for spot %d of %d, %d+ tiles away, ideally with npcs and items on the ground"):format(spot, SPOTS, MOVED))
        if not moved then
            t.say("record", "world", "spot " .. spot, "skipped, no move in 180 s")
            return
        end
        waitFor(t, 3, function() return false end, "entities: settling")
        x, z = snapshot(t, spot)
    end
end

--
-- events
--

local function entry(e)
    local kind = get(function() return e.actionEntryType end)
    -- other players' names stay out of the save
    local subject = kind == MiniMenuEntryType.PLAYER and "<player>" or get(function() return e.subjectText end)
    return ("%s/%s type %s action %s op %s at %s,%s map %s"):format(get(function() return e.verbText end),
        subject, kind,
        get(function() return e.actionType end), get(function() return e.opIndex end),
        get(function() return e.coordGridX end), get(function() return e.coordGridZ end),
        tostring(get(function() return e.fromMiniMap end)))
end

local function menu(m)
    local list = {}
    local n = get(function() return m.entryCount end)
    for i, e in ipairs(get(function() return m.entries end) or {}) do list[i] = i .. " " .. entry(e) end
    return n, list
end

local function var(p)
    local v = p.var
    return ("%s %s %s base %s mask %s: %s > %s"):format(get(function() return v.id end),
        get(function() return v.configName end), tostring(get(function() return v.isVarBit end)),
        get(function() return v.baseVar and v.baseVar.id end), get(function() return v.varBitMask end),
        tostring(p.oldValue), tostring(p.newValue))
end

-- each payload as text, read now
local DESCRIBE = {
    ChatMessage = function(p)
        return ("type %s, %d chars, sender %s"):format(get(function() return p.chatType end), #p.chatMessage,
            p.senderNameSimple ~= "" and "named" or "none")
    end,
    GameStateChanged = function(p) return ("%s > %s"):format(tostring(p.oldState), tostring(p.newState)) end,
    InventoryAdded = function(p) return "inv " .. tostring(get(function() return p.inv.id end)) end,
    InventoryRemoved = function(p) return "inv " .. tostring(get(function() return p.inv.id end)) end,
    InventoryUpdated = function(p)
        return ("inv %s slots %s"):format(tostring(get(function() return p.inv.id end)),
            table.concat(get(function() return p.slotsUpdated end) or {}, ","))
    end,
    KeyDown = false, KeyUp = false, KeyTyped = false,
    LocAdded = function(p)
        return ("cfg %s %s shape %s rot %s"):format(get(function() return p.config.id end), tile(p.coordGrid),
            tostring(p.shapeType), tostring(p.rotationType))
    end,
    LocAnimation = function(p)
        return ("anim %s delay %s %s"):format(tostring(get(function() return p.animation and p.animation.id end)),
            tostring(p.animationDelay), tile(p.coordGrid))
    end,
    LocCustomised = function(p) return ("cfg %s %s"):format(get(function() return p.config.id end), tile(p.coordGrid)) end,
    LocRemoved = function(p) return ("%s shape %s rot %s"):format(tile(p.coordGrid), tostring(p.shapeType), tostring(p.rotationType)) end,
    MiniMenuOpened = function(p)
        local n, list = menu(p.miniMenu)
        return ("%s entries: %s"):format(tostring(n), table.concat(list, " ; ")), list
    end,
    MiniMenuReady = function(p) return tostring((menu(p.miniMenu))) .. " entries" end,
    MiniMenuClosed = function(p) return tostring((menu(p.miniMenu))) .. " entries" end,
    MiniMenuEntryAdded = function(p) return entry(p.entry) end,
    MiniMenuEntrySelected = function(p) return entry(p.entry) end,
    NPCEntityAdded = function(p) return npcLine(p.npcEntity) end,
    NPCEntityRemoved = function(p)
        return ("%s uid %s %s"):format(get(function() return p.npcEntity.displayName end),
            get(function() return p.npcEntity.uid end), tile(get(function() return p.npcEntity.coordGrid end)))
    end,
    ObjStackEntityAdded = function(p)
        return ("obj %s x%s owner %s %s"):format(get(function() return p.objType.id end), p.count,
            tostring(p.isOwner), tile(get(function() return p.objStackEntity.coordGrid end)))
    end,
    ObjStackEntityChanged = function(p)
        return ("obj %s %s > %s owner %s"):format(get(function() return p.objType.id end), p.oldCount, p.newCount,
            tostring(p.isOwner))
    end,
    ObjStackEntityRemoved = function(p)
        return ("obj %s x%s owner %s"):format(get(function() return p.objType.id end), p.count, tostring(p.isOwner))
    end,
    PlayerEntityAdded = false, PlayerEntityRemoved = false,
    RegionCreated = function(p)
        return ("corner %s %dx%d squares %d..%d, %d..%d"):format(tile(p.regionGridCorner), p.regionGridWidth,
            p.regionGridLength, p.mapSquareMinX, p.mapSquareMaxX, p.mapSquareMinZ, p.mapSquareMaxZ)
    end,
    RegionUpdated = false,
    WorldCreated = function(p)
        return ("squares %d..%d, %d..%d"):format(p.mapSquareMinX, p.mapSquareMaxX, p.mapSquareMinZ, p.mapSquareMaxZ)
    end,
    WorldUpdated = false,
    RunEnergyTransmit = function(p) return ("%s > %s"):format(p.oldRunEnergy, p.newRunEnergy) end,
    RunWeightTransmit = function(p) return ("%s > %s"):format(p.oldRunWeight, p.newRunWeight) end,
    SkillTransmit = function(p)
        return ("skill %s level %s > %s xp %s > %s"):format(tostring(p.skill), p.oldGameplayLevel,
            p.newGameplayLevel, p.oldXP, p.newXP)
    end,
    VarTransmit = var,
    WindowFocusChanged = function(p) return tostring(p.hasFocus) end,
    WindowSizeChanged = function(p) return ("%dx%d > %dx%d"):format(p.oldWidth, p.oldHeight, p.newWidth, p.newHeight) end,
    GrandExchangeOfferUpdated = function(p) return "slot " .. tostring(p.slot) end,
    OptionalDependencyChanged = function(p) return p.pluginIdentifier .. " " .. tostring(p.enabled) end,
    OptionalPermissionChanged = function(p) return p.permissionName .. " " .. tostring(p.enabled) end,
}

local heard

local function hear(name, describe)
    return function(p)
        local now = heard.tick
        heard.count[name] = (heard.count[name] or 0) + 1
        if #heard.order < 400 then heard.order[#heard.order + 1] = ("%s@%d"):format(name, now) end
        if not describe then return end
        local ok, text, extra = pcall(describe, p)
        text = ok and text or "unreadable: " .. tostring(text)
        local list = heard.seen[name] or {}
        heard.seen[name] = list
        if #list < 50 then list[#list + 1] = { tick = now, text = text, extra = extra } end
        if name == "VarTransmit" and #heard.vars < 2000 then heard.vars[#heard.vars + 1] = { tick = now, text = text,
            base = get(function() return p.var.baseVar and p.var.baseVar.id end), id = get(function() return p.var.id end) } end
    end
end

local SUBSCRIBED = {}

-- a clean slate for the next phase
local function fresh()
    heard.count, heard.order, heard.seen, heard.vars, heard.server = {}, {}, {}, {}, 0
end

local function listen(t)
    heard = { tick = 0 }
    fresh()
    Event.Logic.Subscribe("apicheck:world", function(p) heard.tick = p.logicTick end)
    Event.ServerLogic.Subscribe("apicheck:world", function() heard.server = heard.server + 1 end)
    local missing = {}
    for name, describe in pairs(DESCRIBE) do
        if Event[name] then
            Event[name].Subscribe("apicheck:world", hear(name, describe))
            SUBSCRIBED[#SUBSCRIBED + 1] = name
        else
            missing[#missing + 1] = name
        end
    end
    t.say("record", "events", "not on this client", table.concat(missing, ", "))
end

local function deafen()
    Event.Logic.Unsubscribe("apicheck:world")
    Event.ServerLogic.Unsubscribe("apicheck:world")
    for i = #SUBSCRIBED, 1, -1 do
        Event[SUBSCRIBED[i]].Unsubscribe("apicheck:world")
        SUBSCRIBED[i] = nil
    end
end

-- counts, order, and the first few of each
local function report(t, phase)
    local counts = {}
    for name, n in pairs(heard.count) do counts[#counts + 1] = name .. " " .. n end
    table.sort(counts)
    t.say("record", "events", phase, cut(table.concat(counts, ", ") .. "; server ticks " .. heard.server))
    t.say("record", "events", phase .. ": order", cut(table.concat(heard.order, " ")))
    for name, list in pairs(heard.seen) do
        for i = 1, math.min(#list, KEEP) do
            t.say("record", "events", phase .. ": " .. name, ("@%d %s"):format(list[i].tick, cut(list[i].text)))
        end
    end
end

-- first menu with this entry type
local function opened(kind)
    return function()
        for _, m in ipairs(heard.seen.MiniMenuOpened or {}) do
            if m.text:find(" type " .. kind .. " ", 1, true) then return m end
        end
    end
end

local function heardSince(name)
    return function() return (heard.count[name] or 0) > 0 end
end

local function ugSince()
    return function()
        for i = 1, #heard.vars do
            if UG[heard.vars[i].base] or UG[heard.vars[i].id] then return true end
        end
    end
end

local function menuEntries(t, phase, found)
    if not found then return end
    for _, line in ipairs(found.extra or {}) do t.say("record", "menu", phase, cut(line)) end
end

local function teleported()
    local c = Player.GetEntity().coordGrid
    local x, z = c.x, c.z
    return function()
        local now = Player.GetEntity().coordGrid
        return math.abs(now.x - x) + math.abs(now.z - z) > 60
    end
end

local function phases()
    local E = MiniMenuEntryType
    return {
        { "right-click an NPC", 120, function() return opened(E.NPC) end, menuEntries },
        { "right-click a door, tree or other object", 120, function() return opened(E.LOC) end, menuEntries },
        { "drop an item, then right-click it on the ground", 120, function() return opened(E.OBJ) end, menuEntries },
        { "move an item in your backpack", 90, function() return heardSince("InventoryUpdated") end },
        { "type a line in chat", 60, function() return heardSince("ChatMessage") end },
        { "Unwelcome Guests: change a stage now if you can, else wait", 120, ugSince },
        { "teleport somewhere, a lodestone will do", 120, teleported },
    }
end

-- same tick, same base var
local function sameTick(t)
    local groups, kept = {}, 0
    for _, v in ipairs(heard.vars) do
        if UG[v.base] or UG[v.id] then t.say("record", "var", "unwelcome guests", ("@%d %s"):format(v.tick, v.text)) end
        if v.base ~= nil and v.base ~= "?" then
            local key = v.tick .. ":" .. v.base
            groups[key] = groups[key] or {}
            table.insert(groups[key], v.text)
        end
    end
    for key, list in pairs(groups) do
        if #list > 1 and kept < 30 then
            kept = kept + 1
            t.say("record", "var", "same tick, same base " .. key, cut(table.concat(list, " ; ")))
        end
    end
end

local function phase(t, p)
    fresh()
    local ready = p[3]()
    local got = waitFor(t, p[2], ready, "events: " .. p[1])
    -- a second for what follows it
    waitFor(t, 1, function() return false end, "events: logging")
    t.say("record", "events", p[1], got and "done" or "not seen in time")
    if p[4] then p[4](t, p[1], got and ready()) end
    report(t, p[1])
    sameTick(t)
end

local function events(t)
    listen(t)
    local ok, err = pcall(function()
        for _, p in ipairs(phases()) do phase(t, p) end
    end)
    deafen()
    if not ok then error(err, 0) end
end

--
-- camera and screen positions
--

local function screen(v)
    if v == nil then return "off" end
    return ("%.0f,%.0f"):format(v.x, v.y)
end

local OFFSETS = { { 0, 0 }, { 5, 0 }, { 0, 5 }, { -5, 0 }, { 0, -5 }, { 10, 10 } }

local function view(t, what)
    local me = Player.GetEntity()
    local pos, c = me.position, me.coordGrid
    local area = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
    local at = area.xyGlobal
    t.say("record", "camera", what, ("camera %s focus %s area %dx%d at %.0f,%.0f; me %s pos %s"):format(
        vec(Camera.GetPosition()), vec(Camera.GetFocusPosition()), area.width, area.height, at.x, at.y,
        tile(c), vec(pos)))
    local spots = {}
    for i, o in ipairs(OFFSETS) do
        local fine = CoordFine.new(c.level, pos.x + o[1] * TILE, pos.y, pos.z + o[2] * TILE)
        spots[i] = ("%d,%d=%s"):format(o[1], o[2], screen(ScreenConvert.CoordFineToScreen(fine, 0)))
    end
    local mine = ScreenConvert.Vector3ToScreen(pos)
    local back = mine and ScreenConvert.ScreenToCoordGrid(mine.x, mine.y, c.level)
    t.say("record", "screen", what, ("tile %s; %s; player %s back to %s; up 200 %s"):format(
        screen(ScreenConvert.CoordGridToScreen(c, 0)), table.concat(spots, " "), screen(mine), tile(back),
        screen(ScreenConvert.CoordGridToScreen(c, 200))))
end

-- camera moved, then still for a second
local function cameraMoved()
    local was = Camera.GetPosition()
    local x, y, z = was.x, was.y, was.z
    return function()
        local now = Camera.GetPosition()
        return math.abs(now.x - x) + math.abs(now.y - y) + math.abs(now.z - z) > 300
    end
end

local function camera(t)
    view(t, "as it is")
    for _, what in ipairs({ "turn the camera a quarter turn", "zoom all the way out", "tilt to look straight down",
        "zoom right in" }) do
        local got = waitFor(t, 90, cameraMoved(), "camera: " .. what)
        if got then
            waitFor(t, 1.5, function() return false end, "camera: hold still")
            view(t, what)
        else
            t.say("record", "camera", what, "not seen in time")
        end
    end
end

function world.steps(t)
    return {
        { name = "world: entities at 3 spots", run = function() entities(t) end },
        { name = "world: events, menus and vars", run = function() events(t) end },
        { name = "world: camera and screen positions", run = function() camera(t) end },
    }, {}
end

return world
