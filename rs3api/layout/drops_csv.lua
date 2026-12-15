-- usage: lua54 drops_csv.lua <page or file.lua> <kills> [players] [seed] [profile] [version] [team] [rank]
-- prints every simulated drop as CSV: player, kill, item, obj, quantity, noted

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local drops = dofile(HERE .. "drops.lua")

local target, kills = arg[1], tonumber(arg[2])
if not target or not kills then
    io.stderr:write("usage: lua54 drops_csv.lua <page or file.lua> <kills> [players] [seed] [profile] [version] [team] [rank]\n")
    os.exit(2)
end
local path = target:match("%.lua$") and target or (HERE .. "../../data/client/drops/" .. target .. ".lua")
local rows = drops.loot({ data = drops.load(path), kills = kills, players = tonumber(arg[3]) or 1,
    seed = tonumber(arg[4]) or 1, profile = arg[5], version = arg[6], team = tonumber(arg[7]),
    rank = tonumber(arg[8]) })
io.write(drops.csv(rows))
