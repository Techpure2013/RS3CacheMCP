-- Drop simulation for the fake client

local drops = {}

local log, floor, ceil, random = math.log, math.floor, math.ceil, math.random

-- rolls giving one item at most
local EXCLUSIVE = { main = true, rdt = true, table = true }

-- most steps a pet's chance takes
drops.CAP = 10

function drops.load(path)
    return dofile(path)
end

-- the version named, or the first by name
function drops.version(data, wanted)
    if wanted then
        assert(data.versions[wanted], "no version " .. wanted)
        return wanted
    end
    local names = {}
    for name in pairs(data.versions) do
        names[#names + 1] = name
    end
    table.sort(names)
    return names[1]
end

local function shape(kind, lines, rolls)
    local g = { kind = kind, lines = lines, rolls = rolls, sets = {} }
    if kind == "preroll" then
        -- tried in order, stopping at a hit
        local left, weights = 1, {}
        for _, line in ipairs(lines) do
            weights[#weights + 1] = { item = line.item, p = line.p * left, line = line }
            left = left * (1 - line.p)
        end
        g.weights, g.total = weights, 1 - left
    else
        local total = 0
        for _, line in ipairs(lines) do
            total = total + line.p
        end
        g.total = math.min(total, 1)
    end
    -- a slot's lines, given in turn
    for _, line in ipairs(lines) do
        if line.order then
            local set = g.sets[line.order] or {}
            set[#set + 1] = line
            g.sets[line.order] = set
        end
    end
    return g
end

local function copy(line, p)
    local out = {}
    for k, v in pairs(line) do
        out[k] = v
    end
    out.p = p or line.p
    return out
end

-- a version's rolls, conditional lines aside
function drops.rolls(data, version, profile, conditions)
    local v = assert(data.versions[version], "no version " .. tostring(version))
    local prof = assert((data.profiles[version] or {})[profile or "wiki"], "no profile " .. tostring(profile))
    local split = {}
    for _, n in ipairs(prof.split or {}) do
        -- dropdump counts rolls from 0
        split[n + 1] = true
    end
    local out, at, left, guessed = {}, 0, {}, {}
    for n, group in ipairs(v.groups) do
        local lines, most = {}, 1
        for _, line in ipairs(group.lines) do
            at = at + 1
            if line.only and not conditions then
                left[#left + 1] = line.item .. " (" .. line.only .. ")"
            else
                if line.guess then
                    guessed[#guessed + 1] = string.format("%s 1/%.4g, %s", line.item, 1 / line.p, line.guess)
                end
                lines[#lines + 1] = copy(line, prof.p and prof.p[at] or line.p)
                most = math.max(most, line.rolls or 1)
            end
        end
        local made = {}
        if #lines == 0 then
            made = {}
        elseif split[n] then
            for _, line in ipairs(lines) do
                made[#made + 1] = shape("single", { line }, most)
            end
        else
            made[1] = shape(group.kind, lines, most)
        end
        for _, g in ipairs(made) do
            g.piles = group.piles or 1
            out[#out + 1] = g
        end
    end
    return out, left, guessed
end

-- sharing by role, per the Late-Game Rebalance notes
drops.SHARING = {
    Vorago = {
        enhanced = 5, common = 10,
        lacks = { "Seismic wand", "Seismic singularity", "Ancient summoning stone", "Tectonic energy" },
    },
}

-- one rank's rolls
function drops.share(groups, rule, rank, team)
    -- under five, dealt round again (inferred)
    local dealt = math.min(team, rule.enhanced)
    local enhanced = rank <= dealt and (rule.enhanced - rank) // dealt + 1 or 0
    local common = enhanced == 0 and rank <= rule.common
    if enhanced == 0 and not common then
        return {}, 0, false
    end
    local lacks = {}
    for _, item in ipairs(rule.lacks) do
        lacks[item] = common
    end
    local out = {}
    for _, g in ipairs(groups) do
        local lines = {}
        for _, line in ipairs(g.lines) do
            if not lacks[line.item] then
                lines[#lines + 1] = line
            end
        end
        if #lines > 0 then
            local made = shape(g.kind, lines, g.rolls)
            made.piles = (g.piles or 1) > 1 and math.max(enhanced, 1) or 1
            out[#out + 1] = made
        end
    end
    return out, enhanced, common
end

-- a run's rolls and team
local function ranked(data, groups, opts)
    if not opts.rank then
        return groups, opts.team or 1, {}
    end
    local rule = assert(drops.SHARING[data.page], "no sharing by role known for " .. data.page)
    local made, enhanced, common = drops.share(groups, rule, opts.rank, opts.team or 1)
    return made, 1, { rank = opts.rank, enhanced = enhanced, common = common, lacks = rule.lacks }
end

-- each item's chance per kill
function drops.chances(groups, team)
    team = team or 1
    local preMiss = 1
    for _, g in ipairs(groups) do
        if g.kind == "preroll" then
            for _, line in ipairs(g.lines) do
                preMiss = preMiss * (1 - line.p)
            end
        end
    end
    local miss = {}
    for _, g in ipairs(groups) do
        local share = {}
        if g.kind == "preroll" then
            for _, w in ipairs(g.weights) do
                share[w.item] = (share[w.item] or 0) + w.p
            end
        else
            local scale = (g.kind == "main" or g.kind == "rdt") and preMiss or 1
            for _, line in ipairs(g.lines) do
                share[line.item] = (share[line.item] or 0) + line.p * scale
            end
        end
        local piles = g.piles or 1
        local mine = piles > 1 and 1 / team or 1
        for item, p in pairs(share) do
            miss[item] = (miss[item] or 1) * (1 - math.min(p * mine, 1)) ^ (g.rolls * piles)
        end
    end
    local out = {}
    for item, m in pairs(miss) do
        out[item] = 1 - m
    end
    return out
end

-- tries from..to a chance p hits, in order
local function hits(p, from, to, into)
    if p <= 0 then
        return
    end
    if p >= 1 then
        for t = from, to do
            into[#into + 1] = t
        end
        return
    end
    local step = log(1 - p)
    -- too small for a double: never
    if step == 0 then
        return
    end
    local t = from - 1
    while true do
        t = t + floor(log(1 - random()) / step) + 1
        if t > to then
            return
        end
        into[#into + 1] = t
    end
end

-- a roll cut where a pet steps up
local function stretches(g, kills)
    local cuts, seen = { 1 }, { [1] = true }
    for _, line in ipairs(g.lines) do
        for m = 1, line.threshold and drops.CAP - 1 or 0 do
            local at = m * line.threshold + 1
            if at <= kills and not seen[at] then
                seen[at] = true
                cuts[#cuts + 1] = at
            end
        end
    end
    if #cuts == 1 then
        return { { g, 1, kills } }
    end
    table.sort(cuts)
    local out = {}
    for i, first in ipairs(cuts) do
        local lines = {}
        for _, line in ipairs(g.lines) do
            local p = line.p
            if line.threshold then
                p = math.min(p * math.min(1 + (first - 1) // line.threshold, drops.CAP), 1)
            end
            lines[#lines + 1] = copy(line, p)
        end
        local stepped = shape(g.kind, lines, g.rolls)
        stepped.piles = g.piles
        out[#out + 1] = { stepped, first, (cuts[i + 1] or kills + 1) - 1 }
    end
    return out
end

local function pick(lines, total)
    local u = random() * total
    for _, line in ipairs(lines) do
        u = u - line.p
        if u < 0 then
            return line.line or line
        end
    end
    return lines[#lines].line or lines[#lines]
end

-- an amount in the wiki's range
function drops.quantity(line)
    if line.lo == nil then
        return nil
    end
    local lo, hi = math.floor(line.lo), math.floor(line.hi or line.lo)
    return lo + floor(random() * (hi - lo + 1))
end

-- one player's drop kills per item
function drops.player(groups, kills, team, onDrop)
    team = team or 1
    local got, blocked, mine, turn = {}, {}, {}, {}
    local function add(line, k, g, pile)
        if line.order and g and g.sets[line.order] then
            -- the slot's next line, whichever was picked
            local set = g.sets[line.order]
            turn[line.order] = (turn[line.order] or 0) % #set + 1
            line = set[turn[line.order]]
        end
        if onDrop then
            onDrop(k, line, pile or 1)
        end
        local list = got[line.item]
        if list == "every" then
            return
        end
        if list == nil then
            list = {}
            got[line.item] = list
        end
        list[#list + 1] = k
    end
    -- each pile goes to one of the team
    local function ours(t, piles)
        if piles == 1 or team <= 1 then
            return true
        end
        local m = mine[t]
        if m == nil then
            m = random() < 1 / team
            mine[t] = m
        end
        return m
    end
    for _, whole in ipairs(groups) do
        if whole.kind == "preroll" then
            local piles = whole.piles or 1
            for _, s in ipairs(stretches(whole, kills)) do
                local g, ts = s[1], {}
                hits(g.total, (s[2] - 1) * piles + 1, s[3] * piles, ts)
                for _, t in ipairs(ts) do
                    blocked[t] = true
                    if ours(t, piles) then
                        add(pick(g.weights, g.total), ceil(t / piles), g, (t - 1) % piles + 1)
                    end
                end
            end
        end
    end
    for _, whole in ipairs(groups) do
        local piles = whole.piles or 1
        if whole.kind == "always" and (piles == 1 or team <= 1) then
            for _, line in ipairs(whole.lines) do
                for k = 1, onDrop and kills or 0 do
                    onDrop(k, line, 1)
                end
                got[line.item] = "every"
            end
        elseif whole.kind == "always" then
            for k = 1, kills do
                for t = (k - 1) * piles + 1, k * piles do
                    if ours(t, piles) then
                        for _, line in ipairs(whole.lines) do
                            add(line, k, nil, t - (k - 1) * piles)
                        end
                        break
                    end
                end
            end
        elseif whole.kind ~= "preroll" then
            -- pre-roll hits void main and rdt
            local cut = whole.kind == "main" or whole.kind == "rdt"
            for _, s in ipairs(stretches(whole, kills)) do
                local g, from, to = s[1], (s[2] - 1) * piles + 1, s[3] * piles
                for _ = 1, g.rolls do
                    if EXCLUSIVE[g.kind] then
                        local ts = {}
                        hits(g.total, from, to, ts)
                        for _, t in ipairs(ts) do
                            if not (cut and blocked[t]) and ours(t, piles) then
                                add(pick(g.lines, g.total), ceil(t / piles), g, (t - 1) % piles + 1)
                            end
                        end
                    else
                        for _, line in ipairs(g.lines) do
                            local ts = {}
                            hits(line.p, from, to, ts)
                            for _, t in ipairs(ts) do
                                if ours(t, piles) then
                                    add(line, ceil(t / piles), g, (t - 1) % piles + 1)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return got
end

-- count, first drop, longest dry run
function drops.summary(list, kills)
    if list == "every" then
        return kills, 1, 0
    end
    if list == nil then
        return 0, math.huge, kills
    end
    table.sort(list)
    local count, last, longest = 0, 0, 0
    for _, k in ipairs(list) do
        if k ~= last then
            count = count + 1
            if k - last - 1 > longest then
                longest = k - last - 1
            end
            last = k
        end
    end
    if kills - last > longest then
        longest = kills - last
    end
    return count, list[1], longest
end

local function nearest(sorted, q)
    return sorted[math.max(1, ceil(q * #sorted))]
end

local function unique(list)
    if type(list) ~= "table" then
        return list
    end
    local out, last = {}, nil
    for _, k in ipairs(list) do
        if k ~= last then
            out[#out + 1] = k
            last = k
        end
    end
    return out
end

-- spread per item across players
function drops.run(opts)
    local data = opts.data
    local version = drops.version(data, opts.version)
    local profile = opts.profile or "wiki"
    local groups, left, guessed = drops.rolls(data, version, profile, opts.conditions)
    local kills, players = opts.kills, opts.players or 1000
    math.randomseed(opts.seed or 1)
    local team, role
    groups, team, role = ranked(data, groups, opts)
    local chance = drops.chances(groups, team)
    local names = {}
    for item in pairs(chance) do
        names[#names + 1] = item
    end
    table.sort(names, function(a, b)
        if chance[a] ~= chance[b] then
            return chance[a] < chance[b]
        end
        return a < b
    end)
    local counts, firsts, dries = {}, {}, {}
    for _, item in ipairs(names) do
        counts[item], firsts[item], dries[item] = {}, {}, {}
    end
    local sample
    for n = 1, players do
        local got = drops.player(groups, kills, team)
        for _, item in ipairs(names) do
            counts[item][n], firsts[item][n], dries[item][n] = drops.summary(got[item], kills)
        end
        if n == 1 then
            sample = got
        end
    end
    local rows = {}
    for _, item in ipairs(names) do
        local c, f, d = counts[item], firsts[item], dries[item]
        table.sort(c)
        table.sort(f)
        table.sort(d)
        local sum, some = 0, 0
        for _, x in ipairs(c) do
            sum = sum + x
            if x > 0 then
                some = some + 1
            end
        end
        rows[#rows + 1] = {
            item = item, chance = chance[item], mean = sum / players,
            low = nearest(c, 0.05), median = nearest(c, 0.5), high = nearest(c, 0.95),
            atLeastOne = some / players,
            firstLucky = nearest(f, 0.01), firstHalf = nearest(f, 0.5), first90 = nearest(f, 0.9),
            firstUnlucky = nearest(f, 0.99),
            dryHalf = nearest(d, 0.5), dryUnlucky = nearest(d, 0.99),
            sample = unique(sample[item]),
        }
    end
    local piles = 1
    for _, g in ipairs(groups) do
        piles = math.max(piles, g.piles or 1)
    end
    return { page = data.page, version = version, profile = profile, note = data.profiles[version][profile].note,
             kills = kills, players = players, seed = opts.seed or 1, rows = rows, piles = piles,
             team = opts.team or 1, role = role, left = left, guessed = guessed }
end

local function per(p)
    if p >= 1 then
        return "Always"
    end
    return "1/" .. string.format("%.4g", 1 / p)
end

local function at(k, kills)
    if k == math.huge then
        return "after " .. kills
    end
    return tostring(k)
end

-- the run as markdown
function drops.report(r, data)
    local out = {}
    local function add(s)
        out[#out + 1] = s
    end
    add(string.format("# %s%s, %s profile", r.page, r.version ~= "" and (" (" .. r.version .. ")") or "", r.profile))
    add("")
    add(string.format("%s. %d kills for each of %d simulated players, seed %d.", r.note, r.kills, r.players, r.seed))
    if r.left and #r.left > 0 then
        add("")
        add("Left out, each needing a condition: " .. table.concat(r.left, "; ") .. ".")
    end
    if r.guessed and #r.guessed > 0 then
        add("")
        add("Guessed, the wiki gives only a word: " .. table.concat(r.guessed, "; ") .. ".")
    end
    local role = r.role or {}
    if role.rank then
        local name = r.team == 1 and "solo" or ({ "base tank", "bomb tank" })[role.rank]
            or ("number " .. (role.rank - 2) .. " on damage")
        add("")
        if role.enhanced > 0 then
            add(string.format("Rank %d of %d (%s): %d enhanced pile%s a kill.", role.rank, r.team, name,
                role.enhanced, role.enhanced == 1 and "" or "s"))
        elseif role.common then
            add(string.format("Rank %d of %d (%s): one common pile a kill, without %s.", role.rank, r.team, name,
                table.concat(role.lacks, ", ")))
        else
            add(string.format("Rank %d of %d (%s): no loot at this rank.", role.rank, r.team, name))
        end
    elseif (r.piles or 1) > 1 then
        add("")
        add(string.format("%d drop piles a kill, %s.", r.piles,
            (r.team or 1) > 1 and ("each going to one of a team of " .. r.team) or "all of them this player's"))
    end
    add("")
    add("| Item | Per kill | Expected | 90% of players get | At least one | Half have one by | 99 in 100 by | Longest dry, typical | Longest dry, unluckiest 1% |")
    add("|---|---|---|---|---|---|---|---|---|")
    for _, row in ipairs(r.rows) do
        add(string.format("| %s | %s | %.2f | %d to %d | %.1f%% | %s | %s | %d | %d |", row.item, per(row.chance),
            row.mean, row.low, row.high, 100 * row.atLeastOne, at(row.firstHalf, r.kills),
            at(row.firstUnlucky, r.kills), row.dryHalf, row.dryUnlucky))
    end
    add("")
    add("## The luckiest and unluckiest 1%")
    add("")
    for _, row in ipairs(r.rows) do
        if row.chance < 1 then
            add(string.format("- %s: the luckiest 1%% have one by kill %s; the unluckiest 1%% still have none at kill %s, and sit through a dry run of %d kills",
                row.item, at(row.firstLucky, r.kills), at(row.firstUnlucky, r.kills), row.dryUnlucky))
        end
    end
    add("")
    add("## One player's kills")
    add("")
    for _, row in ipairs(r.rows) do
        if row.chance < 0.1 and type(row.sample) == "table" then
            local shown = {}
            for i = 1, math.min(#row.sample, 20) do
                shown[i] = tostring(row.sample[i])
            end
            add(string.format("- %s: kill %s%s", row.item, table.concat(shown, ", "), #row.sample > 20 and ", ..." or ""))
        end
    end
    local found = data.log and data.log.anomalies
    if found then
        add("")
        add(string.format("## From the log (%d credited kills)", data.log.kills))
        add("")
        local c = found.counts
        add(string.format("%d of %d gaps between drops ran longer than 99 in 100 gaps do; %d of %d kills with drops held two items from a roll that gives one.",
            c.longDry, c.gaps, c.twoFromOneRoll, c.killsWithDrops))
        for i = 1, math.min(#found.longDry, 10) do
            local e = found.longDry[i]
            if e.current then
                add(string.format("- %s: dry since kill %d, %d kills and counting", e.item, e.since, e.kills))
            else
                add(string.format("- %s: dry from kill %d to %d, %d kills", e.item, e["from"], e.to, e.kills))
            end
        end
        for i = 1, math.min(#found.twoFromOneRoll, 10) do
            local e = found.twoFromOneRoll[i]
            add(string.format("- kill %d: %s, from one %s roll", e.kill, table.concat(e.items, " and "), e.roll))
        end
    end
    return table.concat(out, "\n") .. "\n"
end

-- every simulated drop, kill by kill
function drops.loot(opts)
    local data = opts.data
    local version = drops.version(data, opts.version)
    local groups, team = ranked(data, drops.rolls(data, version, opts.profile or "wiki", opts.conditions), opts)
    math.randomseed(opts.seed or 1)
    local rows = {}
    for player = 1, opts.players or 1 do
        local mine = {}
        drops.player(groups, opts.kills, team, function(kill, line)
            mine[#mine + 1] = { player = player, kill = kill, item = line.item, obj = line.obj,
                quantity = drops.quantity(line), noted = line.noted or false }
        end)
        table.sort(mine, function(a, b)
            if a.kill ~= b.kill then
                return a.kill < b.kill
            end
            return a.item < b.item
        end)
        for _, row in ipairs(mine) do
            rows[#rows + 1] = row
        end
    end
    return rows, version
end

local function field(v)
    v = v == nil and "" or tostring(v)
    if v:find('[,"\n]') then
        v = '"' .. v:gsub('"', '""') .. '"'
    end
    return v
end

-- the loot as CSV, one drop a row
function drops.csv(rows)
    local out = { "player,kill,item,obj,quantity,noted" }
    for _, r in ipairs(rows) do
        out[#out + 1] = table.concat({ field(r.player), field(r.kill), field(r.item), field(r.obj),
            field(r.quantity), r.noted and "yes" or "" }, ",")
    end
    return table.concat(out, "\n") .. "\n"
end

return drops
