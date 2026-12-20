-- Run 21 rows: player, keyboard, mouse, world, coords, camera, maths
-- Entities are found again inside every call: a kept handle dangles.
-- Other players' names and your tracking id never reach the save.

local ways = require("ways")

local client = {}

local out = ways.outcome
local ROOF = "apicheck:roof"

-- cleanup undoes only what a step did
local roofAdded = false

local function addRoof(...)
    roofAdded = true
    return World.RemoveRoof.Add(...)
end

function client.clear()
    if roofAdded then
        World.RemoveRoof.Remove(ROOF)
        roofAdded = false
    end
end

local function vec(v)
    if v == nil then return "nil" end
    return ("%.3g,%.3g,%.3g%s"):format(v.x, v.y, v.z or 0, v.w and (",%.3g"):format(v.w) or "")
end

local function tile(c) return c and ("%d,%d,%d"):format(c.x, c.z, c.level) or "nil" end

-- n calls of fn in a frame
local function times(fn, ...)
    local args = table.pack(...)
    return function()
        return function(n)
            for _ = 1, n do fn(table.unpack(args, 1, args.n)) end
        end
    end
end

-- a no-argument read
local function reader(api, fn, show)
    return { api = api, run = 21,
        answer = { { "as it is now", function() return (show or out)(fn) end } },
        refuse = { { "an extra argument, \"x\"", function() return out(function() return fn("x") end) end } },
        limit = times(fn),
    }
end

local function here() return Player.GetEntity().coordGrid end

