-- A simulated player's account, the same every run for the same name: skills, quests,
-- achievements, backpack and worn items. Values are plausible, not anyone's real account.
--
-- local profile = dofile(LAYOUT .. "simplayer.lua").new(name, { skills = SkillType values, quests = rows })

local simplayer = {}

-- a small generator seeded by the name
local function generator(name)
    local state = 2166136261
    for i = 1, #name do state = ((state ~ name:byte(i)) * 16777619) & 0xFFFFFFFF end
    return function(lo, hi)
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        return lo + state % (hi - lo + 1)
    end
end

-- RS experience for a level
local function xpFor(level)
    local points = 0
    for l = 1, level - 1 do points = points + math.floor(l + 300 * 2 ^ (l / 7)) end
    return math.floor(points / 4)
end

-- [inferred] the classic combat formula
local function combatLevel(lv, S)
    local att, str, def, hp = lv[S.ATTACK], lv[S.STRENGTH], lv[S.DEFENCE], lv[S.HITPOINTS]
    local mag, rng, pray, summ, nec = lv[S.MAGIC], lv[S.RANGED], lv[S.PRAYER], lv[S.SUMMONING], lv[S.NECROMANCY] or 1
    local best = math.max(att + str, 2 * mag, 2 * rng, 2 * nec)
    return math.floor((1.3 * best + def + hp + math.floor(pray / 2) + math.floor(summ / 2)) / 4)
end

-- worn slots, 1-based: 4 hand, 14 ammo
local STYLES = {
    melee = { [1] = 1163, [3] = 1725, [4] = 1333, [5] = 1127, [8] = 1079, [11] = 4131 },
    ranged = { [1] = 1169, [3] = 1478, [4] = 861, [5] = 2503, [8] = 2497, [14] = { 892, 500 } },
    magic = { [1] = 1017, [3] = 1727, [4] = 1381, [5] = 577, [8] = 1011, [11] = 1061 },
}

--- The account for name
function simplayer.new(name, opts)
    local roll = generator(name)
    local S = opts.skills
    local levels, xp = {}, {}
    local base = roll(40, 85)
    for _, id in pairs(S) do
        local lv = math.max(1, math.min(99, base + roll(-25, 20)))
        levels[id], xp[id] = lv, xpFor(lv)
    end
    levels[S.HITPOINTS] = math.max(levels[S.HITPOINTS], 10)
    xp[S.HITPOINTS] = xpFor(levels[S.HITPOINTS])

    -- easier quests done first
    local quests = {}
    for _, q in ipairs(opts.quests or {}) do
        if q.questVar then quests[#quests + 1] = q end
    end
    table.sort(quests, function(a, b)
        local da, db = tonumber(a.difficulty) or 9, tonumber(b.difficulty) or 9
        if da ~= db then return da < db end
        return a.id < b.id
    end)
    local done = math.floor(#quests * roll(25, 80) / 100)
    local finished, started = {}, {}
    for n, q in ipairs(quests) do
        if n <= done then
            finished[#finished + 1] = q
        elseif n <= done + roll(2, 6) then
            started[#started + 1] = q
        end
    end

    local achievements = {}
    for id = 1, 600 do
        if roll(1, 100) <= 30 then achievements[id] = 1 end
    end

    local style = ({ "melee", "ranged", "magic" })[roll(1, 3)]
    local worn = {}
    for slot, item in pairs(STYLES[style]) do
        worn[slot] = type(item) == "table" and item or { item, 1 }
    end
    local number = roll(1, 999)
    return {
        displayName = ("SimPlayer%03d"):format(number),
        levels = levels, xp = xp, combat = combatLevel(levels, S), style = style,
        finished = finished, started = started, achievements = achievements,
        backpack = { { 385, roll(5, 20) }, { 554, roll(100, 900) }, { 556, roll(100, 900) },
            { 1265, 1 }, { 1351, 1 }, { 526, roll(1, 10) } },
        worn = worn, coins = roll(10000, 5000000),
    }
end

return simplayer
