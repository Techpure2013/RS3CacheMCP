-- the player on the map: a route taken on the server tick, a tile a tick, the model gliding after
local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local walker = dofile(HERE .. "walker.lua")

local pass, fail = 0, 0
local function eq(got, want, label)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL " .. label .. "\n  got  " .. tostring(got) .. "\n  want " .. tostring(want))
    end
end

local asked = nil
-- straight paths east
local w = walker.new({ level = 0, x = 3200, z = 3200, need = function(kind, level, text)
    asked = text
    local x0, z0, x1 = text:match("^(%d+),(%d+),(%d+)")
    local out = {}
    for x = tonumber(x0), tonumber(x1) do
        out[#out + 1] = { x, tonumber(z0) }
    end
    return out
end })

eq(w:walkTo(3204, 3200), 4, "a walk asks the host and counts its steps")
eq(asked, "3200,3200,3204,3200", "from the tile the player stands on")
eq(w:entity("P").routeEnd.x, 3204, "the route shows at once")
eq(w:entity("P").coordGrid.x, 3200, "but nobody moves before a server tick")

local function logic(n)
    for _ = 1, n do
        w:logicTick()
    end
end
w:serverTick()
logic(14)
eq(w:entity("P").coordGrid.x, 3200, "short of half a tick the model is still on its tile")
logic(2)
eq(w:entity("P").coordGrid.x, 3201, "past half way it stands on the next")
logic(14)
eq(w:entity("P").position.x, 3201 * 512 + 256, "a walked tick is one tile")
logic(30)
eq(w:entity("P").coordGrid.x, 3201, "and the model never passes the server")

eq(w:walkTo(3204, 3200, true), 3, "a new walk starts where the model stands")
w:serverTick()
logic(30)
eq(w:entity("P").coordGrid.x, 3203, "running covers two tiles a tick")
eq(w:moving(), true, "with a tile to go it is still moving")
w:serverTick()
logic(30)
eq(w:entity("P").coordGrid.x, 3204, "and stops at the end")
eq(w:moving(), false, "standing still")
eq(#w:entity("P").route, 1, "a standing player's route is its own tile")
eq(w:entity("P").coordGrid.ToPacked(), (0 << 28) | (3204 << 14) | 3200, "packed as level, x, z")

w:walkTo(3210, 3200)
w:place(3205, 3228, 1)
local up = w:entity("P").coordGrid
eq(("%d %d %d %s"):format(up.level, up.x, up.z, w:moving()), "1 3205 3228 false",
    "place moves at once and drops the walk")

print(("walker: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
