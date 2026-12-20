-- kills on a timeline, the boss round, inventory activity and the source vocabulary
local S = ...
local HERE, clientMod, world, profile, dir, fire, config, game, me, HELD, varValues, SERVER_TICKS, fights, setVar, tick_live =
    S.HERE, S.clientMod, S.world, S.profile, S.dir, S.fire, S.config, S.game, S.me, S.HELD, S.varValues, S.SERVER_TICKS, S.fights, S.setVar, S.tick_live

-- [played] a kill, in the game's order
do
local SERVER = SERVER_TICKS
local queued = 0
local function payloadOf(fields)
    local p = setmetatable({}, { __index = fields, __newindex = fields })
    clientMod.USERDATA[p] = true
    return p
end
local function later(dt, fn)
    queued = queued + 1
    fights.queue[#fights.queue + 1] = { at = tick_live() + dt, n = queued, fn = fn }
end
local function varEvent(domain, name, old, new)
    local api = game.var[domain]
    local h = type(api) == "table" and api[name]
    if not h then return end
    local row = rawget(h, "__row")
    if domain == "VarPlayer" then setVar(row.id, new) else varValues[domain][row.id] = new end
    fire("VarTransmit", payloadOf({ var = h, oldValue = old, newValue = new }))
end
local function xpEvent(skillName, gain)
    local s = game.SkillType[skillName]
    if s == nil then return end
    local old = profile.xp[s] or 0
    profile.xp[s] = old + gain
    local lv = profile.levels[s] or 1
    fire("SkillTransmit", payloadOf({ skill = s, oldXP = old, newXP = old + gain, oldGameplayLevel = lv,
        newGameplayLevel = lv }))
end
local kills = 0
-- enc: a boss entry, or nil
fights.start = function(enc)
    local npc = enc and world.spawnMonster(enc.name) or world.fightable(kills + 1)
    if npc == nil then return end
    kills = kills + 1
    fights.kills = kills
    local uid = rawget(npc, "uid")
    local bossVar = enc and enc.bossVar
    if bossVar then
        later(0, function() varEvent("VarPlayer", "BOSS_INSTANCE_CURRENT_BOSS", 0, bossVar) end)
    end
    later(0, function() fire("MiniMenuEntrySelected", payloadOf({ entry = world.attackEntry(npc) })) end)
    later(SERVER, function()
        varEvent("VarPlayer", "NPCTARGET", -1, uid)
        varEvent("VarPlayer", "COMBATV2_CHANNEL_TARGET_NPC_UID", 0, uid)
        varEvent("VarClient", "COMBATV2_TARGET_SIDE_PANEL_HEALTH", 0, 100)
        varEvent("VarPlayer", "COMBATV2_PLAYER_IS_IN_COMBAT", 0, 1)
    end)
    local hp = 100
    for k, left in ipairs({ 70, 40, 15 }) do
        local from = hp
        later(SERVER * (1 + 4 * k), function()
            varEvent("VarClient", "COMBATV2_TARGET_SIDE_PANEL_HEALTH", from, left)
            xpEvent("ATTACK", 40)
            xpEvent("HITPOINTS", 13)
        end)
        hp = left
    end
    local death = SERVER * 17
    later(death, function()
        varEvent("VarClient", "COMBATV2_TARGET_SIDE_PANEL_HEALTH", hp, 0)
        varEvent("VarPlayer", "NPCTARGET", uid, -1)
        xpEvent("ATTACK", 40)
        xpEvent("HITPOINTS", 13)
    end)
    -- [inferred] combat flag lingers after the kill
    later(death + SERVER * 10, function() varEvent("VarPlayer", "COMBATV2_PLAYER_IS_IN_COMBAT", 1, 0) end)
    later(death + SERVER, function()
        for _, stack in ipairs(world.killLoot(npc)) do
            fire("ObjStackEntityAdded", payloadOf({ objStackEntity = stack, objType = rawget(stack, "_objType"),
                count = rawget(stack, "_count"), isOwner = true, entityType = game.EntityType.OBJSTACK }))
        end
    end)
    later(death + SERVER * 4, function()
        world.remove("NPCEntity", npc)
        fire("NPCEntityRemoved", payloadOf({ npcEntity = npc, entityType = game.EntityType.NPC }))
        if bossVar then varEvent("VarPlayer", "BOSS_INSTANCE_CURRENT_BOSS", bossVar, 0) end
    end)
end

-- each boss once, one fight at a time
fights.round = function(steps)
    local ok, list = pcall(dofile, HERE .. "../../data/sim-encounters/bosses.lua")
    local every = fights.every
    fights.every = 0
    local done = 0
    for _, enc in ipairs((ok and list or {})) do
        local before = kills
        fights.start(enc)
        if kills > before then
            done = done + 1
            for _ = 1, 4000 do
                if #fights.queue == 0 then break end
                steps(1)
            end
        end
    end
    fights.start()
    for _ = 1, 4000 do
        if #fights.queue == 0 then break end
        steps(1)
    end
    fights.every = every
    return done
end

-- everyday inventory changes [inferred]
fights.activity = function(steps)
    local BANK, PACK, WORN, POUCH = 95, 93, 94, 623
    HELD[BANK] = HELD[BANK] or { size = 1920, items = {} }
    local function freeSlot(inv)
        for i = 1, HELD[inv].size do
            if HELD[inv].items[i] == nil then return i end
        end
    end
    local function slotOf(inv, objId)
        for i, it in pairs(HELD[inv].items) do
            if it[1] == objId then return i end
        end
    end
    local done = 0
    local function updated(inv, slots)
        fire("InventoryUpdated", payloadOf({ inv = config.Inv.FromID(inv), slotsUpdated = slots }))
        done = done + 1
        steps(60)
    end
    -- loot on the ground picked up
    for _, stack in ipairs(world.alive("ObjStackEntity")) do
        local slots = {}
        for i = 1, rawget(stack, "stackSize") or 1 do
            local e = stack:GetEntry(i)
            local at = e and (slotOf(PACK, e.configID) or freeSlot(PACK))
            if at then
                local had = HELD[PACK].items[at]
                HELD[PACK].items[at] = { e.configID, (had and had[2] or 0) + (e.count or 1) }
                slots[#slots + 1] = at
            end
        end
        updated(PACK, slots)
        world.remove("ObjStackEntity", stack)
        fire("ObjStackEntityRemoved", payloadOf({ objStackEntity = stack, entityType = game.EntityType.OBJSTACK }))
    end
    -- a food eaten
    local food = slotOf(PACK, 379)
    if food then
        local it = HELD[PACK].items[food]
        HELD[PACK].items[food] = it[2] > 1 and { it[1], it[2] - 1 } or nil
        updated(PACK, { food })
    end
    -- a potion drunk to the vial
    local pot = freeSlot(PACK)
    if pot then
        for _, id in ipairs({ 2436, 145, 147, 149, 229 }) do
            HELD[PACK].items[pot] = { id, 1 }
            updated(PACK, { pot })
        end
    end
    -- coins spent, then picked up
    local pouch = HELD[POUCH].items[1]
    if pouch then
        HELD[POUCH].items[1] = { pouch[1], math.max(0, pouch[2] - 500) }
        updated(POUCH, { 1 })
    end
    local coinSlot = slotOf(PACK, 995) or freeSlot(PACK)
    if coinSlot then
        local had = HELD[PACK].items[coinSlot]
        HELD[PACK].items[coinSlot] = { 995, (had and had[2] or 0) + 1000 }
        updated(PACK, { coinSlot })
    end
    -- a weapon worn, then taken off
    local weapon = slotOf(PACK, 1277)
    if weapon then
        HELD[WORN].items[4] = HELD[PACK].items[weapon]
        HELD[PACK].items[weapon] = nil
        updated(PACK, { weapon })
        updated(WORN, { 4 })
        HELD[PACK].items[weapon] = HELD[WORN].items[4]
        HELD[WORN].items[4] = nil
        updated(WORN, { 4 })
        updated(PACK, { weapon })
    end
    -- runes banked
    local runes = slotOf(PACK, 554)
    local bankSlot = freeSlot(BANK)
    if runes and bankSlot then
        HELD[BANK].items[bankSlot] = HELD[PACK].items[runes]
        HELD[PACK].items[runes] = nil
        updated(PACK, { runes })
        updated(BANK, { bankSlot })
    end
    -- an item dropped where the player stands
    local drop = slotOf(PACK, 229)
    if drop then
        local it = HELD[PACK].items[drop]
        HELD[PACK].items[drop] = nil
        updated(PACK, { drop })
        local entry = { config = config.Obj.FromID(it[1]), configID = it[1], count = it[2] }
        local stack = world.stackAt({ entry }, me.coordGrid, "dropped")
        fire("ObjStackEntityAdded", payloadOf({ objStackEntity = stack, objType = entry.config, count = entry.count,
            isOwner = true, entityType = game.EntityType.OBJSTACK }))
        steps(60)
    end
    return done
end

-- source vocabulary, each once, reach mode
fights.vocab = function(steps)
    local function isVar(s)
        if game.var.VarPlayer[s] then return "VarPlayer" end
        if game.var.VarClient[s] then return "VarClient" end
        return nil
    end
    local v = dofile(HERE .. "vocab.lua").scan(dir, isVar)
    local GAME_TYPES = { game.ChatType.GENERAL, game.ChatType.SPAM }
    for i, msg in ipairs(v.chat) do
        fire("ChatMessage", payloadOf({ chatMessage = msg, chatType = GAME_TYPES[i % 2 + 1],
            senderNameUnfiltered = "", senderNameFiltered = "", senderNameSimple = "", timestamp = 1765300000 + i }))
        if i % 25 == 0 then steps(1) end
    end
    for _, var in ipairs(v.vars) do
        local old = 0
        for _, new in ipairs({ 1, 2, 5, 100, 0, -1 }) do
            varEvent(var.domain, var.name, old, new)
            old = new
        end
        varEvent(var.domain, var.name, old, 0)
        steps(1)
        -- source values, on then off
        for _, value in ipairs(var.values or {}) do
            varEvent(var.domain, var.name, 0, value)
            steps(3)
            varEvent(var.domain, var.name, value, 0)
            steps(1)
        end
    end
    for _, k in ipairs(v.keys) do
        local key = game.GameKey[k]
        if key ~= nil then
            fire("KeyDown", payloadOf({ gameKey = key, isRepeat = false, modifiers = 0, timestamp = 0 }))
            steps(1)
            fire("KeyUp", payloadOf({ gameKey = key, isRepeat = false, modifiers = 0, timestamp = 0 }))
        end
    end
    return #v.chat + #v.vars + #v.keys
end
end
