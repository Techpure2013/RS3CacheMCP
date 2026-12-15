-- The sim's world around the player: NPCs from real drop tables, the loot they drop,
-- other players and locs. Event payloads and the entity lists read the same entities.
--
-- local world = dofile(LAYOUT .. "simworld.lua").new(opts)
-- world.event(ev, i) payload fields for an entity event, world.list(kind), world.filter(kind, set)

local simworld = {}

-- common locs, ids from the beta cache
local LOCS = { { id = 678, name = "Tree" }, { id = 1281, name = "Oak" }, { id = 139, name = "Willow" },
    { id = 782, name = "Bank booth" }, { id = 3, name = "Door" }, { id = 2728, name = "Range" },
    { id = 2966, name = "Furnace" }, { id = 409, name = "Altar" }, { id = 45, name = "Staircase" },
    { id = 4483, name = "Bank chest" } }

local KIND_OF_EVENT = {
    NPCEntityAdded = "NPCEntity", NPCEntityRemoved = "NPCEntity",
    PlayerEntityAdded = "PlayerEntity", PlayerEntityRemoved = "PlayerEntity",
    ObjStackEntityAdded = "ObjStackEntity", ObjStackEntityRemoved = "ObjStackEntity",
    ObjStackEntityChanged = "ObjStackEntity", LocAdded = "LocEntity", LocRemoved = "LocEntity",
}
local FIELD_OF_KIND = { NPCEntity = "npcEntity", PlayerEntity = "playerEntity", ObjStackEntity = "objStackEntity" }
local TYPE_OF_KIND = { NPCEntity = "NPC", PlayerEntity = "PLAYER", ObjStackEntity = "OBJSTACK", LocEntity = "LOC" }

