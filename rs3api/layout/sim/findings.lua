-- the run's findings: the console summary, the report lines and the trace file for report.py
local S = ...
local FINDINGS, HERE, CLICK_ROUNDS, baseline, c, census, chainLines, clickRounds, clientMod, depLines, dir, eventErrors, eventsFired, fights, game, handlers, heap, holders, httpTick, ifacesMissing, keptSnap, logs, mainCopies, mainLoads, missingField, name, net, playerLines, reloads, replay, saved, seconds, simMs, stimulus, used =
    S.FINDINGS, S.HERE, S.CLICK_ROUNDS, S.baseline, S.c, S.census, S.chainLines, S.clickRounds, S.clientMod, S.depLines, S.dir, S.eventErrors, S.eventsFired, S.fights, S.game, S.handlers, S.heap, S.holders, S.httpTick, S.ifacesMissing, S.keptSnap, S.logs, S.mainCopies, S.mainLoads, S.missingField, S.name, S.net, S.playerLines, S.reloads, S.replay, S.saved, S.seconds, S.simMs, S.stimulus, S.used

-- report
--

local p = c.plugins[name]
local loads = mainCopies
local old = {}
for _, n in ipairs(loads) do
    if n ~= mainLoads then old[#old + 1] = n end
end
fights.lap(reloads > 0 and ("reload " .. reloads .. " and checks") or "checks")
print(("%s: %d reloads, %gs apart"):format(name, reloads, seconds))
print(("simulated: %.1f s"):format((simMs - (fights.jumpedMs or 0)) / 1000))
print(("kills played: %d (%d bosses); source vocabulary sent: %d; inventory changes: %d; settled %.1f s after the first load"):format(fights.kills or 0, fights.bosses or 0, fights.sent or 0, fights.changes or 0, fights.settled or 0))
for _, f in ipairs(fights.faultResults or {}) do
    local n, files = 0, 0
    for _, lines in pairs(f.during) do
        local mine = false
        for _ in ipairs(lines) do n = n + 1 end
        if #lines > 0 then mine = true end
        files = files + (mine and 1 or 0)
    end
    print(("failure: %s [%s]; %d lines ran only while it failed, in %d files"):format(f.name, f.source, n, files))
    for _, chk in ipairs(f.checks) do
        print(("  %-4s %s: %s"):format(chk[2] == "skip" and "--" or (chk[2] and "ok" or "FAIL"), chk[1], chk[3]))
    end
end
if clientMod.FORCED then
    local set, tried = 0, 0
    for _, f in ipairs(clientMod.FORCED) do
        for _, d in ipairs(f.done) do
            tried = tried + 1
            set = set + (d.set and 1 or 0)
        end
    end
    print(("conditions forced: %d lines reached, %d of %d values set"):format(#clientMod.FORCED, set, tried))
end
if fights.calledResults and #fights.calledResults > 0 then
    local found, failed = 0, 0
    for _, r in ipairs(fights.calledResults) do
        found = found + (r.found and 1 or 0)
        failed = failed + (r.error and 1 or 0)
    end
    print(("functions called directly: %d of %d found, %d raised an error"):format(found, #fights.calledResults, failed))
end
if fights.forcedResults then
    local sites, raised = fights.forcedResults.sites, 0
    for _, s in ipairs(sites) do raised = raised + (#s.errors > 0 and 1 or 0) end
    print(("error handlers forced: %d pcall sites failed once, %d raised an error after, %d errors once forcing stopped")
        :format(#sites, raised, fights.forcedResults.afterErrors))
    for _, s in ipairs(sites) do
        if #s.errors > 0 then
            print(("  %s:%d -> %s"):format(s.source:match("[^/\\]+$") or s.source, s.line, tostring(s.errors[1]):sub(1, 140)))
        end
    end
end
if replay then
    print(("replayed from recordings: %d game messages, %d vars, %d inventories, %d interfaces (%d without a dump: %s)")
        :format(#(replay.chat or {}), #(replay.vars or {}), #(replay.invs or {}), #(replay.ifaces or {}),
            #ifacesMissing, table.concat(ifacesMissing, " ", 1, math.min(#ifacesMissing, 20))))
end
print(("old copies kept: %d of %d%s"):format(#old, reloads, #old > 0 and (" (loads " .. table.concat(old, ",") .. ")") or ""))
print(("pinned by a throwing API call: %d"):format(#c.pinned))
for list, label in pairs({ CRASHES = "calls that crash the real client", SHAPE_ERRORS = "shape data the client refuses, no error raised" }) do
    local seen = clientMod[list] or { order = {} }
    print(("%s: %d places"):format(label, #seen.order))
    for i = 1, math.min(8, #seen.order) do print(("  %s x%d"):format(seen.order[i], seen[seen.order[i]])) end
end
for _, line in ipairs(playerLines) do print(line) end
for _, line in ipairs(depLines) do print(line) end
local kept = {}
local keptBy, keptWhere = keptSnap[1], keptSnap[2]
for who, n in pairs(keptBy) do kept[#kept + 1] = who .. " " .. n end
print("callbacks kept on destroyed components: " .. (#kept > 0 and table.concat(kept, ", ") or "none"))
for at, n in pairs(keptWhere) do print(("  %s x%d"):format(at, n)) end
local steps = {}
for i, kb in ipairs(heap) do steps[i] = ("%.0f"):format(kb) end
print(("Lua heap before the plugin %.0f KB, after each load: %s (%+.0f KB a reload)"):format(baseline,
    table.concat(steps, " "), (heap[#heap] - heap[1]) / math.max(1, #heap - 1)))
local savedSteps = {}
for i, kb in ipairs(saved) do savedSteps[i] = ("%.0f"):format(kb) end
print(("  of it saved data (on disk in game, here in the heap): %s KB"):format(table.concat(savedSteps, " ")))
if #census == 2 then
    local grew = holders.grew(census[1], census[2], 8)
    if #grew > 0 then print("grew over the last reload:") end
    for _, g in ipairs(grew) do
        print(("  %+8.1f KB %+6d objects  %s"):format(g.bytes / 1024, g.n, g.path:sub(1, 120)))
    end
end

-- components by maker, live or destroyed
do
    local byMaker = {}
    stimulus.each(c, function(k)
        local maker = rawget(k, "_creator")
        local who = maker and maker.name or "game"
        local s = byMaker[who] or { live = 0, dead = 0 }
        byMaker[who] = s
        if rawget(k, "_destroyed") then
            s.dead = s.dead + 1
        else
            s.live = s.live + 1
        end
    end)
    local parts = {}
    for who, s in pairs(byMaker) do
        if who ~= "game" then parts[#parts + 1] = ("%s %d"):format(who, s.live) end
    end
    print("live components by maker, end of run: " .. (#parts > 0 and table.concat(parts, "; ") or "none"))
    local orphans = {}
    for comp in pairs(c.made) do
        if rawget(comp, "_creator") == nil and not rawget(comp, "_destroyed") then
            local key = tostring(rawget(comp, "_kind"))
            orphans[key] = (orphans[key] or 0) + 1
        end
    end
    local oparts = {}
    for k, n in pairs(orphans) do oparts[#oparts + 1] = k .. " " .. n end
    if #oparts > 0 then print("  made outside any plugin call: " .. table.concat(oparts, ", ")) end
end

-- the plugin's console, last lines
if (logs.n or 0) > 0 then
    print(("log: %d lines, last %d:"):format(logs.n, math.min(60, logs.n)))
    logs.file:seek("set")
    local last = {}
    for l in logs.file:lines() do
        last[#last + 1] = l
        if #last > 60 then table.remove(last, 1) end
    end
    for _, l in ipairs(last) do print("  " .. l) end
    logs.file:close()
    os.remove(logs.path)
end

-- events
local evs = {}
for ev in pairs(eventsFired) do evs[#evs + 1] = ev end
table.sort(evs)
local evParts = {}
for _, ev in ipairs(evs) do
    evParts[#evParts + 1] = ev .. (eventErrors[ev] > 0 and (" (" .. eventErrors[ev] .. " errors)") or "")
end
print("events fired with typings payloads: " .. (#evParts > 0 and table.concat(evParts, ", ") or "none subscribed"))

-- clicks
if #clickRounds > 0 then
    print("click passes (first load, then one per reload): clicks, unreachable, heap KB, live components, kept callbacks, errors")
    for i, r in ipairs(clickRounds) do
        print(("  %2d  %4d %4d %9.0f %6d %5d %4d"):format(i, r.clicks, r.missed, r.kb, r.live, r.kept, r.errors))
    end
    local a, b = clickRounds[2], clickRounds[CLICK_ROUNDS]
    if CLICK_ROUNDS >= 3 and a and b then
        print(("  first load, pass 2 to %d: %+.0f KB, %+d live, %+d kept a pass"):format(CLICK_ROUNDS,
            (b.kb - a.kb) / (CLICK_ROUNDS - 2), (b.live - a.live) // (CLICK_ROUNDS - 2), (b.kept - a.kept) // (CLICK_ROUNDS - 2)))
    end
end

-- holder chains, pre-dependency
for _, line in ipairs(chainLines) do print(line) end

-- what holds a dependency's old copies
for alias, dep in pairs(p.deps) do
    local dp, depTargets = c.plugins[dep], {}
    for env in pairs(dp.copies) do
        if env ~= dp.env then depTargets[env] = true end
    end
    if next(depTargets) then
        local roots = { { debug.getregistry(), "registry" }, { c, "client" }, { game, "game" }, { handlers, "events" } }
        local paths = holders.all(roots, depTargets, function() return false end, 3)
        print(("dependency %s old copies held by: %d chains"):format(alias, #paths))
        for i, path in ipairs(paths) do
            local parts = {}
            for _, s in ipairs(path) do
                local obj, what = s.obj, type(s.obj)
                if type(obj) == "table" and c.byEnv[obj] then
                    what = "ENV " .. c.byEnv[obj].name
                elseif type(obj) == "function" then
                    local src = debug.getinfo(obj, "S")
                    what = "fn " .. src.short_src:match("[^/\\]+$") .. ":" .. src.linedefined
                elseif type(obj) == "table" and rawget(obj, "_kind") then
                    what = "component " .. tostring(rawget(obj, "_kind")) .. (rawget(obj, "_destroyed") and " (destroyed)" or "")
                end
                parts[#parts + 1] = s.how .. " > " .. what
            end
            print(("  %d. %s"):format(i, table.concat(parts, " | ")))
        end
    end
end

-- every call, most in-game time first
local rows = c:profileReport((simMs - (fights.jumpedMs or 0)) / 1000)
print("KB/s per simulated second")
table.sort(rows, function(a, b) return a.gameMsAverage * a.calls > b.gameMsAverage * b.calls end)
print(("%-12s %-46s %7s %8s %8s %8s %9s %9s"):format("plugin", "call", "calls", "KB/s", "ms avg", "ms max",
    "game avg", "game max"))
for _, r in ipairs(rows) do
    print(("%-12s %-46s %7d %7.1f%s %8.3f %8.3f %9.3f %9.3f"):format(r.plugin:sub(1, 12), r.key:sub(1, 46), r.calls,
        r.kbPerSecond, r.kbFloor and "+" or " ", r.msAverage, r.msMost, r.gameMsAverage, r.gameMsMost))
end
if c.lines then
    local shown, fakeKB = 0, 0
    print("plugin lines by KB allocated:")
    for _, r in ipairs(c:lineReport()) do
        if r.model then
            fakeKB = fakeKB + r.kb
        elseif shown < 15 then
            shown = shown + 1
            print(("  %10.0f KB  %s"):format(r.kb, r.at))
        end
    end
    print(("  %10.0f KB  in the fake's own lines (API stand-ins, loading)"):format(fakeKB))
end

-- first error in full
for i = 1, math.min(10, #c.errors) do
    local e = c.errors[i]
    print("error: " .. (i == 1 and e or e:match("^[^\n]*")))
end
local stood = {}
for path, n in pairs(used) do stood[#stood + 1] = { path, n } end
table.sort(stood, function(a, b) return a[2] > b[2] end)
for i = 1, math.min(12, #stood) do
    print(("stand-in called: %s x%d"):format(stood[i][1], stood[i][2]))
end
for what, n in pairs(c.unknowns) do
    print(("unknown: %s x%d"):format(what, n))
end
for t, byType in pairs(missingField) do
    for k, n in pairs(byType) do
        print(("unknown: config.%s.%s not in the cache data x%d"):format(t, tostring(k), n))
    end
end

-- the network: what went out, what came back
net.drain(15, httpTick)
-- lines run, one source a line
if clientMod.COVER and os.getenv("RS3_SIM_COVERAGE") then
    local path = os.getenv("RS3_SIM_COVERAGE")
    local f = assert(io.open(path, "w"))
    for src, ran in pairs(clientMod.COVER) do
        local nums = {}
        for line in pairs(ran) do nums[#nums + 1] = line end
        table.sort(nums)
        f:write(src, "\t", table.concat(nums, ","), "\n")
    end
    f:close()
    print("lines run written to " .. path)
end

-- calls by caller and callee plugin
if clientMod.CALLS then
    local folders = {}
    for pname, p in pairs(c.plugins) do
        folders[#folders + 1] = { name = pname, folder = "/" .. p.dir:gsub("\\", "/"):match("([^/]+)/*$") .. "/" }
    end
    local function ownerOf(src)
        src = src:gsub("\\", "/")
        for _, f in ipairs(folders) do
            if src:find(f.folder, 1, true) then return f.name end
        end
        return "?"
    end
    local totals, rows = {}, {}
    for key, byOwner in pairs(clientMod.CALLS) do
        local callee = ownerOf(key)
        for caller, n in pairs(byOwner) do
            local pair = caller .. " -> " .. callee
            totals[pair] = (totals[pair] or 0) + n
            rows[#rows + 1] = { at = key:match("[^/\\]+:%d+$") or key, callee = callee, caller = caller, n = n }
        end
    end
    local secs = (simMs - (fights.jumpedMs or 0)) / 1000
    print(("Lua calls over %.1f simulated s, by calling handler's plugin -> code's plugin:"):format(secs))
    for pair, n in pairs(totals) do
        print(("  %-40s %10d  %8.0f a second"):format(pair, n, n / secs))
    end
    table.sort(rows, function(a, b) return a.n > b.n end)
    print("busiest functions:")
    for i = 1, math.min(20, #rows) do
        local r = rows[i]
        print(("  %-44s %-12s from %-12s %10d  %8.0f a second"):format(r.at, r.callee, r.caller, r.n, r.n / secs))
    end
end

local reqs = net.requests()
if #reqs > 0 then
    local kinds, lat, bytesIn = {}, {}, 0
    local byUrl, order = {}, {}
    for _, e in ipairs(reqs) do
        kinds[e.kind] = (kinds[e.kind] or 0) + 1
        if (e.kind == "live" or e.kind == "shared") and e.ms then lat[#lat + 1] = e.ms end
        bytesIn = bytesIn + (e.bytesIn or 0)
        local key = e.method .. " " .. e.url:gsub("%?.*", "?...")
        local u = byUrl[key]
        if u == nil then
            u = { n = 0, codes = {}, lo = math.huge, hi = 0, bytes = 0, kinds = {} }
            byUrl[key] = u
            order[#order + 1] = key
        end
        u.n = u.n + 1
        u.codes[tostring(e.code or e.errorInfo or "?")] = true
        u.kinds[e.kind] = true
        if e.kind ~= "held write" and e.ms and e.ms > 0 then u.lo, u.hi = math.min(u.lo, e.ms), math.max(u.hi, e.ms) end
        u.bytes = u.bytes + (e.bytesIn or 0)
    end
    table.sort(lat)
    local parts = {}
    for k, n in pairs(kinds) do parts[#parts + 1] = k .. " " .. n end
    print(("http: %d requests (%s), %.1f KB in, latency median %.0f ms, slowest %.0f ms"):format(#reqs,
        table.concat(parts, ", "), bytesIn / 1024, lat[(#lat + 1) // 2] or 0, lat[#lat] or 0))
    table.sort(order, function(a, b) return byUrl[a].n > byUrl[b].n end)
    for i = 1, math.min(15, #order) do
        local u, codes, ks = byUrl[order[i]], {}, {}
        for code in pairs(u.codes) do codes[#codes + 1] = code end
        for k in pairs(u.kinds) do ks[#ks + 1] = k end
        print(("  http %s x%d, %s, %s, %s, %.1f KB"):format(order[i]:sub(1, 110), u.n, table.concat(codes, "/"),
            table.concat(ks, "/"), u.hi > 0 and ("%.0f-%.0f ms"):format(u.lo, u.hi) or "no latency", u.bytes / 1024))
    end
end
for _, e in ipairs(reqs) do
    if e.kind == "held write" then
        print(("  write held %s %s: %s"):format(e.method, e.url, e.problems or "checks passed"))
    end
end

-- the trace pass, for report.py
if FINDINGS then
    local sites = clientMod.SITES
    local function split(k)
        local path, line = k:match("^(.*):(%d+)$")
        return path, tonumber(line)
    end
    local function top(map, most, row)
        local list = {}
        for k, v in pairs(map) do list[#list + 1] = row(k, v) end
        table.sort(list, function(a, b) return a.n > b.n end)
        return table.move(list, 1, math.min(most, #list), 1, {})
    end
    -- source -> line -> n, as rows
    local function flatLines(bySource)
        local rows = {}
        for source, byLine in pairs(bySource) do
            for line, n in pairs(byLine) do
                rows[#rows + 1] = { path = source:sub(2), line = line, n = n }
            end
        end
        return rows
    end
    local function flatApi(bySource)
        local rows = {}
        for source, byLine in pairs(bySource) do
            for line, byName in pairs(byLine) do
                for nm, n in pairs(byName) do
                    rows[#rows + 1] = { path = source:sub(2), line = line, name = nm, n = n }
                end
            end
        end
        return rows
    end
    -- forced conditions and their errors
    local conditions = {}
    for i, f in ipairs(clientMod.FORCED or {}) do
        local upto = clientMod.FORCED[i + 1] and clientMod.FORCED[i + 1].errorsBefore or #c.errors
        local errs = {}
        for k = f.errorsBefore + 1, upto do errs[#errs + 1] = c.errors[k] end
        conditions[i] = { source = f.source, line = f.line, text = f.text, done = f.done, errors = errs }
    end
    local out = {
        plugin = name, dir = dir, seconds = (simMs - (fights.jumpedMs or 0)) / 1000, reloads = reloads, plugins = {},
        faults = fights.faultResults or {},
        forced = fights.forcedResults or {},
        called = fights.calledResults or {},
        outOfTime = fights.lateAt,
        walks = fights.walks or {},
        conditions = conditions,
        timeline = fights.timeline or {},
        laps = (function()
            local out = {}
            for i, l in ipairs(fights.laps or {}) do
                out[i] = { label = l[1], wall = l[2], sim = l[3], at = l.at, api = l.api or {} }
            end
            return out
        end)(),
        -- samples to game ms
        every = clientMod.EVERY, perMs = clientMod.PER_MS, luaFactor = clientMod.GAME.luaFactor,
        errors = sites.errors, requests = sites.requests,
        api = top(flatApi(sites.api), 600, function(_, r) return r end),
        cpu = top(flatLines(sites.cpu), 300, function(_, r) return r end),
        alloc = top(flatLines(sites.alloc), 300, function(_, r) return r end),
        kept = top(sites.kept, 300, function(k, n)
            local who, hook, kind, path, line = k:match("^(.-)%z(.-)%z(.-)%z(.-)%z(.*)$")
            return { plugin = who, hook = hook, kind = kind, path = path, line = tonumber(line), n = n,
                bytes = (sites.keptBytes or {})[k] }
        end),
        unknown = {}, handlers = {}, checks = playerLines,
    }
    for pname, p in pairs(c.plugins) do out.plugins[pname] = p.dir end
    for what, bySite in pairs(sites.unknown) do
        local list = {}
        for k, n in pairs(bySite) do
            local path, line = split(k)
            list[#list + 1] = { path = path, line = line, n = n }
        end
        table.sort(list, function(a, b) return a.n > b.n end)
        out.unknown[#out.unknown + 1] = { what = what, n = c.unknowns[what] or 0, sites = list }
    end
    for _, r in ipairs(c:profileReport((simMs - (fights.jumpedMs or 0)) / 1000)) do
        local at = sites.handlers[r.plugin .. "\0" .. r.key]
        out.handlers[#out.handlers + 1] = { plugin = r.plugin, key = r.key, calls = r.calls, kbps = r.kbPerSecond,
            gameAvg = r.gameMsAverage, gameMax = r.gameMsMost, path = at and at[1], line = at and at[2] }
    end
    local f = assert(io.open(FINDINGS, "w"))
    f:write(dofile(HERE .. "jsonout.lua").encode(out))
    f:close()
    local lf = assert(io.open(FINDINGS .. ".lines", "w"))
    for src, ran in pairs(clientMod.COVER) do
        local nums = {}
        for l in pairs(ran) do nums[#nums + 1] = l end
        table.sort(nums)
        lf:write(src, "\t", table.concat(nums, ","), "\n")
    end
    lf:close()
    print("trace written to " .. FINDINGS)
end
