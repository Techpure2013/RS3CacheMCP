-- the player, entity lists, shapes and inventories
local S = ...
local clientMod, replay, game, FINE, grid, c_live, world_live, config_live =
    S.clientMod, S.replay, S.game, S.FINE, S.grid, S.c_live, S.world_live, S.config_live

-- a logged-in player in Lumbridge
local me = {
    isValid = true, displayName = "Tester", uid = 1, facing = 0, facingTarget = 0,
    coordGrid = grid(0, 3222, 3218),
    position = game.Vector3.new(3222 * FINE + 256, 0, 3218 * FINE + 256),
}
clientMod.USERDATA[me] = true
-- entity lists via the world [docs]
local function setFor(k, a, b)
    if k == "All" then return {} end
    if k == "Filter" then return a or {} end
    if k == "ByName" then return { name = a } end
    if k == "ByUID" then return { uid = a } end
    if k == "ByDistance" then return { coordGrid = a, range = b } end
end
local function listProxy(kind, withMe)
    return setmetatable({}, {
        __index = function(t, k)
            local fn = function(a, b, ...)
                local found = world_live().api(kind)[k](a, b, ...)
                local set = withMe and setFor(k, a, b)
                -- the player passes the same tests
                if set and #world_live().filterSet({ me }, set) == 1 then
                    table.insert(found, 1, me)
                end
                return found
            end
            rawset(t, k, fn)
            return fn
        end,
    })
end
game.NPCList = listProxy("NPCEntity")
game.LocList = listProxy("LocEntity")
game.ObjStackList = listProxy("ObjStackEntity")
game.PlayerList = listProxy("PlayerEntity", true)
rawset(game.PlayerList, "Self", function() return me end)

-- shapes [played 12-17, api-check run 3]
local shapes = { data = {}, entities = {}, instances = {} }

-- the plugin line that made the call
local function site()
    for level = 4, 40 do
        local info = debug.getinfo(level, "Sl")
        if info == nil then break end
        if info.what ~= "C" and not info.source:find("[/\\]sim[/\\]game[/\\]") then
            return ("%s:%d"):format(info.short_src:match("[^/\\]+$"), info.currentline)
        end
    end
    return "?"
end

