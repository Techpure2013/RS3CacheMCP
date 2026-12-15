-- The drop simulation against sums worked by hand.
-- usage: lua54 drops_test.lua

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local drops = dofile(HERE .. "drops.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL  " .. name .. (detail and ("  " .. tostring(detail)) or ""))
    end
end

local function near(a, b, tol)
    return math.abs(a - b) <= tol
end

local function set(list)
    local out = {}
    for _, k in ipairs(list or {}) do
        out[k] = true
    end
    return out
end

local data = {
    page = "Test",
    versions = { [""] = { npcs = { 1 }, groups = {
        { kind = "always", lines = { { item = "Bones", p = 1, rolls = 1 } } },
        { kind = "preroll", lines = { { item = "Pre", p = 0.1, rolls = 1 } } },
        { kind = "main", lines = { { item = "A", p = 0.5, rolls = 1 }, { item = "B", p = 0.25, rolls = 1 } } },
        { kind = "single", lines = { { item = "Rare", p = 0.01, rolls = 1 } } },
    } } },
    profiles = { [""] = {
        wiki = { note = "the wiki's rates" },
        double = { note = "Rare at 2x", p = { 1, 0.1, 0.5, 0.25, 0.02 } },
        apart = { note = "main split", p = { 1, 0.1, 0.5, 0.25, 0.01 }, split = { 2 } },
    } },
}

local groups = drops.rolls(data, "", "wiki")
local chance = drops.chances(groups)
check("chances: the pre-roll holds back the main roll",
    near(chance.A, 0.45, 1e-12) and near(chance.B, 0.225, 1e-12) and near(chance.Pre, 0.1, 1e-12) and chance.Bones == 1,
    chance.A)

local one = drops.run({ data = data, kills = 1000, players = 2000, seed = 7 })
local two = drops.run({ data = data, kills = 1000, players = 2000, seed = 7 })
local same = true
for i, row in ipairs(one.rows) do
    if row.mean ~= two.rows[i].mean or row.firstUnlucky ~= two.rows[i].firstUnlucky then
        same = false
    end
end
check("a seeded run repeats exactly", same)

local by = {}
for _, row in ipairs(one.rows) do
    by[row.item] = row
end
check("means land on the expected counts",
    near(by.A.mean, 450, 2) and near(by.B.mean, 225, 1.5) and near(by.Pre.mean, 100, 1) and near(by.Rare.mean, 10, 0.4),
    by.A.mean .. " " .. by.Rare.mean)
check("always: every kill, first on kill 1, never dry",
    by.Bones.mean == 1000 and by.Bones.firstHalf == 1 and by.Bones.dryUnlucky == 0)
check("a 1/100 is had by kill 69 by half of players and by kill 459 by 99 in 100, as the geometric sums say",
    near(by.Rare.firstHalf, 69, 8) and near(by.Rare.firstUnlucky, 459, 70), by.Rare.firstHalf .. " " .. by.Rare.firstUnlucky)

math.randomseed(3)
local got = drops.player(groups, 20000)
local pre, a = set(got.Pre), set(got.A)
local clash, cut = 0, 0
for _, k in ipairs(got.B or {}) do
    if a[k] then clash = clash + 1 end
    if pre[k] then cut = cut + 1 end
end
for k in pairs(a) do
    if pre[k] then cut = cut + 1 end
end
check("one roll gives one item, and a pre-roll kill has no main drop", clash == 0 and cut == 0, clash .. " " .. cut)

local apart = drops.player(drops.rolls(data, "", "apart"), 20000)
local sa, both = set(apart.A), 0
for _, k in ipairs(apart.B or {}) do
    if sa[k] then both = both + 1 end
end
check("a split roll lets its items land on one kill", both > 0, both)

local double = drops.run({ data = data, kills = 1000, players = 2000, seed = 7, profile = "double" })
for _, row in ipairs(double.rows) do
    by[row.item] = row
end
check("a profile's rates are the ones rolled", near(by.Rare.mean, 20, 0.6), by.Rare.mean)

local tiny = { page = "Tiny", versions = { [""] = { npcs = { 1 }, groups = {
    { kind = "single", lines = { { item = "Speck", p = 1e-300, rolls = 1 } } } } } },
    profiles = { [""] = { wiki = { note = "a chance too small to land" } } } }
