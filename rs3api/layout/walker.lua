-- The player on the map
--
-- local walker = dofile(LAYOUT .. "walker.lua").new({ level = 0, x = 3222, z = 3218, need = need })
-- walker:walkTo(x, z, run)   route asked of the host now, walked from the next server tick
-- walker:place(x, z, level)  moved at once, route dropped
-- walker:logicTick(), walker:serverTick()
-- walker:entity(name)        what PlayerList.Self() and Player.GetEntity() hand a plugin
--
-- The server moves a tile a server tick walking and two running; the model glides after it at that
-- pace, and coordGrid is the tile the model stands on (qd tickprobe: running, a new tile about every
-- 15 logic ticks).

local walker = {}
local SERVER_EVERY = 30
local FINE = 512

local Walker = {}
Walker.__index = Walker

function walker.new(opts)
    local w = setmetatable({ level = opts.level or 0, need = opts.need, path = { { opts.x, opts.z } },
        reached = 1, travelled = 0, running = false, pending = nil }, Walker)
    return w
end

--- Route to x, z
---@return integer? steps, nil when nothing reachable
function Walker:walkTo(x, z, run)
    local from = self:tile()
    local tiles = self.need("path", self.level, ("%d,%d,%d,%d"):format(from[1], from[2], x, z))
    if tiles == nil then
        return nil
    end
    self.pending = { tiles = tiles, run = run and true or false }
    return #tiles - 1
end

--- Stand at x, z on level at once
function Walker:place(x, z, level)
    self.path, self.reached, self.travelled = { { x, z } }, 1, 0
    self.pending, self.running, self.level = nil, false, level
end

-- model glides behind the server
function Walker:logicTick()
    local speed = (self.running and 2 or 1) / SERVER_EVERY
    self.travelled = math.min(self.travelled + speed, self.reached - 1)
end

-- route taken and stepped same tick (assumed)
function Walker:serverTick()
    if self.pending then
        self.path, self.reached, self.travelled = self.pending.tiles, 1, 0
        self.running = self.pending.run
        self.pending = nil
    end
    self.reached = math.min(#self.path, self.reached + (self.running and 2 or 1))
end

--- Fine position, in tiles
function Walker:fine()
    local i = math.floor(self.travelled) + 1
    local a, b = self.path[i], self.path[math.min(i + 1, #self.path)]
    local t = self.travelled - (i - 1)
    return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
end

--- The tile the model stands on
function Walker:tile()
    local fx, fz = self:fine()
    return { math.floor(fx + 0.5), math.floor(fz + 0.5) }
end

function Walker:moving()
    return self.pending ~= nil or self.travelled < #self.path - 1
end

local function coordGrid(level, x, z)
    return { level = level, x = x, z = z, mapSquareX = x // 64, mapSquareZ = z // 64, localX = x % 64,
        localZ = z % 64, ToPacked = function() return (level << 28) | (x << 14) | z end }
end
walker.coordGrid = coordGrid

--- The api's PlayerEntity, now
function Walker:entity(name)
    local here = self:tile()
    local fx, fz = self:fine()
    local route = {}
    local path = self.pending and self.pending.tiles or self.path
    local from = self.pending and 1 or math.floor(self.travelled) + 1
    for i = from, #path do
        route[#route + 1] = coordGrid(self.level, path[i][1], path[i][2])
    end
    if #route == 0 then
        route[1] = coordGrid(self.level, here[1], here[2])
    end
    return { isValid = true, uid = 0, displayName = name, coordGrid = coordGrid(self.level, here[1], here[2]),
        position = { x = fx * FINE + FINE // 2, y = 0, z = fz * FINE + FINE // 2 },
        route = route, routeEnd = route[#route], facing = 0, facingTarget = -1 }
end

--- A one-line summary for the host
function Walker:where()
    local here = self:tile()
    local fx, fz = self:fine()
    local path = self.pending and self.pending.tiles or self.path
    local from = self.pending and 1 or math.floor(self.travelled) + 1
    local route = {}
    for i = from, #path do
        route[#route + 1] = ("[%d,%d]"):format(path[i][1], path[i][2])
    end
    local last = path[#path]
    return ('{"level":%d,"x":%d,"z":%d,"fineX":%.3f,"fineZ":%.3f,"moving":%s,"running":%s,"routeEnd":[%d,%d],"left":%d,"route":[%s]}'):format(
        self.level, here[1], here[2], fx, fz, tostring(self:moving()), tostring(self.running), last[1], last[2],
        math.max(0, #path - from), table.concat(route, ","))
end

return walker
