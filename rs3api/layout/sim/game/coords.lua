-- native hints and coordinate types [docs]
local S = ...
local clientMod, game =
    S.clientMod, S.game

-- native hints [facts.db 09-23, played 09-20]
do
    local function needTable(t)
        if type(t) ~= "table" then
            error(("stack index 1, expected table, received %s: value is not a table or a userdata"):format(
                t == nil and "nil" or type(t)), 3)
        end
    end
    game.HintList = {
        AddArrow = function(t) needTable(t) return true end,
        AddPolygon = function(t) needTable(t) return true end,
        RemoveArrow = function() return true end,
        RemovePolygon = function() return true end,
        HasArrow = function() return false end,
    }
end

-- coordinate types [docs]
local FINE, SQUARE = 512, 64
local gridMeta, fineMeta, gridMethods, fineMethods = {}, {}, {}, {}
clientMod.USERDATA_META[gridMeta], clientMod.USERDATA_META[fineMeta] = true, true
local function grid(level, x, z)
    return setmetatable({ level = level, x = x, z = z }, gridMeta)
end
local function fine(level, x, y, z)
    return setmetatable({ level = level, x = x, y = y, z = z }, fineMeta)
end
local function squareFields(t, k, tx, tz)
    if k == "mapSquareX" then return tx // SQUARE
    elseif k == "mapSquareZ" then return tz // SQUARE
    elseif k == "localX" then return tx % SQUARE
    elseif k == "localZ" then return tz % SQUARE
    end
end
gridMeta.__index = function(g, k)
    return squareFields(g, k, rawget(g, "x"), rawget(g, "z")) or gridMethods[k]
end
gridMeta.__eq = function(a, b) return a.x == b.x and a.z == b.z and a.level == b.level end
gridMeta.__tostring = function(g) return ("CoordGrid(%d, %d, %d)"):format(g.level, g.x, g.z) end
fineMeta.__index = function(f, k)
    if k == "position" then return game.Vector3.new(rawget(f, "x"), rawget(f, "y"), rawget(f, "z")) end
    return squareFields(f, k, math.floor(rawget(f, "x") / FINE), math.floor(rawget(f, "z") / FINE)) or fineMethods[k]
end
fineMeta.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z and a.level == b.level end
function gridMethods.ToCoordFine(g, fromCentre)
    local half = fromCentre and FINE // 2 or 0
    return fine(g.level, g.x * FINE + half, 0, g.z * FINE + half)
end
-- level, x, z bits [inferred]
function gridMethods.ToPacked(g)
    return (g.level << 28) | (g.x << 14) | g.z
end
function fineMethods.ToCoordGrid(f)
    return grid(f.level, math.floor(f.x / FINE), math.floor(f.z / FINE))
end
local function isGrid(v) return getmetatable(v) == gridMeta end
local function isFine(v) return getmetatable(v) == fineMeta end
game.CoordGrid = {
    new = function(a, b, c, d, e)
        if isGrid(a) then return grid(a.level, a.x, a.z) end
        if isFine(a) then return a:ToCoordGrid() end
        if b == nil then return grid(a >> 28, (a >> 14) & 0x3FFF, a & 0x3FFF) end
        if type(b) == "table" then return grid(a, math.floor(b.x / FINE), math.floor(b.z / FINE)) end
        return grid(a, b * SQUARE + (d or 0), c * SQUARE + (e or 0))
    end,
    FromCoordFine = function(f) return f:ToCoordGrid() end,
}
-- CoordGrid._0_50_50_32_32 [docs]
setmetatable(game.CoordGrid, {
    __index = function(_, k)
        local l, mx, mz, lx, lz = tostring(k):match("^_(%d+)_(%d+)_(%d+)_(%d+)_(%d+)$")
        if l then return grid(tonumber(l), tonumber(mx) * SQUARE + tonumber(lx), tonumber(mz) * SQUARE + tonumber(lz)) end
    end,
})
game.CoordFine = {
    new = function(a, b, c, d)
        if isFine(a) then return fine(a.level, a.x, a.y, a.z) end
        if isGrid(a) then return a:ToCoordFine(b) end
        if type(b) == "table" then return fine(a, b.x, b.y, b.z) end
        if d == nil then return fine(a, b, 0, c) end
        return fine(a, b, c, d)
    end,
    FromCoordGrid = function(g, fromCentre) return g:ToCoordFine(fromCentre) end,
}


return { FINE = FINE, grid = grid }