-- instruction budget, no hang
local runner = coroutine.create(function()
    return drops.run({ data = tiny, kills = 1000, players = 10, seed = 1 })
end)
debug.sethook(runner, function() error("ran past its budget") end, "", 50000000)
local ok, speck = coroutine.resume(runner)
check("a chance too small for a double to hold never lands, and the run ends",
    ok and speck.rows[1].mean == 0, not ok and speck or nil)

local boss = { page = "Boss", versions = { [""] = { npcs = { 1 }, groups = {
    { kind = "preroll", piles = 3, lines = { { item = "Unique", p = 0.5, rolls = 1 } } },
    { kind = "main", piles = 3, lines = { { item = "Common", p = 1, rolls = 1 } } },
    { kind = "single", piles = 3, lines = { { item = "Tenth", p = 0.1, rolls = 1 } } },
    { kind = "single", lines = { { item = "Pet", p = 0.001, rolls = 1, threshold = 200 } } } } } },
    profiles = { [""] = { wiki = { note = "the wiki's rates" } } } }
local function means(team, kills, players)
    local r = drops.run({ data = boss, kills = kills, players = players, seed = 4, team = team })
    local out = {}
    for _, row in ipairs(r.rows) do
        out[row.item] = row
    end
    return out
end
local solo = means(1, 100, 4000)
check("3 piles a kill: a 1/10 a pile is 1 - 0.9^3 a kill",
    near(solo.Tenth.chance, 1 - 0.9 ^ 3, 1e-12) and near(solo.Tenth.mean, 27.1, 0.3), solo.Tenth.mean)
check("a pre-roll hit voids only its own pile's main drop",
    near(solo.Unique.mean, 87.5, 0.3) and near(solo.Common.mean, 87.5, 0.3), solo.Common.mean)
local three = means(3, 100, 4000)
check("in a team of 3 each pile is one player's", near(three.Tenth.mean, 100 * (1 - (1 - 0.1 / 3) ^ 3), 0.3),
    three.Tenth.mean)
local pets = means(1, 400, 40000)
check("a pet's chance steps up at kill 201, and each player rolls it once a kill",
    near(pets.Pet.mean, 0.6, 0.02) and near(means(3, 400, 40000).Pet.mean, 0.6, 0.02), pets.Pet.mean)

local common = { page = "Common", versions = { [""] = { npcs = { 1 }, groups = {
    { kind = "always", lines = { { item = "Ashes", p = 1, rolls = 1, obj = 20268, lo = 1, hi = 1 } } },
    { kind = "main", lines = {
        { item = "Raw rocktail", p = 0.5, rolls = 1, obj = 15270, lo = 105, hi = 165, noted = true },
        { item = "Seed, odd", p = 0.2, rolls = 1, lo = 4, hi = 10 },
        { item = "Fragment 1", p = 0.1, rolls = 1, order = 7, lo = 1, hi = 1 },
        { item = "Fragment 2", p = 0.1, rolls = 1, order = 7, lo = 1, hi = 1 },
        { item = "Fragment 3", p = 0.1, rolls = 1, order = 7, lo = 1, hi = 1 } } } } } },
    profiles = { [""] = { wiki = { note = "the wiki's rates" } } } }