-- monsters with drops and a known NPC
local function monsters(o)
    local out = {}
    local dir = o.dropsDir:gsub("/", "\\")
    local list = io.popen('dir /b "' .. dir .. '*.lua" 2>nul')
    for file in list:lines() do
        local ok, data = pcall(o.drops.load, o.dropsDir .. file)
        if ok and data then
            local version = o.drops.version(data)
            local npcs = data.versions[version] and data.versions[version].npcs or {}
            local okRolls, groups = pcall(o.drops.rolls, data, version, "wiki")
            local npc = npcs[1] and o.config.NPC.FromID(npcs[1])
            if npc and okRolls then
                out[#out + 1] = { name = data.name, npc = npcs[1], groups = groups }
            end
        end
    end
    list:close()
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- * matches anything, case ignored [inferred]
local function nameMatch(pattern, name)
    local p = "^" .. tostring(pattern):lower():gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*") .. "$"
    return tostring(name or ""):lower():match(p) ~= nil
end

-- tiles apart, the larger axis [inferred]
local function within(a, b, range, sameLevel)
    if sameLevel ~= false and a.level ~= b.level then return false end
    return math.max(math.abs(a.x - b.x), math.abs(a.z - b.z)) <= (range or 0)
end

function simworld.new(o)
    -- a payload field that must stay nil
    local world = { monsters = monsters(o), NIL = {} }
    local live = { NPCEntity = {}, PlayerEntity = {}, ObjStackEntity = {}, LocEntity = {} }
    local byVariant = { NPCEntity = {}, PlayerEntity = {}, ObjStackEntity = {}, LocEntity = {} }
    local uid = 1000

    local function near(i)
        local c = o.center
        return o.grid(c.level, c.x + (i * 7) % 11 - 5, c.z + (i * 5) % 11 - 5)
    end

    -- a menu entry's other *Data read nil [inferred]
    local ENTRY_DATA = { npcData = true, locData = true, objData = true, componentData = true, playerData = true }
    local function entity(kind, i, fields, methods)
        local fallback
        local e = setmetatable(fields, {
            __index = function(_, k)
                if methods and methods[k] then return methods[k] end
                if kind == "MiniMenuEntry" and ENTRY_DATA[k] then return nil end
                fallback = fallback or o.typed(kind, i)
                return fallback[k]
            end,
        })
        o.mark(e)
        return e
    end

    local function monster(i)
        return world.monsters[(i - 1) % #world.monsters + 1]
    end

    local makers = {}
    function makers.NPCEntity(i)
        local m = monster(i)
        local cfg = o.config.NPC.FromID(m.npc)
        local at = near(i)
        uid = uid + 1
        return entity("NPCEntity", i, {
            uid = uid, configID = m.npc, config = cfg, displayName = cfg and cfg.name or m.name,
            coordGrid = at, position = o.vec3(at.x * 512 + 256, 0, at.z * 512 + 256), isValid = true,
            facing = 0, facingTarget = 0, isMultiNPC = false, parentConfig = cfg, parentConfigID = m.npc,
            _monster = m,
        })
    end

    local function stackOf(entries, at, name)
        uid = uid + 1
        local stack = entity("ObjStackEntity", 1, {
            uid = uid, coordGrid = at, position = o.vec3(at.x * 512 + 256, 0, at.z * 512 + 256), isValid = true,
            stackSize = #entries, _objType = entries[1].config, _count = entries[1].count, _monster = name,
        }, {
            GetEntry = function(_, index) return entries[index] end,
            HasObj = function(_, t)
                for _, e in ipairs(entries) do if t ~= nil and e.configID == t.id then return true end end
                return false
            end,
            HasObjID = function(_, id)
                for _, e in ipairs(entries) do if e.configID == id then return true end end
                return false
            end,
        })
        live.ObjStackEntity[#live.ObjStackEntity + 1] = stack
        return stack
    end

    -- [played] loot on the NPC tile; piles beside [inferred]
    function world.killLoot(npc)
        local m = rawget(npc, "_monster") or monster(1)
        local piles = {}
        o.drops.player(m.groups, 1, 1, function(_, l, pile)
            if l.obj then
                local e = { config = o.config.Obj.FromID(l.obj), configID = l.obj, count = o.drops.quantity(l) }
                o.mark(e)
                piles[pile] = piles[pile] or {}
                table.insert(piles[pile], e)
            end
        end)
        local at, stacks = rawget(npc, "coordGrid"), {}
        local numbers = {}
        for n in pairs(piles) do numbers[#numbers + 1] = n end
        table.sort(numbers)
        for i, n in ipairs(numbers) do
            local tile = i == 1 and at or o.grid(at.level, at.x + (i - 1) % 3 - 1, at.z + (i - 1) // 3)
            stacks[#stacks + 1] = stackOf(piles[n], tile, m.name)
        end
        return stacks
    end

    --- One entity gone: off its list, isValid false
    function world.remove(kind, e)
        rawset(e, "isValid", false)
        for n, x in ipairs(live[kind]) do
            if x == e then
                table.remove(live[kind], n)
                break
            end
        end
        for i, x in pairs(byVariant[kind]) do
            if x == e then byVariant[kind][i] = nil end
        end
    end

    --- A live NPC to fight
    function world.fightable(i)
        return live.NPCEntity[1] or world.spawn("NPCEntity", i)
    end

    --- A stack of these entries at a tile
    function world.stackAt(entries, at, name)
        for _, e in ipairs(entries) do o.mark(e) end
        return stackOf(entries, at, name)
    end

    --- The live entities of a kind, a copy
    function world.alive(kind)
        local out = {}
        for i, e in ipairs(live[kind]) do out[i] = e end
        return out
    end

    --- A monster by drop table name
    function world.spawnMonster(name)
        for i, m in ipairs(world.monsters) do
            if m.name == name then return world.spawn("NPCEntity", i) end
        end
        return nil
    end
    function makers.PlayerEntity(i)
        local at = near(i + 3)
        uid = uid + 1
        return entity("PlayerEntity", i, {
            uid = uid, displayName = ("Sim player %d"):format(i % 50 + 2), coordGrid = at,
            position = o.vec3(at.x * 512 + 256, 0, at.z * 512 + 256), isValid = true, facing = 0, facingTarget = 0,
        })
    end
    -- one roll of the monster's real table
    function makers.ObjStackEntity(i)
        local m = monster(i)
        local line
        o.drops.player(m.groups, 1, 1, function(_, l)
            if line == nil and l.obj then line = l end
        end)
        local objID = line and line.obj or 526
        local count = line and o.drops.quantity(line) or 1
        local objType = o.config.Obj.FromID(objID)
        local at = near(i)
        local entry = { config = objType, configID = objID, count = count }
        o.mark(entry)
        uid = uid + 1
        return entity("ObjStackEntity", i, {
            uid = uid, coordGrid = at, position = o.vec3(at.x * 512 + 256, 0, at.z * 512 + 256), isValid = true,
            stackSize = 1, _objType = objType, _count = count, _monster = m.name,
        }, {
            GetEntry = function(_, index) return index == 1 and entry or nil end,
            HasObj = function(_, t) return t ~= nil and t.id == objID end,
            HasObjID = function(_, id) return id == objID end,
        })
    end
    function makers.LocEntity(i)
        local l = LOCS[(i - 1) % #LOCS + 1]
        local cfg = o.config.Loc.FromID(l.id)
        local at = near(i + 5)
        return entity("LocEntity", i, {
            configID = l.id, config = cfg, displayName = l.name, coordGrid = at,
            position = o.vec3(at.x * 512 + 256, 0, at.z * 512 + 256), isValid = true, isHidden = false,
            isMultiLoc = false, isRoofRemoved = false, width = 1, length = 1, parentConfig = cfg, parentConfigID = l.id,
        })
    end

    --- The entity for variant i, made once
    function world.spawn(kind, i)
        local e = byVariant[kind][i]
        if e == nil or not rawget(e, "isValid") then
            e = makers[kind](i)
            byVariant[kind][i] = e
            live[kind][#live[kind] + 1] = e
        end
        return e
    end

    --- Gone: off the lists, isValid false
    function world.despawn(kind, i)
        local e = byVariant[kind][i] or makers[kind](i)
        rawset(e, "isValid", false)
        for n, x in ipairs(live[kind]) do
            if x == e then
                table.remove(live[kind], n)
                break
            end
        end
        byVariant[kind][i] = nil
        return e
    end

    --- An entity event's payload fields
    function world.event(ev, i)
        -- [docs] one entity, named by entityType
        if ev == "EntityDraw" then
            local kinds = { "NPCEntity", "PlayerEntity", "ObjStackEntity" }
            local kind = kinds[(i - 1) % 3 + 1]
            local e = live[kind][1] or world.spawn(kind, i)
            local over = { npcEntity = world.NIL, playerEntity = world.NIL, objStackEntity = world.NIL,
                entityType = o.enums.EntityType and o.enums.EntityType[TYPE_OF_KIND[kind]] }
            over[FIELD_OF_KIND[kind]] = e
            return over
        end
        local kind = KIND_OF_EVENT[ev]
        if kind == nil then return world.menuEvent and world.menuEvent(ev, i) end
        local e
        if ev:match("Removed$") then
            e = world.despawn(kind, i)
        elseif ev:match("Changed$") and #live[kind] > 0 then
            -- a change to a stack already there
            e = live[kind][(i - 1) % #live[kind] + 1]
        else
            e = world.spawn(kind, i)
        end
        local over = { entityType = o.enums.EntityType and o.enums.EntityType[TYPE_OF_KIND[kind]] }
        if FIELD_OF_KIND[kind] then over[FIELD_OF_KIND[kind]] = e end
        if kind == "ObjStackEntity" then
            over.objType, over.count, over.isOwner = rawget(e, "_objType"), rawget(e, "_count"), true
        elseif kind == "LocEntity" then
            over.config, over.coordGrid = rawget(e, "config"), rawget(e, "coordGrid")
        end
        return over
    end

    --- Live entities of a kind, a fresh array
    function world.list(kind)
        local out = {}
        for n, e in ipairs(live[kind]) do out[n] = e end
        return out
    end

    -- [docs] every test must pass
    function world.filterSet(list, set, sameLevel)
        local out = {}
        for _, e in ipairs(list) do
            local ok = true
            if set.uid ~= nil and e.uid ~= set.uid then ok = false end
            if ok and set.name ~= nil and not nameMatch(set.name, e.displayName) then ok = false end
            if ok and set.coordGrid ~= nil and not within(e.coordGrid, set.coordGrid, set.range, sameLevel) then ok = false end
            if ok and set.config ~= nil and (e.configID ~= (set.config.id or set.config)) then ok = false end
            if ok and set.configID ~= nil and e.configID ~= set.configID then ok = false end
            if ok and set.parentConfig ~= nil and e.parentConfigID ~= (set.parentConfig.id or set.parentConfig) then ok = false end
            if ok and set.parentConfigID ~= nil and e.parentConfigID ~= set.parentConfigID then ok = false end
            if ok and set.func ~= nil and not set.func(e) then ok = false end
            if ok then out[#out + 1] = e end
        end
        return out
    end

    function world.filter(kind, set, sameLevel)
        return world.filterSet(live[kind], set, sameLevel)
    end

    --- The list API for one kind [docs]
    function world.api(kind)
        local api = {
            All = function() return world.list(kind) end,
            Filter = function(set) return world.filter(kind, set or {}) end,
            ByUID = function(u) return world.filter(kind, { uid = u }) end,
            ByName = function(n) return world.filter(kind, { name = n }) end,
            ByConfig = function(t) return world.filter(kind, { config = t }) end,
            ByConfigID = function(id) return world.filter(kind, { configID = id }) end,
            ByParentConfig = function(t) return world.filter(kind, { parentConfig = t }) end,
            ByParentConfigID = function(id) return world.filter(kind, { parentConfigID = id }) end,
            ByDistance = function(g, range, sameLevel)
                return world.filter(kind, { coordGrid = g, range = range }, sameLevel)
            end,
        }
        return api
    end

    -- menus over the world [docs]; *Data [inferred]
    local ET = o.enums.MiniMenuEntryType or {}
    local hash = 0
    local function menuEntry(i, verb, subject, kind, extra)
        hash = hash + 1
        local fields = {
            verbText = verb, subjectText = subject,
            fullText = subject ~= "" and (verb .. " " .. subject) or verb,
            actionEntryType = ET[kind], opIndex = 1, subjectHash = hash, extraText = "", overrideText = "",
            fromMiniMap = false, subjectOnOtherLevel = false,
        }
        for k, v in pairs(extra or {}) do fields[k] = v end
        return entity("MiniMenuEntry", i, fields)
    end
    local function menuEntries(i)
        -- [played] Cancel first, both type NONE
        local entries = { menuEntry(i, "Cancel", "", "NONE"), menuEntry(i, "Walk here", "", "NONE") }
        for _, n in ipairs(live.NPCEntity) do
            local cfg = rawget(n, "config")
            entries[#entries + 1] = menuEntry(i, "Attack", n.displayName, "NPC", { npcData = {
                entity = n, config = cfg, configID = n.configID, id = n.configID, name = n.displayName,
                configName = cfg and cfg.configName } })
        end
        for _, l in ipairs(live.LocEntity) do
            local g = rawget(l, "coordGrid")
            entries[#entries + 1] = menuEntry(i, "Use", l.displayName, "LOC", { locData = {
                entity = l, config = rawget(l, "config"), coordGridX = g.x, coordGridZ = g.z } })
        end
        for _, p in ipairs(live.PlayerEntity) do
            entries[#entries + 1] = menuEntry(i, "Follow", p.displayName, "PLAYER", { playerData = { entity = p } })
        end
        for _, s in ipairs(live.ObjStackEntity) do
            local t = rawget(s, "_objType")
            entries[#entries + 1] = menuEntry(i, "Take", t and t.name or "Bones", "OBJ", { objData = {
                entity = s, config = t, count = rawget(s, "_count") } })
        end
        local held = o.config.Obj.FromID(379)
        entries[#entries + 1] = menuEntry(i, "Eat", held and held.name or "Lobster", "INTERFACE", {
            componentData = { component = o.component and o.component(), objConfig = held } })
        return entries
    end

    --- [played] Attack entry, NPC in npcData
    function world.attackEntry(n)
        local cfg = rawget(n, "config")
        return menuEntry(1, "Attack", n.displayName, "NPC", { npcData = {
            entity = n, config = cfg, configID = n.configID, id = n.configID, name = n.displayName,
            configName = cfg and cfg.configName } })
    end
    local adding = false
    local menuMethods = {
        Swap = function(m, a, b)
            local e = rawget(m, "entries")
            e[a], e[b] = e[b], e[a]
        end,
        -- [docs] only during MiniMenuReady and MiniMenuEntryAdded
        Add = function(m, label, action, ...)
            if not adding then error("MiniMenu:Add is only available during MiniMenuEntryAdded and MiniMenuReady", 2) end
            local e = rawget(m, "entries")
            e[#e + 1] = menuEntry(#e + 1, label, "", "PLUGIN", { _action = action, _args = table.pack(...) })
            rawset(m, "entryCount", #e)
        end,
    }
    -- only the open menu is kept
    local menuI, menuNow
    function world.menu(i)
        if menuI ~= i then
            local entries = menuEntries(i)
            menuI = i
            menuNow = entity("MiniMenu", i, { entries = entries, entryCount = #entries, isOpen = true }, menuMethods)
        end
        return menuNow
    end
    function world.menuEvent(ev, i)
        if os.getenv("RS3_SIM_NOMENUS") then return nil end
        adding = ev == "MiniMenuReady" or ev == "MiniMenuEntryAdded"
        if ev == "MiniMenuReady" or ev == "MiniMenuOpened" or ev == "MiniMenuClosed" then
            return { miniMenu = world.menu(i) }
        elseif ev == "MiniMenuEntrySelected" or ev == "MiniMenuEntryAdded" then
            local entries = rawget(world.menu(i), "entries")
            return { entry = entries[(i - 1) % #entries + 1] }
        end
    end

    -- the area as the plugin loads into it
    function world.populate()
        for i = 1, 5 do world.spawn("NPCEntity", 100 + i) end
        for i = 1, 3 do world.spawn("ObjStackEntity", 100 + i) end
        for i = 1, #LOCS do world.spawn("LocEntity", 100 + i) end
        for i = 1, 2 do world.spawn("PlayerEntity", 100 + i) end
    end

    return world
end

return simworld
