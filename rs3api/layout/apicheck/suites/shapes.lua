-- 3D shapes in the world: Draw every frame, instances and entities

local ways = require("ways")

local shapes = { name = "shapes" }

local COUNT, GRID = 100, 10
-- enough to show in a frame time
local SHOWN = 500
local TILE, HALF = 512, 250
local A_FRAME = 50
local NAME = "apicheck:tile"
local RED, GREEN = 0xFF4040FF, 0x40FF40FF

local LINES = { 0, 1, 1, 2, 2, 3, 3, 0 }
local TRIS = { 0, 2, 1, 0, 3, 2 }

-- destroying is slow: a few each frame
function shapes.clear(t)
    for _, list in ipairs({ ShapeList.GetAllInstances(), ShapeList.GetAllEntities() }) do
        for i, shape in ipairs(list) do
            shape:Destroy()
            if i % A_FRAME == 0 then t.frames(1) end
        end
    end
    for _, name in ipairs(ShapeData.GetAllRegistered()) do
        ShapeData.Unregister(name)
    end
end

-- tile middles round the player, stacked past 100
local function spots(count)
    local me = Player.GetEntity()
    local level, pos, list = me.coordGrid.level, me.position, {}
    for i = 0, (count or COUNT) - 1 do
        local x = pos.x + (i % GRID - GRID // 2) * TILE
        local z = pos.z + (i % COUNT // GRID - GRID // 2) * TILE
        list[i + 1] = Vector3.new(x, (World.GetGroundHeight(level, x, z) or pos.y) + 30 + i // COUNT * 60, z)
    end
    return list, level
end

local function corners(x, y, z, into)
    into = into or {}
    into[#into + 1] = Vector3.new(x - HALF, y, z - HALF)
    into[#into + 1] = Vector3.new(x + HALF, y, z - HALF)
    into[#into + 1] = Vector3.new(x + HALF, y, z + HALF)
    into[#into + 1] = Vector3.new(x - HALF, y, z + HALF)
    return into
end

local function tile(x, y, z)
    local data = ShapeData.new()
    data.positions = corners(x or 0, y or 0, z or 0)
    data.lines = LINES
    data.tris = TRIS
    return data
end

local function register()
    if not ShapeData.IsRegistered(NAME) then
        ShapeData.Register(NAME, tile())
    end
    return NAME
end

-- the tiles of list in one ShapeData
local function merged(list)
    local positions, lines, tris = {}, {}, {}
    local first = list[1]
    for i = 0, #list - 1 do
        local at = list[i + 1]
        corners(at.x - first.x, at.y - first.y, at.z - first.z, positions)
        for _, p in ipairs(LINES) do lines[#lines + 1] = i * 4 + p end
        for _, p in ipairs(TRIS) do tris[#tris + 1] = i * 4 + p end
    end
    local data = ShapeData.new()
    data.positions, data.lines, data.tris = positions, lines, tris
    return data
end

local function instance(i, at)
    local shape = ShapeList.CreateInstance("apicheck:i" .. i)
    shape.translation = at
    shape.colour = RED
    return shape
end

local function entity(i, at, level)
    local shape = ShapeList.CreateEntity("apicheck:e" .. i)
    shape.coordFine = CoordFine.new(level, at.x, at.y, at.z)
    shape.colour = RED
    return shape
end

local function instances(fill, count)
    local list = {}
    for i, at in ipairs((spots(count))) do
        list[i] = instance(i, at)
        if fill then fill(list[i], at) else list[i]:SetShapeDataName(register()) end
    end
    return list
end

local function entities(count)
    local at, level = spots(count)
    local list = {}
    for i, spot in ipairs(at) do
        list[i] = entity(i, spot, level)
        list[i]:SetShapeDataName(register())
    end
    return list
end

local function oneForAll(count)
    local at = spots(count)
    local shape = instance("all", at[1])
    shape:SetShapeData(merged(at))
    return shape, at[1]
end

local function destroyAll(list)
    for _, shape in ipairs(list) do shape:Destroy() end
end

local function setVisible(list, shown)
    for _, shape in ipairs(list) do shape.visible = shown end
end

local function setColour(list, n)
    for _, shape in ipairs(list) do shape.colour = n % 2 == 0 and RED or GREEN end
end

-- destroyed and made again, n ignored
local function remake(build)
    return function()
        local list = build()
        return function()
            destroyAll(list)
            list = build()
        end
    end
end

-- draws only in the frames it is called
local function immediate(each)
    return function()
        local at = spots(SHOWN)
        local draw = each()
        return function(shown)
            if shown then
                for i, spot in ipairs(at) do draw(i, spot) end
            end
        end
    end
end

local INSTANCE = "ShapeList.CreateInstance"
local ENTITY = "ShapeList.CreateEntity"
local INSTANCE_AGAIN = "ShapeList.CreateInstance, ShapeInstance#Destroy, ShapeInstance#SetShapeDataName"
local ENTITY_AGAIN = "ShapeList.CreateEntity, ShapeEntity#Destroy, ShapeEntity#SetShapeDataName"

local JOBS = {
    { what = "500 tiles on screen, nothing changes", shown = true, ways = {
        { "ShapeList.Draw, the points sent every frame", "ShapeList.Draw", immediate(function()
            return function(_, at)
                ShapeList.Draw({ shapePositions = corners(0, 0, 0), shapeLines = LINES, shapeTris = TRIS,
                    translation = at, colour = RED })
            end
        end) },
        { "ShapeList.Draw, one ShapeData", "ShapeList.Draw, ShapeData.new", immediate(function()
            local data = tile()
            return function(_, at)
                ShapeList.Draw({ shapeData = data, translation = at, colour = RED })
            end
        end) },
        { "ShapeList.Draw, by name, one settings table", "ShapeList.Draw, ShapeData.Register", immediate(function()
            local settings = { shapeDataName = register(), colour = RED }
            return function(_, at)
                settings.translation = at
                ShapeList.Draw(settings)
            end
        end) },
        { "ShapeList.DrawLine, outline only", "ShapeList.DrawLine", immediate(function()
            local points = corners(0, 0, 0)
            points[5] = points[1]
            local settings = { positions = points, colour = RED }
            return function(_, at)
                settings.translation = at
                ShapeList.DrawLine(settings)
            end
        end) },
        { "an instance each", INSTANCE, function()
            local list = instances(nil, SHOWN)
            return ways.toggle(function(shown) setVisible(list, shown) end)
        end },
        { "an entity each", ENTITY, function()
            local list = entities(SHOWN)
            return ways.toggle(function(shown) setVisible(list, shown) end)
        end },
        { "one instance holding all 500", INSTANCE, function()
            local shape = oneForAll(SHOWN)
            return ways.toggle(function(shown) shape.visible = shown end)
        end },
    } },
    { what = "100 tiles, all moved", ways = {
        { "instances destroyed and made again", INSTANCE_AGAIN, remake(instances), most = 1 },
        { "instances, SetShapeData with new points", "ShapeInstance#SetShapeData", function()
            local at = spots()
            local list = instances()
            for _, shape in ipairs(list) do shape.translation = Vector3.new(0, 0, 0) end
            return function(n)
                for i, shape in ipairs(list) do
                    shape:SetShapeData(tile(at[i].x + n % 2 * 50, at[i].y, at[i].z))
                end
            end
        end, most = 4 },
        { "entities, coordFine", ENTITY, function()
            local at, level = spots()
            local list = entities()
            return function(n)
                for i, shape in ipairs(list) do
                    shape.coordFine = CoordFine.new(level, at[i].x + n % 2 * 50, at[i].y, at[i].z)
                end
            end
        end, most = 4 },
        { "instances, a new Vector3 each", INSTANCE, function()
            local at = spots()
            local list = instances()
            return function(n)
                for i, shape in ipairs(list) do
                    shape.translation = Vector3.new(at[i].x + n % 2 * 50, at[i].y, at[i].z)
                end
            end
        end },
        { "instances, the same Vector3 changed", INSTANCE, function()
            local at = spots()
            local list = instances()
            return function(n)
                local step = n % 2 == 0 and 50 or -50
                for i, shape in ipairs(list) do
                    at[i].x = at[i].x + step
                    shape.translation = at[i]
                end
            end
        end },
        { "one instance holding all 100", INSTANCE, function()
            local shape, at = oneForAll()
            return function(n)
                at.x = at.x + (n % 2 == 0 and 50 or -50)
                shape.translation = at
            end
        end },
    } },
    { what = "100 tiles, all change colour", ways = {
        { "instances, SetShapeData with new colours", "ShapeInstance#SetShapeData", function()
            local list = instances()
            return function(n)
                local colour = n % 2 == 0 and RED or GREEN
                for _, shape in ipairs(list) do
                    local data = tile()
                    data.rgba = { colour, colour, colour, colour }
                    shape:SetShapeData(data)
                end
            end
        end, most = 4 },
        { "entities, colour", ENTITY, function()
            local list = entities()
            return function(n) setColour(list, n) end
        end },
        { "instances, colour", INSTANCE, function()
            local list = instances()
            return function(n) setColour(list, n) end
        end },
    } },
    { what = "100 tiles, hidden and shown", ways = {
        { "entities destroyed and made again", ENTITY_AGAIN, remake(entities), most = 1 },
        { "entities, visible", ENTITY, function()
            local list = entities()
            return function(n) setVisible(list, n % 2 == 0) end
        end },
        { "instances, visible", INSTANCE, function()
            local list = instances()
            return function(n) setVisible(list, n % 2 == 0) end
        end },
    } },
    { what = "100 instances made", ways = {
        { "a ShapeData each", "ShapeData.new, ShapeInstance#SetShapeData", remake(function()
            return instances(function(shape) shape:SetShapeData(tile()) end)
        end), most = 1 },
        { "one ShapeData for all", "ShapeData.new, ShapeInstance#SetShapeData", remake(function()
            local data = tile()
            return instances(function(shape) shape:SetShapeData(data) end)
        end), most = 1 },
        { "one registered name", "ShapeData.Register, ShapeInstance#SetShapeDataName", remake(instances), most = 1 },
    } },
    { what = "100 instances found again", ways = {
        { "GetInstance by name", "ShapeList.GetInstance", function()
            instances()
            return function()
                for i = 1, COUNT do
                    local _ = ShapeList.GetInstance("apicheck:i" .. i).name
                end
            end
        end },
        { "kept in a table", INSTANCE, function()
            local list = instances()
            return function()
                for i = 1, COUNT do
                    local _ = list[i].name
                end
            end
        end },
    } },
}

--
-- single calls
--

local function plain(value)
    local kind = type(value)
    if value == nil or kind == "boolean" or kind == "number" or kind == "string" then return tostring(value) end
    if kind == "table" and type(value[1]) == "number" then return table.concat(value, " and ") end
    return kind == "table" and #value .. " in a list" or "an object"
end

-- what fn gave back, or its error
local function outcome(fn)
    local got = table.pack(pcall(fn))
    if not got[1] then
        return "error: " .. tostring(got[2]):gsub("%s+", " ")
    end
    local out = {}
    for i = 2, got.n do out[#out + 1] = plain(got[i]) end
    return #out > 0 and table.concat(out, ", ") or "nothing back"
end

local function made(kind)
    local shape = kind == "entity" and ShapeList.CreateEntity("apicheck:one") or ShapeList.CreateInstance("apicheck:one")
    shape:SetShapeDataName(register())
    return shape
end

local function broken(change)
    local data = tile()
    change(data)
    return data
end

local ANSWERS = {
    { "ShapeList.CreateInstance", "two instances of one name", function()
        return ShapeList.CreateInstance("apicheck:one"), ShapeList.CreateInstance("apicheck:one")
    end },
    { "ShapeList.CreateEntity", "two entities of one name", function()
        return ShapeList.CreateEntity("apicheck:one"), ShapeList.CreateEntity("apicheck:one")
    end },
    { "ShapeInstance#Destroy, ShapeList.GetInstance", "instance destroyed: back, isValid, found again", function()
        local shape = made()
        return shape:Destroy(), shape.isValid, ShapeList.GetInstance("apicheck:one")
    end },
    { "ShapeEntity#Destroy, ShapeList.GetEntity", "entity destroyed: back, isValid, found again", function()
        local shape = made("entity")
        return shape:Destroy(), shape.isValid, ShapeList.GetEntity("apicheck:one")
    end },
    { "ShapeList.DestroyInstance", "destroyed by name, then a name nobody has", function()
        made()
        return ShapeList.DestroyInstance("apicheck:one"), ShapeList.DestroyInstance("apicheck:nobody")
    end },
    { "ShapeList.DestroyEntity", "destroyed by name, then a name nobody has", function()
        made("entity")
        return ShapeList.DestroyEntity("apicheck:one"), ShapeList.DestroyEntity("apicheck:nobody")
    end },
    { "ShapeList.GetAllInstances, ShapeList.GetAllEntities", "one of each made", function()
        made()
        made("entity")
        return ShapeList.GetAllInstances(), ShapeList.GetAllEntities()
    end },
    { "ShapeData.Register, ShapeData.IsRegistered, ShapeData.GetAllRegistered", "one name registered twice", function()
        return ShapeData.Register(NAME, tile()), ShapeData.Register(NAME, tile()), ShapeData.IsRegistered(NAME),
            ShapeData.GetAllRegistered()
    end },
    { "ShapeData.Unregister", "in use: back, then instance and entity isValid", function()
        local a, b = made(), made("entity")
        return ShapeData.Unregister(NAME), a.isValid, b.isValid
    end },
    { "ShapeInstance#SetShapeData, ShapeInstance#SetShapeDataName", "instance data: back, back, hasData", function()
        local shape = made()
        return shape:SetShapeData(tile()), shape:SetShapeDataName(register()), shape.hasData
    end },
    { "ShapeEntity#SetShapeData, ShapeEntity#SetShapeDataName", "entity data: back, back, hasData", function()
        local shape = made("entity")
        return shape:SetShapeData(tile()), shape:SetShapeDataName(register()), shape.hasData
    end },
    { "ShapeEntity#SetDrawDistance", "draw distances: as made, after 1024, after 512 and 4096", function()
        local shape = made("entity")
        local made = shape.drawDistances
        shape:SetDrawDistance(1024)
        local one = shape.drawDistances
        shape:SetDrawDistance(512, 4096)
        return made, one, shape.drawDistances
    end },
}

-- the docs say each of these errors
local REFUSALS = {
    { "ShapeList.Draw", "no shape given", function() return ShapeList.Draw({}) end },
    { "ShapeList.Draw", "a name nobody registered", function()
        return ShapeList.Draw({ shapeDataName = "apicheck:nobody" })
    end },
    { "ShapeList.Draw", "points but no lines or triangles", function()
        return ShapeList.Draw({ shapePositions = corners(0, 0, 0) })
    end },
    { "ShapeList.Draw", "three line numbers, not pairs", function()
        return ShapeList.Draw({ shapePositions = corners(0, 0, 0), shapeLines = { 0, 1, 2 } })
    end },
    { "ShapeList.Draw", "two colours for four points", function()
        return ShapeList.Draw({ shapePositions = corners(0, 0, 0), shapeLines = LINES, shapeRGBA = { RED, RED } })
    end },
    { "ShapeList.DrawLine", "no points", function() return ShapeList.DrawLine({}) end },
    { "ShapeList.DrawLine", "one point", function()
        return ShapeList.DrawLine({ positions = { Vector3.new(0, 0, 0) } })
    end },
    { "ShapeList.CreateInstance", "no name", function() return ShapeList.CreateInstance(nil) end },
    { "ShapeList.CreateInstance", "an empty name", function() return ShapeList.CreateInstance("") end },
    { "ShapeList.CreateEntity", "no name", function() return ShapeList.CreateEntity(nil) end },
    { "ShapeList.CreateEntity", "an empty name", function() return ShapeList.CreateEntity("") end },
    { "ShapeData.Register", "an empty ShapeData", function() return ShapeData.Register(NAME, ShapeData.new()) end },
    { "ShapeData.Unregister", "a name nobody registered", function() return ShapeData.Unregister("apicheck:nobody") end },
    { "ShapeInstance#SetShapeDataName", "a name nobody registered", function()
        local shape = made()
        return shape:SetShapeDataName("apicheck:nobody"), shape.hasData
    end },
    { "ShapeEntity#SetShapeDataName", "a name nobody registered", function()
        local shape = made("entity")
        return shape:SetShapeDataName("apicheck:nobody"), shape.hasData
    end },
    { "ShapeInstance#SetShapeData", "an empty ShapeData", function()
        local shape = made()
        return shape:SetShapeData(ShapeData.new()), shape.hasData
    end },
    { "ShapeEntity#SetShapeData", "an empty ShapeData", function()
        local shape = made("entity")
        return shape:SetShapeData(ShapeData.new()), shape.hasData
    end },
    { "ShapeEntity#SetDrawDistance", "far closer than near", function()
        local shape = made("entity")
        shape:SetDrawDistance(4096, 512)
        return shape.drawDistances
    end },
    { "ShapeList.CreateInstance", "lineWidth 50, over the 10 allowed", function()
        local shape = made()
        shape.lineWidth = 50
        return shape.lineWidth
    end },
    -- these could read past the points if unchecked
    { "ShapeList.Draw", "a line to point 9 of 4", function()
        return ShapeList.Draw({ shapePositions = corners(0, 0, 0), shapeLines = { 0, 9 } })
    end },
    { "ShapeInstance#SetShapeData", "a line to point 9 of 4", function()
        return made():SetShapeData(broken(function(data) data.lines = { 0, 9 } end))
    end },
    { "ShapeInstance#Destroy", "destroyed twice", function()
        local shape = made()
        shape:Destroy()
        return shape:Destroy()
    end },
    { "ShapeEntity#Destroy", "destroyed twice", function()
        local shape = made("entity")
        shape:Destroy()
        return shape:Destroy()
    end },
    { "ShapeInstance#Destroy", "colour set after Destroy", function()
        local shape = made()
        shape:Destroy()
        shape.colour = GREEN
        return shape.colour
    end },
}

local function drawFromLogic(t)
    local result
    Event.Logic.Subscribe("apicheck", function()
        result = result or outcome(function()
            return ShapeList.Draw({ shapeData = tile(), translation = spots()[1] })
        end)
    end)
    for _ = 1, 120 do
        if result then break end
        t.frames(1)
    end
    Event.Logic.Unsubscribe("apicheck")
    t.say("refuse", "ShapeList.Draw", "called from Event.Logic", result or "no logic event in 120 frames")
end

--
-- how many
--

local function many(t, n, make, apis, what)
    local at, level = spots(n)
    for i = 1, n do
        make(i, at[i], level):SetShapeDataName(register())
        if i % A_FRAME == 0 then t.frames(1) end
    end
    t.frames(10)
    t.say("limit", apis, what, ("fine at %d"):format(n))
end

local function points(t, n)
    local at = spots(n // 4)
    local shape = instance("all", at[1])
    local data
    local kb = t.garbage(function() data = merged(at) end)
    local took = shape:SetShapeData(data)
    t.frames(10)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) shape.visible = shown end))
    t.say("limit", "ShapeInstance#SetShapeData, ShapeData.new", "points in one shape",
        ("fine at %d: %s, %s a frame, %s under load, %.0f KB to build"):format(n, tostring(took), ms, busy, kb))
end

-- safe steps, risky steps
function shapes.steps(t)
    local safe, risky = ways.steps(t, JOBS, function() end), {}
    for _, probe in ipairs(ANSWERS) do
        safe[#safe + 1] = { name = "shapes, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("answer", probe[1], probe[2], outcome(probe[3]))
        end }
    end
    local function add(name, run)
        risky[#risky + 1] = { name = name, run = run }
    end
    for _, n in ipairs({ 5000, 20000 }) do
        add(n .. " points in one shape", function() points(t, n) end)
    end
    for _, n in ipairs({ 1000, 2000 }) do
        add(n .. " instances", function()
            many(t, n, instance, "ShapeList.CreateInstance, ShapeInstance#Destroy", "instances at once")
        end)
        add(n .. " entities", function()
            many(t, n, entity, "ShapeList.CreateEntity, ShapeEntity#Destroy", "entities at once")
        end)
    end
    add("Draw from Event.Logic", function() drawFromLogic(t) end)
    risky[#risky].crashed = true
    for _, probe in ipairs(REFUSALS) do
        add("refused, " .. probe[1] .. ": " .. probe[2], function()
            t.say("refuse", probe[1], probe[2], outcome(probe[3]))
        end)
    end
    return safe, risky
end

return shapes