-- each site once, with a count
local function note(list, message)
    clientMod[list] = clientMod[list] or { order = {} }
    local seen = clientMod[list]
    local key = site() .. " " .. message
    if seen[key] == nil then
        seen[key] = 0
        seen.order[#seen.order + 1] = key
    end
    seen[key] = seen[key] + 1
end

-- the client's console line, no throw
local function refused(message)
    note("SHAPE_ERRORS", message)
    game.log("[ERROR] " .. message)
end

-- the client's own checks, worded as it words them
local function problem(positions, rgba, lines, tris)
    positions, rgba, lines, tris = positions or {}, rgba or {}, lines or {}, tris or {}
    if #positions == 0 then return "No positions provided" end
    if #lines + #tris == 0 then return "No triangles or lines provided" end
    if #lines % 2 ~= 0 then return "Line must be in pairs of 2 indices" end
    if #tris % 3 ~= 0 then return "Triangles must be in sets of 3 indices" end
    if #rgba > 0 and #rgba ~= #positions then
        return ("Position count (%d) and colour count (%d) does not match"):format(#positions, #rgba)
    end
    for _, i in ipairs(lines) do
        if i < 0 or i >= #positions then return ("Invalid line index (%d) found"):format(i) end
    end
    for _, i in ipairs(tris) do
        if i < 0 or i >= #positions then return ("Invalid triangle index (%d) found"):format(i) end
    end
end

local function dataProblem(d)
    return problem(d.positions, d.rgba, d.lines, d.tris)
end

-- [played] it killed the client, pcall or not
local function drawing(what)
    if clientMod.DRAWING then return true end
    note("CRASHES", what .. " outside Event.Draw or Event.EntityDraw")
    error(what .. " outside a draw event: the real client crashes here", 3)
end

local function shapeObject(kind, name, bag)
    if type(name) ~= "string" then error("stack index 1, expected string, received " .. type(name), 3) end
    if bag[name] then return nil end
    local obj = { name = name, isValid = true, visible = true, hasData = false, lineWidth = 2 }
    -- [played] a refused update wipes the old data
    local function keep(message)
        if message then
            obj.hasData = false
            refused(message)
            return false
        end
        obj.hasData = true
        return true
    end
    local methods = {
        Destroy = function(self)
            if not self.isValid then return nil end
            self.isValid = false
            bag[name] = nil
            return true
        end,
        SetShapeData = function(_, data) return keep(dataProblem(data)) end,
        SetShapeDataName = function(_, n)
            return keep(not shapes.data[n] and ('No registered shape data exists with name "%s"'):format(tostring(n)) or nil)
        end,
        SetDrawDistance = function() end,
    }
    setmetatable(obj, { __index = methods })
    clientMod.USERDATA[obj] = true
    bag[name] = obj
    return obj
end
game.ShapeData = {
    new = function()
        local d = { positions = {}, rgba = {}, lines = {}, tris = {} }
        clientMod.USERDATA[d] = true
        return d
    end,
    Register = function(n, d)
        local message = dataProblem(d)
        if message then
            refused(message)
            return false
        end
        if shapes.data[n] then return false end
        shapes.data[n] = d
        return true
    end,
    Unregister = function(n) local had = shapes.data[n] ~= nil; shapes.data[n] = nil; return had end,
    IsRegistered = function(n) return shapes.data[n] ~= nil end,
    GetAllRegistered = function()
        local out = {}
        for n in pairs(shapes.data) do out[#out + 1] = n end
        return out
    end,
}
game.ShapeList = {
    CreateEntity = function(n) return shapeObject("ShapeEntity", n, shapes.entities) end,
    CreateInstance = function(n) return shapeObject("ShapeInstance", n, shapes.instances) end,
    GetEntity = function(n) return shapes.entities[n] end,
    GetInstance = function(n) return shapes.instances[n] end,
    DestroyEntity = function(x)
        local o = type(x) == "string" and shapes.entities[x] or x
        return o ~= nil and o:Destroy() == true
    end,
    DestroyInstance = function(x)
        local o = type(x) == "string" and shapes.instances[x] or x
        return o ~= nil and o:Destroy() == true
    end,
    GetAllEntities = function()
        local out = {}
        for _, o in pairs(shapes.entities) do out[#out + 1] = o end
        return out
    end,
    GetAllInstances = function()
        local out = {}
        for _, o in pairs(shapes.instances) do out[#out + 1] = o end
        return out
    end,
    Draw = function(s)
        drawing("ShapeList.Draw")
        local message
        if s.shapeDataName ~= nil then
            message = not shapes.data[s.shapeDataName]
                and ('No registered shape data exists with name "%s"'):format(tostring(s.shapeDataName))
        elseif s.shapeData ~= nil then
            message = dataProblem(s.shapeData)
        elseif s.shapePositions ~= nil then
            message = problem(s.shapePositions, s.shapeRGBA, s.shapeLines, s.shapeTris)
        else
            message = "No valid arguments provided in ShapeList.Draw table argument"
        end
        if message then refused(message) end
    end,
    DrawLine = function(s)
        drawing("ShapeList.DrawLine")
        if s.positions == nil then
            refused("No valid arguments provided in ShapeList.DrawList table argument")
        elseif #s.positions < 2 then
            refused("Not enough positions provided in ShapeList.DrawList table argument, a minimum of 2 is required")
        end
    end,
}

-- held invs [played]
local HELD = {
    [93] = { size = 28, items = { { 379, 5 }, { 1277, 1 }, { 554, 120 } } },
    [94] = { size = 19, items = {} },
    [623] = { size = 1, items = { { 995, 25000 } } },
}
-- recorded inventories by slot, not the player's own
for _, inv in ipairs(replay and replay.invs or {}) do
    if HELD[inv.id] == nil and inv.size then
        local items = {}
        for _, it in ipairs(inv.snaps[#inv.snaps] or {}) do
            items[it[1]] = { it[2], it[3] }
        end
        HELD[inv.id] = { size = inv.size, items = items }
    end
end
local function filled(items)
    local n = 0
    for _ in pairs(items) do n = n + 1 end
    return n
end
-- [played] id -1, UNKNOWN, ""
local EMPTY_OBJ = { id = -1, configName = "UNKNOWN", name = "" }
clientMod.USERDATA[EMPTY_OBJ] = true
local function slotsOf(spec)
    if spec == nil then return nil end
    local slots = {}
    for i = 1, spec.size do
        local it = spec.items[i]
        slots[i] = it and { obj = config_live().Obj.FromID(it[1]), count = it[2] } or { obj = EMPTY_OBJ, count = 0 }
        clientMod.USERDATA[slots[i]] = true
    end
    return slots
end
local invMethods = {
    GetSlots = function(inv) return slotsOf(HELD[inv.id]) end,
    -- [inferred] slot 0 read empty in game
    GetSlot = function(inv, i)
        local slots = slotsOf(HELD[inv.id])
        if slots == nil then return nil end
        return slots[i] or { obj = EMPTY_OBJ, count = 0 }
    end,
    GetTotal = function(inv, o)
        local want = type(o) == "table" and o.id or o
        local n = 0
        for _, it in pairs((HELD[inv.id] or { items = {} }).items) do
            if it[1] == want then n = n + it[2] end
        end
        return n
    end,
    GetCategoryTotal = function() return 0 end,
}
-- C++ in game, off the plugin's bill
local function onClient(fn)
    return function(...) return c_live():asModel(fn, ...) end
end
for k, fn in pairs(invMethods) do invMethods[k] = onClient(fn) end
local invMeta = { __index = invMethods }
clientMod.USERDATA_META[invMeta] = true
local finds = { total = 0 }
game.Inventory = {
    Find = onClient(function(key)
        finds.total = finds.total + 1
        local id = type(key) == "table" and key.id or key
        local spec = HELD[id]
        local used = spec and filled(spec.items) or 0
        return setmetatable({
            id = id, config = config_live().Inv.FromID(id), isValid = spec ~= nil, slotCount = spec and spec.size or 0,
            usedSlotCount = used, freeSlotCount = spec and spec.size - used or 0,
        }, invMeta)
    end),
}

--

return { me = me, HELD = HELD, filled = filled, finds = finds }
