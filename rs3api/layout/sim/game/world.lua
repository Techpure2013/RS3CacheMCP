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

-- shape registry [docs]
local shapes = { data = {}, entities = {}, instances = {} }
local function shapeObject(kind, name, bag)
    local obj = { name = name, isValid = true, visible = true, hasData = false }
    local methods = {
        Destroy = function(self)
            self.isValid = false
            bag[name] = nil
            return true
        end,
        SetShapeData = function(self, data)
            self.hasData = data ~= nil
            return true
        end,
        SetShapeDataName = function(self, n)
            self.hasData = shapes.data[n] ~= nil
            return self.hasData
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
    Register = function(n, d) shapes.data[n] = d return true end,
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
        return o ~= nil and o:Destroy()
    end,
    DestroyInstance = function(x)
        local o = type(x) == "string" and shapes.instances[x] or x
        return o ~= nil and o:Destroy()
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
    Draw = function() end,
    DrawLine = function() end,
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