-- skill ids FromID names, once
local skillList
local function skills()
    if not skillList then
        skillList = {}
        for id = 0, 63 do
            local ok, name = pcall(SkillType.FromID, id)
            if not ok or name == nil then break end
            skillList[#skillList + 1] = id
        end
    end
    return skillList
end

local me = {
    reader("Player.IsAvailable", Player.IsAvailable),
    reader("Player.GetCombatLevel", Player.GetCombatLevel),
    reader("Player.GetRunEnergy", Player.GetRunEnergy),
    reader("Player.GetWeight", Player.GetWeight),
    { api = "Player.GetTrackingID", run = 21,
        answer = { { "nil or a number (value not saved)", function() return type(Player.GetTrackingID()) end } },
        refuse = { { "an extra argument", function() return type(Player.GetTrackingID("x")) end } },
        limit = times(Player.GetTrackingID),
    },
    { api = "Player.GetEntity", run = 21,
        refuse = { { "an extra argument", function() return tile(Player.GetEntity("x").coordGrid) end } },
        limit = times(Player.GetEntity),
        ways = { { what = "my tile read 10 times in a frame", ways = {
            { "Player.GetEntity each time", "Player.GetEntity", function()
                return function()
                    for _ = 1, 10 do local _ = Player.GetEntity().coordGrid end
                end
            end },
            { "the entity held for the frame", "Player.GetEntity", function()
                return function()
                    local e = Player.GetEntity()
                    for _ = 1, 10 do local _ = e.coordGrid end
                end
            end },
            { "the tile held for the frame", "Player.GetEntity", function()
                return function()
                    local c = Player.GetEntity().coordGrid
                    for _ = 1, 10 do local _ = c.x end
                end
            end },
            { "PlayerList.Self each time", "PlayerList.Self", function()
                return function()
                    for _ = 1, 10 do local _ = PlayerList.Self().coordGrid end
                end
            end },
        } } },
    },
    { api = "Player.GetLevelGameplay", run = 21,
        answer = { { "Attack: gameplay, capped, uncapped; xp capped, uncapped", function()
            local s = SkillType.ATTACK
            return ("%d %d %d; %d %d"):format(Player.GetLevelGameplay(s), Player.GetLevelCapped(s), Player.GetLevelUncapped(s),
                Player.GetXPCapped(s), Player.GetXPUncapped(s))
        end } },
        refuse = { { "skill 999", function() return Player.GetLevelGameplay(999) end } },
        limit = times(Player.GetLevelGameplay, 0),
    },
    { api = "Player.GetLevelGameplay", run = 23,
        answer = { { "SkillType.FromID: ids that name a skill, first and last", function()
            local list = skills()
            local last = list[#list]
            return ("%d skills; 0 %s, %s %s"):format(#list, tostring(SkillType.FromID(0)), tostring(last),
                tostring(last and SkillType.FromID(last)))
        end } },
        ways = { { what = "every skill's level read", ways = {
            { "GetLevelGameplay", "Player.GetLevelGameplay", function()
                return function()
                    for _, s in ipairs(skills()) do Player.GetLevelGameplay(s) end
                end
            end },
            { "GetLevelUncapped", "Player.GetLevelUncapped", function()
                return function()
                    for _, s in ipairs(skills()) do Player.GetLevelUncapped(s) end
                end
            end },
            { "GetLevelCapped", "Player.GetLevelCapped", function()
                return function()
                    for _, s in ipairs(skills()) do Player.GetLevelCapped(s) end
                end
            end },
            { "GetXPUncapped", "Player.GetXPUncapped", function()
                return function()
                    for _, s in ipairs(skills()) do Player.GetXPUncapped(s) end
                end
            end },
            { "GetXPCapped", "Player.GetXPCapped", function()
                return function()
                    for _, s in ipairs(skills()) do Player.GetXPCapped(s) end
                end
            end },
        } } },
    },
    { api = "Player.GetLevelUncapped", run = 21, limit = times(Player.GetLevelUncapped, 0) },
    { api = "Player.GetLevelCapped", run = 21, limit = times(Player.GetLevelCapped, 0) },
    { api = "Player.GetXPUncapped", run = 21, limit = times(Player.GetXPUncapped, 0) },
    { api = "Player.GetXPCapped", run = 21, limit = times(Player.GetXPCapped, 0) },
    { api = "PlayerList.Self", run = 21,
        answer = { { "my uid matches GetEntity's; name the same (not saved)", function()
            local a, b = PlayerList.Self(), Player.GetEntity()
            return ("%s %s"):format(tostring(a.uid == b.uid), tostring(a.displayName == b.displayName))
        end } },
        refuse = { { "an extra argument", function() return type(PlayerList.Self("x")) end } },
        limit = times(PlayerList.Self),
    },
    { api = "PlayerList.All", run = 21,
        answer = { { "how many here", function() return #PlayerList.All() end } },
        refuse = { { "an extra argument", function() return #PlayerList.All("x") end } },
        limit = times(PlayerList.All), at = { 10, 100 },
    },
    { api = "PlayerList.ByDistance", run = 21,
        answer = { { "within 0, 10, 30: how many", function()
            local c = here()
            return ("%d %d %d"):format(#PlayerList.ByDistance(c, 0), #PlayerList.ByDistance(c, 10), #PlayerList.ByDistance(c, 30))
        end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do PlayerList.ByDistance(c, 30) end
            end
        end,
        at = { 10, 100 },
    },
    { api = "PlayerList.ByName", run = 21,
        answer = { { "my own name: found, is me", function()
            local found = PlayerList.ByName(Player.GetEntity().displayName)
            return ("%d %s"):format(#found, tostring(found[1] and found[1].uid == Player.GetEntity().uid))
        end } },
        limit = function()
            local name = Player.GetEntity().displayName
            return function(n)
                for _ = 1, n do PlayerList.ByName(name) end
            end
        end,
        at = { 10, 100 },
    },
    { api = "PlayerList.ByUID", run = 21,
        answer = { { "my uid: is me; uid 0", function()
            local found = PlayerList.ByUID(Player.GetEntity().uid)
            return ("%s; %d"):format(tostring(found[1] and found[1].uid == Player.GetEntity().uid), #PlayerList.ByUID(0))
        end } },
        limit = function()
            local uid = Player.GetEntity().uid
            return function(n)
                for _ = 1, n do PlayerList.ByUID(uid) end
            end
        end,
        at = { 10, 100 },
    },
}

local keys = {
    reader("Keyboard.IsAvailable", Keyboard.IsAvailable),
    reader("Keyboard.IsBlocked", Keyboard.IsBlocked),
    reader("Keyboard.IsAltDown", Keyboard.IsAltDown),
    reader("Keyboard.IsShiftDown", Keyboard.IsShiftDown),
    reader("Keyboard.IsControlDown", Keyboard.IsControlDown),
    reader("Keyboard.IsMetaDown", Keyboard.IsMetaDown),
    { api = "Keyboard.GetGameKeysDown", run = 21,
        answer = { { "nothing held", function() return #Keyboard.GetGameKeysDown() end } },
        refuse = { { "an extra argument", function() return #Keyboard.GetGameKeysDown("x") end } },
        limit = times(Keyboard.GetGameKeysDown),
        ways = { { what = "is shift down", ways = {
            { "IsShiftDown", "Keyboard.IsShiftDown", function() return function() return Keyboard.IsShiftDown() end end },
            { "IsGameKeyDown(SHIFT)", "Keyboard.IsGameKeyDown", function()
                return function() return Keyboard.IsGameKeyDown(GameKey.SHIFT) end
            end },
            { "GetGameKeysDown, then looked for", "Keyboard.GetGameKeysDown", function()
                return function()
                    for _, k in ipairs(Keyboard.GetGameKeysDown()) do
                        if k == GameKey.SHIFT then return true end
                    end
                end
            end },
        } } },
    },
    { api = "Keyboard.IsGameKeyDown", run = 21,
        answer = { { "SHIFT now", function() return Keyboard.IsGameKeyDown(GameKey.SHIFT) end } },
        refuse = { { "a key that isn't one, 9999", function() return Keyboard.IsGameKeyDown(9999) end } },
        limit = function()
            local k = GameKey.SHIFT
            return function(n)
                for _ = 1, n do Keyboard.IsGameKeyDown(k) end
            end
        end,
    },
    reader("Mouse.IsAvailable", Mouse.IsAvailable),
    reader("Mouse.GetX", Mouse.GetX),
    reader("Mouse.GetY", Mouse.GetY),
    { api = "Mouse.GetPosition", run = 21,
        answer = { { "now, and GetX, GetY", function()
            local p = Mouse.GetPosition()
            return ("%s; %s %s"):format(p and ("%g,%g"):format(p.x, p.y) or "nil", tostring(Mouse.GetX()), tostring(Mouse.GetY()))
        end } },
        refuse = { { "an extra argument", function() return out(function() return Mouse.GetPosition("x") end) end } },
        limit = times(Mouse.GetPosition),
        ways = { { what = "the mouse x and y read", ways = {
            { "GetPosition", "Mouse.GetPosition", function()
                return function()
                    local p = Mouse.GetPosition()
                    return p and p.x, p and p.y
                end
            end },
            { "GetX and GetY", "Mouse.GetX, Mouse.GetY", function()
                return function() return Mouse.GetX(), Mouse.GetY() end
            end },
        } } },
    },
}

local world = {
    reader("World.IsAvailable", World.IsAvailable),
    reader("World.IsRegion", World.IsRegion),
    reader("World.IsMembers", World.IsMembers),
    reader("World.GetPing", World.GetPing),
    reader("World.GetRebootTimer", World.GetRebootTimer),
    reader("World.GetMapSquareBounds", World.GetMapSquareBounds, function(fn)
        return out(function()
            local a, b, c, d = fn()
            if type(a) == "table" or type(a) == "userdata" then return vec(a), vec(b) end
            return a, b, c, d
        end)
    end),
    { api = "World.GetGroundHeight", run = 21,
        answer = { { "under me, in fine units; with the level wrong", function()
            local e = Player.GetEntity()
            local c, p = e.coordGrid, e.position
            return ("%s; my y %g; level+1 %s"):format(out(function() return World.GetGroundHeight(c.level, p.x, p.z) end), p.y,
                out(function() return World.GetGroundHeight(c.level + 1, p.x, p.z) end))
        end } },
        limit = function()
            local e = Player.GetEntity()
            local level, x, z = e.coordGrid.level, e.position.x, e.position.z
            return function(n)
                for i = 1, n do World.GetGroundHeight(level, x + i % 64 * 512, z) end
            end
        end,
        ways = { { what = "100 tile heights round me", ways = {
            { "GetGroundHeight each", "World.GetGroundHeight", function()
                local e = Player.GetEntity()
                local level, x, z = e.coordGrid.level, e.position.x, e.position.z
                return function()
                    for i = 0, 99 do World.GetGroundHeight(level, x + i % 10 * 512, z + i // 10 * 512) end
                end
            end },
            { "read once, kept in Lua", "World.GetGroundHeight", function()
                local e = Player.GetEntity()
                local level, x, z = e.coordGrid.level, e.position.x, e.position.z
                local kept = {}
                for i = 0, 99 do kept[i] = World.GetGroundHeight(level, x + i % 10 * 512, z + i // 10 * 512) end
                return function()
                    for i = 0, 99 do local _ = kept[i] end
                end
            end },
        } } },
    },
    { api = "World.GetRegionSourceForCoordGrid", run = 21,
        answer = { { "my tile", function() return out(function() return tile(World.GetRegionSourceForCoordGrid(here())) end) end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do World.GetRegionSourceForCoordGrid(c) end
            end
        end,
    },
    { api = "World.RemoveRoof.Add", run = 21,
        answer = { { "my tile added, then removed", function()
            local a = out(function() return addRoof(ROOF, here()) end)
            local r = out(function() return World.RemoveRoof.Remove(ROOF) end)
            return a .. "; " .. r
        end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do
                    addRoof(ROOF, c)
                    World.RemoveRoof.Remove(ROOF)
                end
            end
        end,
        at = { 10, 100 },
        limitApis = "World.RemoveRoof.Add, World.RemoveRoof.Remove",
        limitWhat = "an add and a remove, pairs in one frame",
    },
    { api = "World.RemoveRoof.Remove", run = 21,
        answer = { { "a range added, removed", function()
            local c = here()
            local far = CoordGrid.new(c.level, c.mapSquareX, c.mapSquareZ, 63, 63)
            return out(function() return addRoof(ROOF, c, far) end) .. "; "
                .. out(function() return World.RemoveRoof.Remove(ROOF) end)
        end } },
        refuse = { { "a name never added", function() return out(function() return World.RemoveRoof.Remove("apicheck:never") end) end } },
    },
}

--
-- coords and the camera
--

local coords = {
    { api = "CoordGrid.new", run = 21,
        answer = { { "(packed of mine), (level, squares, locals), (a copy): tiles", function()
            local c = here()
            return ("%s; %s; %s"):format(tile(CoordGrid.new(c:ToPacked())),
                tile(CoordGrid.new(c.level, c.mapSquareX, c.mapSquareZ, c.localX, c.localZ)), tile(CoordGrid.new(c)))
        end } },
        limit = function()
            local c = here()
            local level, sx, sz = c.level, c.mapSquareX, c.mapSquareZ
            return function(n)
                for i = 1, n do CoordGrid.new(level, sx, sz, i % 64, 0) end
            end
        end,
        ways = { { what = "a tile made", ways = {
            { "(level, squares, locals)", "CoordGrid.new", function()
                local c = here()
                local level, sx, sz = c.level, c.mapSquareX, c.mapSquareZ
                return function(n) return CoordGrid.new(level, sx, sz, n % 64, 0) end
            end },
            { "(packed)", "CoordGrid.new", function()
                local packed = here():ToPacked()
                return function() return CoordGrid.new(packed) end
            end },
            { "x, z, level in a Lua table", "CoordGrid.new", function()
                return function(n) return { x = n % 64, z = 0, level = 0 } end
            end },
        } } },
    },
    { api = "CoordGrid#ToPacked", run = 21,
        answer = { { "mine, and back through CoordGrid.new", function()
            local c = here()
            local p = c:ToPacked()
            return ("%s; back %s"):format(tostring(math.type(p)), tostring(tile(CoordGrid.new(p)) == tile(c)))
        end } },
        refuse = { { "an extra argument", function() return math.type(here():ToPacked("x")) end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do c:ToPacked() end
            end
        end,
    },
    { api = "CoordGrid#ToCoordFine", run = 21,
        answer = { { "mine, from the centre and from the corner", function()
            local c = here()
            return ("%s; %s"):format(vec(c:ToCoordFine(true)), vec(c:ToCoordFine(false)))
        end } },
        refuse = { { "no argument", function() return vec(here():ToCoordFine()) end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do c:ToCoordFine(true) end
            end
        end,
    },
    { api = "CoordFine.new", run = 21,
        answer = { { "(level, x, z), (level, x, y, z), (my tile, centre): x y z", function()
            local c = here()
            return ("%s; %s; %s"):format(vec(CoordFine.new(0, 1000, 2000)), vec(CoordFine.new(0, 1000, 50, 2000)),
                vec(CoordFine.new(c, true)))
        end } },
        limit = times(CoordFine.new, 0, 1000, 50, 2000),
        ways = { { what = "a fine point made", ways = {
            { "CoordFine.new(level, x, y, z)", "CoordFine.new", function()
                return function(n) return CoordFine.new(0, n, 0, n) end
            end },
            { "CoordFine.FromCoordGrid", "CoordFine.FromCoordGrid", function()
                local c = here()
                return function() return CoordFine.FromCoordGrid(c, true) end
            end },
            { "CoordGrid:ToCoordFine", "CoordGrid#ToCoordFine", function()
                local c = here()
                return function() return c:ToCoordFine(true) end
            end },
        } } },
    },
    { api = "CoordFine.FromCoordGrid", run = 21,
        answer = { { "mine, centre", function() return vec(CoordFine.FromCoordGrid(here(), true)) end } },
        limit = function()
            local c = here()
            return function(n)
                for _ = 1, n do CoordFine.FromCoordGrid(c, true) end
            end
        end,
    },
    { api = "CoordFine#ToCoordGrid", run = 21,
        answer = { { "my position back to a tile, and CoordGrid.FromCoordFine", function()
            local e = Player.GetEntity()
            local f = CoordFine.new(e.coordGrid.level, e.position)
            return ("%s %s; mine %s"):format(tile(f:ToCoordGrid()), tile(CoordGrid.FromCoordFine(f)), tile(e.coordGrid))
        end } },
        refuse = { { "an extra argument", function() return tile(CoordFine.new(0, 1000, 2000):ToCoordGrid("x")) end } },
        limit = function()
            local f = CoordFine.new(0, 1000, 2000)
            return function(n)
                for _ = 1, n do f:ToCoordGrid() end
            end
        end,
    },
    { api = "CoordGrid.FromCoordFine", run = 21,
        answer = { { "(0, 1000, 2000)", function() return tile(CoordGrid.FromCoordFine(CoordFine.new(0, 1000, 2000))) end } },
        limit = function()
            local f = CoordFine.new(0, 1000, 2000)
            return function(n)
                for _ = 1, n do CoordGrid.FromCoordFine(f) end
            end
        end,
    },
    reader("Camera.IsAvailable", Camera.IsAvailable),
    { api = "Camera.GetPosition", run = 21,
        answer = { { "position, focus, and the distance between", function()
            local a, b = Camera.GetPosition(), Camera.GetFocusPosition()
            local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
            return ("%s; %s; %.0f"):format(vec(a), vec(b), math.sqrt(dx * dx + dy * dy + dz * dz))
        end } },
        refuse = { { "an extra argument", function() return vec(Camera.GetPosition("x")) end } },
    },
    { api = "Camera.GetFocusPosition", run = 21,
        answer = { { "against my position", function()
            return ("%s; me %s"):format(vec(Camera.GetFocusPosition()), vec(Player.GetEntity().position))
        end } },
        refuse = { { "an extra argument", function() return vec(Camera.GetFocusPosition("x")) end } },
        limit = times(Camera.GetFocusPosition),
    },
    { api = "ScreenConvert.CoordGridToScreen", run = 21,
        answer = { { "my tile at heights 0 and 200, and a tile 100 away", function()
            local c = here()
            local farTile = CoordGrid.new(c.level, c.mapSquareX + 2, c.mapSquareZ, c.localX, c.localZ)
            local function s(v) return v and ("%.0f,%.0f"):format(v.x, v.y) or "off" end
            return ("%s %s; far %s"):format(s(ScreenConvert.CoordGridToScreen(c, 0)), s(ScreenConvert.CoordGridToScreen(c, 200)),
                s(ScreenConvert.CoordGridToScreen(farTile, 0)))
        end } },
        ways = { { what = "my tile on screen", ways = {
            { "CoordGridToScreen", "ScreenConvert.CoordGridToScreen", function()
                local c = here()
                return function() return ScreenConvert.CoordGridToScreen(c, 0) end
            end },
            { "CoordFineToScreen", "ScreenConvert.CoordFineToScreen", function()
                local f = here():ToCoordFine(true)
                return function() return ScreenConvert.CoordFineToScreen(f, 0) end
            end },
            { "Vector3ToScreen", "ScreenConvert.Vector3ToScreen", function()
                local p = Player.GetEntity().position
                return function() return ScreenConvert.Vector3ToScreen(p) end
            end },
        } } },
    },
    { api = "ScreenConvert.CoordFineToScreen", run = 21,
        answer = { { "my position, height 0", function()
            local e = Player.GetEntity()
            local v = ScreenConvert.CoordFineToScreen(CoordFine.new(e.coordGrid.level, e.position), 0)
            return v and ("%.0f,%.0f"):format(v.x, v.y) or "off"
        end } },
        limit = function()
            local f = here():ToCoordFine(true)
            return function(n)
                for _ = 1, n do ScreenConvert.CoordFineToScreen(f, 0) end
            end
        end,
    },
    { api = "ScreenConvert.Vector3ToScreen", run = 21,
        answer = { { "my position, and one far below the map", function()
            local p = Player.GetEntity().position
            local function s(v) return v and ("%.0f,%.0f"):format(v.x, v.y) or "off" end
            return ("%s; %s"):format(s(ScreenConvert.Vector3ToScreen(p)), s(ScreenConvert.Vector3ToScreen(Vector3.new(p.x, -100000, p.z))))
        end } },
    },
    { api = "ScreenConvert.ScreenToCoordGrid", run = 21,
        answer = { { "my tile's screen point back, with and without the level", function()
            local c = here()
            local v = ScreenConvert.CoordGridToScreen(c, 0)
            if not v then return "my tile is off screen" end
            return ("%s %s; mine %s"):format(tile(ScreenConvert.ScreenToCoordGrid(v.x, v.y)),
                tile(ScreenConvert.ScreenToCoordGrid(v.x, v.y, c.level)), tile(c))
        end } },
    },
    { api = "ScreenConvert.ScreenToCoordFine", run = 21,
        answer = { { "screen 400,300 and -50,-50", function()
            return ("%s; %s"):format(vec(ScreenConvert.ScreenToCoordFine(400, 300)), vec(ScreenConvert.ScreenToCoordFine(-50, -50)))
        end } },
        limit = times(ScreenConvert.ScreenToCoordFine, 400, 300), at = { 100, 1000 },
    },
}

--
-- ground stacks, op cursors, models
--

-- the first stack here, found now
local function withStack(fn)
    return function()
        local s = ObjStackList.All()[1]
        if not s then return "no stack on the ground here" end
        return fn(s)
    end
end

local things = {
    { api = "ObjStackEntity#GetEntry", run = 21,
        -- counts from 1, run 19 saw 0 refused
        answer = { { "the first stack here: size; entry 1 id, count", withStack(function(s)
            local e = s:GetEntry(1)
            return ("%d; %d x%d"):format(s.stackSize, e.configID, e.count)
        end) } },
        refuse = { { "entry 0, 99 and -1", withStack(function(s)
            return out(function() return s:GetEntry(0).configID end) .. "; " .. out(function() return s:GetEntry(99).configID end)
                .. "; " .. out(function() return s:GetEntry(-1).configID end)
        end) } },
        limit = function()
            return function(n)
                local s = ObjStackList.All()[1]
                if not s then return end
                for _ = 1, n do s:GetEntry(1) end
            end
        end,
    },
    { api = "ObjStackEntity#HasObjID", run = 21,
        answer = { { "entry 1's id, by id and by config; id 1", withStack(function(s)
            local e = s:GetEntry(1)
            return ("%s %s %s"):format(tostring(s:HasObjID(e.configID)), tostring(s:HasObj(e.config)), tostring(s:HasObjID(1)))
        end) } },
        refuse = { { "a string", withStack(function(s) return out(function() return s:HasObjID("x") end) end) } },
        limit = function()
            return function(n)
                local s = ObjStackList.All()[1]
                if not s then return end
                for _ = 1, n do s:HasObjID(995) end
            end
        end,
    },
    { api = "Loc#GetModelIDs", run = 21,
        answer = { { "loc 4615 for CENTREPIECE_STRAIGHT and WALL_STRAIGHT", function()
            local l = config.Loc.FromID(4615)
            local function ids(shape) return out(function() return l:GetModelIDs(shape) end) end
            return ("%s; %s"):format(ids(LocShapeType.CENTREPIECE_STRAIGHT), ids(LocShapeType.WALL_STRAIGHT))
        end } },
        refuse = { { "shape 99", function() return config.Loc.FromID(4615):GetModelIDs(99) end } },
        limit = function()
            local l = config.Loc.FromID(4615)
            return function(n)
                for _ = 1, n do l:GetModelIDs(LocShapeType.CENTREPIECE_STRAIGHT) end
            end
        end,
    },
    { api = "NPC#GetOpCursor", run = 21,
        answer = { { "BURTHORPE_MAN3 ops 1 to 5", function()
            local n, got = config.NPC.BURTHORPE_MAN3, {}
            for i = 1, 5 do got[i] = out(function() return n:GetOpCursor(i) end) end
            return table.concat(got, "; ")
        end } },
        refuse = { { "op 0 and 99", function()
            local n = config.NPC.BURTHORPE_MAN3
            return out(function() return n:GetOpCursor(0) end) .. "; " .. out(function() return n:GetOpCursor(99) end)
        end } },
    },
    { api = "Loc#GetOpCursor", run = 21,
        answer = { { "loc 4615 ops 1 to 5", function()
            local l, got = config.Loc.FromID(4615), {}
            for i = 1, 5 do got[i] = out(function() return l:GetOpCursor(i) end) end
            return table.concat(got, "; ")
        end } },
        refuse = { { "op 99", function() return out(function() return config.Loc.FromID(4615):GetOpCursor(99) end) end } },
    },
    { api = "Obj#GetGroundOpCursor", run = 21,
        answer = { { "AIDE_SHORTSWORD ground and interface ops 1 to 3", function()
            local o, got = config.Obj.AIDE_SHORTSWORD, {}
            for i = 1, 3 do
                got[#got + 1] = out(function() return o:GetGroundOpCursor(i) end)
                got[#got + 1] = out(function() return o:GetInterfaceOpCursor(i) end)
            end
            return table.concat(got, "; ")
        end } },
        refuse = { { "op 99", function() return out(function() return config.Obj.AIDE_SHORTSWORD:GetGroundOpCursor(99) end) end } },
    },
    { api = "Obj#GetInterfaceOpCursor", run = 21,
        refuse = { { "op 99", function() return out(function() return config.Obj.AIDE_SHORTSWORD:GetInterfaceOpCursor(99) end) end } },
    },
}

--
-- maths
--

local function v3(x, y, z) return Vector3.new(x, y, z) end

-- vectors, rects and boxes by their fields
local function described(v)
    if type(v) ~= "userdata" then return ways.plain(v) end
    local ok, s = pcall(function()
        if v.width ~= nil then return ("rect %g,%g %gx%g"):format(v.x, v.y, v.width, v.height) end
        if v.minimum ~= nil then return ("box %s..%s"):format(vec(v.minimum), vec(v.maximum)) end
        return vec(v)
    end)
    return ok and s or "an object"
end

local function results(ok, ...)
    if not ok then return "error: " .. tostring((...)) end
    local list = {}
    for i = 1, select("#", ...) do list[i] = described((select(i, ...))) end
    return #list > 0 and table.concat(list, ", ") or "nothing back"
end

-- answer, wrong argument, cost
local function method(api, make, call, what)
    return { api = api, run = 21,
        answer = { { what, function()
            local value = make()
            return results(pcall(call, value)) .. "; after " .. described(value)
        end } },
        refuse = { { "a string where the argument goes", function() return results(pcall(call, make(), "x")) end } },
        limit = function()
            local value = make()
            return function(n)
                for _ = 1, n do call(value) end
            end
        end,
    }
end

local function box() return AABB.new(v3(0, 0, 0), v3(10, 10, 10)) end
local function rect() return Rect.new(0, 0, 10, 10) end
local function quarter() return Quaternion.fromYawPitchRoll(math.pi / 2, 0, 0) end

local MATHS = {
    method("Vector#Abs", function() return v3(-1.5, 2, -3) end, function(v) return v:Abs() end, "(-1.5, 2, -3)"),
    method("Vector#Ceil", function() return v3(-1.5, 2.2, -3.7) end, function(v) return v:Ceil() end, "(-1.5, 2.2, -3.7)"),
    method("Vector#Floor", function() return v3(-1.5, 2.2, -3.7) end, function(v) return v:Floor() end, "(-1.5, 2.2, -3.7)"),
    method("Vector#Dot", function() return v3(1, 2, 3) end, function(v, other) return v:Dot(other == nil and v3(4, 5, 6) or other) end, "(1,2,3).(4,5,6)"),
    method("Vector#Max", function() return v3(1, 5, 3) end, function(v, o) return v:Max(o == nil and v3(4, 2, 6) or o) end, "(1,5,3) with (4,2,6)"),
    method("Vector#Min", function() return v3(1, 5, 3) end, function(v, o) return v:Min(o == nil and v3(4, 2, 6) or o) end, "(1,5,3) with (4,2,6)"),
    method("Vector#Normalise", function() return v3(0, 0, 0) end, function(v) return v:Normalise() end, "the zero vector"),
    method("Vector3#Cross", function() return v3(1, 0, 0) end, function(v, o) return v:Cross(o == nil and v3(0, 1, 0) or o) end, "x cross y"),
    method("Vector3#Rotate", function() return v3(1, 0, 0) end, function(v, q) return v:Rotate(q == nil and quarter() or q) end, "x by a quarter turn of yaw"),
    method("AABB#AddPosition", box, function(b, p) return b:AddPosition(p == nil and v3(20, 5, 5) or p) end, "0..10 with (20,5,5)"),
    method("AABB#AddAABB", box, function(b, o) return b:AddAABB(o == nil and AABB.new(v3(-5, -5, -5), v3(1, 1, 1)) or o) end, "0..10 with -5..1"),
    method("AABB#GetClosestPosition", box, function(b, p) return b:GetClosestPosition(p == nil and v3(20, 5, -3) or p) end, "to (20,5,-3)"),
    method("AABB#GetFurthestPosition", box, function(b, p) return b:GetFurthestPosition(p == nil and v3(20, 5, -3) or p) end, "from (20,5,-3)"),
    method("AABB#GetDistanceToPosition", box, function(b, p) return b:GetDistanceToPosition(p == nil and v3(20, 5, 5) or p) end, "to (20,5,5)"),
    method("AABB#GetCorner", box, function(b, c) return b:GetCorner(c == nil and 0 or c) end, "corner 0"),
    method("AABB#Intersects", box, function(b, o) return b:Intersects(o == nil and AABB.new(v3(5, 5, 5), v3(15, 15, 15)) or o) end, "with 5..15"),
    method("AABB#IsInside", box, function(b, p) return b:IsInside(p == nil and v3(5, 5, 5) or p) end, "(5,5,5)"),
    method("AABB#Scale", box, function(b, s) return b:Scale(s == nil and v3(2, 2, 2) or s) end, "by 2"),
    method("AABB#ScaleFromCentre", box, function(b, s) return b:ScaleFromCentre(s == nil and v3(2, 2, 2) or s) end, "by 2 from the centre"),
    method("AABB#Translate", box, function(b, o) return b:Translate(o == nil and v3(1, 2, 3) or o) end, "by (1,2,3)"),
    method("Rect#Contains", rect, function(r, x) return r:Contains(x == nil and 5 or x, 5) end, "(5,5) in 0,0 10x10"),
    method("Rect#GetIntersection", rect, function(r, o) return r:GetIntersection(o == nil and Rect.new(5, 5, 10, 10) or o) end, "with 5,5 10x10"),
    method("Rect#GetUnion", rect, function(r, o) return r:GetUnion(o == nil and Rect.new(5, 5, 10, 10) or o) end, "with 5,5 10x10"),
    method("Rect#Grow", rect, function(r, h) return r:Grow(h == nil and 2 or h, 2) end, "by 2, 2"),
    method("Rect#Shrink", rect, function(r, h) return r:Shrink(h == nil and 2 or h, 2) end, "by 2, 2"),
    method("Rect#Intersects", rect, function(r, o) return r:Intersects(o == nil and Rect.new(20, 20, 5, 5) or o) end, "with 20,20 5x5"),
    method("Rect#Scale", rect, function(r, s) return r:Scale(s == nil and 2 or s) end, "by 2"),
    method("Rect#Translate", rect, function(r, x) return r:Translate(x == nil and 5 or x, 5) end, "by 5, 5"),
    method("Quaternion#rotateBy", quarter, function(q, o) return q:rotateBy(o == nil and quarter() or o) end, "a quarter turn by another"),
    method("Quaternion.fromMatrix", function() return Matrix33.rotationY(math.pi / 2) end,
        function(m) return Quaternion.fromMatrix(m) end, "from rotationY(pi/2)"),
    method("Matrix33.fromQuaternion", quarter, function(q) return Matrix33.fromQuaternion(q) end, "a quarter turn of yaw"),
}

-- constructors: limits, and ways against Lua tables
local function made(api, fn, ...)
    return { api = api, run = 21, limit = times(fn, ...) }
end

local news = {
    made("Vector2.new", Vector2.new, 1, 2), made("Rect.new", Rect.new, 0, 0, 10, 10),
    made("Matrix33.rotationY", Matrix33.rotationY, 1.5),
    made("Quaternion.fromYawPitchRoll", Quaternion.fromYawPitchRoll, 1, 0, 0),
    { api = "AABB.new", run = 21, limit = function()
        local a, b = v3(0, 0, 0), v3(1, 1, 1)
        return function(n)
            for _ = 1, n do AABB.new(a, b) end
        end
    end },
    { api = "Vector3.new", run = 21, limit = times(Vector3.new, 1, 2, 3),
        ways = { { what = "100 points offset by 1", ways = {
            { "Vector3.new each", "Vector3.new", function()
                return function(n)
                    for i = 1, 100 do Vector3.new(i, n, 0) end
                end
            end },
            { "a Lua table each", "Vector3.new", function()
                return function(n)
                    for i = 1, 100 do local _ = { x = i, y = n, z = 0 } end
                end
            end },
            { "100 kept, fields written", "Vector3.new", function()
                local kept = {}
                for i = 1, 100 do kept[i] = Vector3.new(i, 0, 0) end
                return function(n)
                    for i = 1, 100 do kept[i].y = n end
                end
            end },
        } } } },
    { api = "Vector4.new", run = 21, limit = times(Vector4.new, 1, 0, 0, 1),
        ways = { { what = "a part's colour flipped", ways = {
            { "Vector4.new each change", "Vector4.new", function(p)
                local r = ui.Rectangle.new(p)
                return function(n) r.colour = Vector4.new(n % 2, 0, 0, 1) end
            end },
            { "two Vector4s kept", "Vector4.new", function(p)
                local r, a, b = ui.Rectangle.new(p), Vector4.new(1, 0, 0, 1), Vector4.new(0, 0, 0, 1)
                return function(n) r.colour = n % 2 == 0 and a or b end
            end },
            { "rgba written", "Vector4.new", function(p)
                local r = ui.Rectangle.new(p)
                return function(n) r.rgba = n % 2 == 0 and 0xFF0000FF or 0x000000FF end
            end },
        } } } },
}

client.rows = {}
for _, list in ipairs({ me, keys, world, coords, things, MATHS, news }) do
    table.move(list, 1, #list, #client.rows + 1, client.rows)
end

return client