local loot = drops.loot({ data = common, kills = 2000, players = 2, seed = 5 })
local frags, inTurn, rock, low, high, sum, ashes = {}, true, 0, math.huge, 0, 0, 0
for _, r in ipairs(loot) do
    if r.player == 1 and r.item:find("^Fragment") then
        frags[#frags + 1] = r.item
    elseif r.player == 1 and r.item == "Raw rocktail" then
        rock, sum = rock + 1, sum + r.quantity
        low, high = math.min(low, r.quantity), math.max(high, r.quantity)
    elseif r.player == 1 and r.item == "Ashes" then
        ashes = ashes + 1
    end
end
for i, item in ipairs(frags) do
    inTurn = inTurn and item == "Fragment " .. ((i - 1) % 3 + 1)
end
check("a triskelion slot gives fragment 1, 2, 3 in turn", #frags > 500 and inTurn, #frags)
check("every drop rolls its amount in the wiki's range, noted kept, Always every kill",
    near(rock, 1000, 100) and low >= 105 and high <= 165 and near(sum / rock, 135, 2) and math.type(low) == "integer"
    and ashes == 2000, string.format("%d %s %s %s", rock, low, high, sum / rock))
local csv = drops.csv({ loot[1], { player = 1, kill = 3, item = "Seed, odd", quantity = 7, noted = false },
    { player = 2, kill = 4, item = "Raw rocktail", obj = 15270, quantity = 120, noted = true } })
check("a CSV of the loot, a name with a comma quoted",
    csv == "player,kill,item,obj,quantity,noted\n1,1,Ashes,20268,1,\n1,3,\"Seed, odd\",,7,\n2,4,Raw rocktail,15270,120,yes\n",
    csv)

local task = { page = "Task", versions = { [""] = { npcs = { 1 }, groups = {
    { kind = "always", lines = { { item = "Bones", p = 1, rolls = 1 } } },
    { kind = "always", lines = { { item = "Anima", p = 1, rolls = 1, only = "Only when on a task." } } } } } },
    profiles = { [""] = { wiki = { note = "the wiki's rates" } } } }
local function items(rows)
    local out = {}
    for _, r in ipairs(rows) do
        out[r.item] = (out[r.item] or 0) + 1
    end
    return out
end
local plain, asked = items(drops.loot({ data = task, kills = 10 })), items(drops.loot({ data = task, kills = 10, conditions = true }))
local taskRun = drops.run({ data = task, kills = 10, players = 2 })
check("a drop with a condition stays out unless asked for, and the report says so",
    plain.Anima == nil and plain.Bones == 10 and asked.Anima == 10
    and drops.report(taskRun, task):find("Anima", 1, true) ~= nil and taskRun.left[1] == "Anima (Only when on a task.)")

drops.SHARING.Boss = { enhanced = 3, common = 5, lacks = { "Unique" } }
local bossGroups = drops.rolls(boss, "", "wiki")
local function dealt(rank, team)
    local made, enhanced, common = drops.share(bossGroups, drops.SHARING.Boss, rank, team)
    return string.format("%d%s%d", enhanced, common and "c" or "-", #made)
end
check("3 enhanced piles dealt by rank: a duo's base tank gets 2, the bomb tank 1; in 4, ranks 1-3 get 1, "
    .. "rank 4 a common pile without the unique, rank 6 nothing",
    dealt(1, 2) == "2-4" and dealt(2, 2) == "1-4" and dealt(3, 4) == "1-4" and dealt(4, 4) == "0c3"
    and dealt(6, 6) == "0-0", dealt(1, 2) .. " " .. dealt(4, 4))
local function ranked(rank, team)
    local r = drops.run({ data = boss, kills = 100, players = 4000, seed = 5, team = team, rank = rank })
    local out = {}
    for _, row in ipairs(r.rows) do
        out[row.item] = row
    end
    return out, r
end
local tank, tankRun = ranked(1, 2)
local sixth, sixthRun = ranked(4, 4)
check("the duo's base tank rolls 2 piles a kill; a common pile has no unique, so its main drop lands "
    .. "every kill, and the pet still rolls once a kill",
    near(tank.Tenth.chance, 1 - 0.9 ^ 2, 1e-12) and near(tank.Unique.mean, 75, 0.3)
    and sixth.Unique == nil and near(sixth.Common.mean, 100, 1e-9) and near(sixth.Tenth.chance, 0.1, 1e-12)
    and sixth.Pet ~= nil, tank.Unique.mean)
local shown = drops.report(tankRun, boss) .. drops.report(sixthRun, boss)
check("the report names the rank and its share",
    shown:find("Rank 1 of 2 (base tank): 2 enhanced piles a kill.", 1, true) ~= nil
    and shown:find("Rank 4 of 4 (number 2 on damage): one common pile a kill, without Unique.", 1, true) ~= nil)
local commonLoot = items(drops.loot({ data = boss, kills = 200, team = 4, rank = 4 }))
check("a common rank's loot CSV has no unique", commonLoot.Unique == nil and commonLoot.Common == 200)

-- every drop names its pile, always lines too
local function pilesOf(g, kills)
    local seen, missing = {}, 0
    drops.player(g, kills, 1, function(_, line, pile)
        if pile == nil then missing = missing + 1 else seen[pile] = true end
    end)
    return seen, missing
end
local onePile, oneMissing = pilesOf(groups, 50)
check("a table without piles drops on pile 1", oneMissing == 0 and onePile[1] and next(onePile, 1) == nil, oneMissing)
local bossPiles, bossMissing = pilesOf(bossGroups, 50)
check("a three-pile boss drops on piles 1 to 3", bossMissing == 0 and bossPiles[1] and bossPiles[2] and bossPiles[3]
    and not bossPiles[4], bossMissing)

local text = drops.report(one, data)
check("a report", text:find("# Test, wiki profile", 1, true) ~= nil and text:find("unluckiest 1%", 1, true) ~= nil)

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
