-- leak checks: panels reopened, idle, world churn, relog, event repeats, reloads and dependency reloads
local S = ...
local clientMod, c, holders, dir, reloads, seconds, root, name, handlers, fire, copy, store, game, finds, stimulus, net, httpTick, fights, step, run, EVENTS, payloadCtx, HOSTED, fireHosted, progress, storm, CLICK_ROUNDS, keptTotal, clickRound, storeKB, censusRoots, loadsMs, findsAtLoad =
    S.clientMod, S.c, S.holders, S.dir, S.reloads, S.seconds, S.root, S.name, S.handlers, S.fire, S.copy, S.store, S.game, S.finds, S.stimulus, S.net, S.httpTick, S.fights, S.step, S.run, S.EVENTS, S.payloadCtx, S.HOSTED, S.fireHosted, S.progress, S.storm, S.CLICK_ROUNDS, S.keptTotal, S.clickRound, S.storeKB, S.censusRoots, S.loadsMs, S.findsAtLoad

-- no reload: panels reopened, then idle
local REOPENS = tonumber(os.getenv("RS3_SIM_REOPENS")) or 5
local SOAK = tonumber(os.getenv("RS3_SIM_SOAK")) or 20
local playerLines = {}
for ev in pairs(HOSTED) do
    if handlers[ev] and next(handlers[ev]) and EVENTS[ev] then
        progress("reopen", ev)
        local kb, kept = c:luaKB(), keptTotal()
        for i = 1, REOPENS do
            fireHosted(ev, EVENTS[ev], i)
            step(2)
        end
        local after = c:luaKB()
        playerLines[#playerLines + 1] = ("%s reopened %d times: %+.1f KB, %+.1f kept callbacks a time"):format(
            ev, REOPENS, (after - kb) / REOPENS, (keptTotal() - kept) / REOPENS)
    end
end
fights.lap("panels reopened")
progress("idle", SOAK)
local soakKB = c:luaKB()
run(SOAK)
local soakGrew = c:luaKB() - soakKB
playerLines[#playerLines + 1] = ("idle %gs: %+.1f KB (%+.1f KB a minute)"):format(SOAK, soakGrew, soakGrew * 60 / SOAK)
fights.lap("idle")

-- world churn: fresh entities arrive, then leave
local CHURN = tonumber(os.getenv("RS3_SIM_CHURN")) or 20
local PAIRS = { NPCEntityAdded = "NPCEntityRemoved", PlayerEntityAdded = "PlayerEntityRemoved",
    ObjStackEntityAdded = "ObjStackEntityRemoved", LocAdded = "LocRemoved" }
local paired = {}
for add, rem in pairs(PAIRS) do
    paired[add], paired[rem] = true, true
    if handlers[add] and next(handlers[add]) and EVENTS[add] then
        progress("churn", add)
        local kbs, kept = {}, 0
        for cycle = 1, 3 do
            local sent = {}
            for i = 1, CHURN do
                sent[i] = stimulus.payload(EVENTS[add], cycle * 1000 + i, payloadCtx, add)
                fire(add, sent[i])
            end
            step(2)
            -- the same entities leave
            for i = 1, CHURN do
                fire(rem, stimulus.payload(EVENTS[rem] or EVENTS[add], cycle * 1000 + i, payloadCtx, rem))
            end
            step(2)
            kbs[cycle] = c:luaKB()
            if cycle == 1 then kept = keptTotal() end
        end
        local cleans = handlers[rem] and next(handlers[rem]) and "" or " (no Removed handler)"
        playerLines[#playerLines + 1] = ("churn %s, %d a cycle: %+.1f KB, %+.1f kept callbacks a cycle%s"):format(
            add, CHURN, (kbs[3] - kbs[1]) / 2, (keptTotal() - kept) / 2, cleans)
    end
end

fights.lap("world churn")

-- log out, log in, hop worlds
local function gameState(old, new)
    local p = stimulus.payload(EVENTS.GameStateChanged, 1, payloadCtx, "GameStateChanged")
    p.oldState, p.newState = old, new
    fire("GameStateChanged", p)
    step(2)
end
if handlers.GameStateChanged and next(handlers.GameStateChanged) then
    progress("relog")
    local GS, kbs, kept = game.GameState, {}, 0
    for cycle = 1, 3 do
        gameState(GS.GAME, GS.LOGINSCREEN)
        gameState(GS.LOGINSCREEN, GS.LOADING)
        gameState(GS.LOADING, GS.GAME)
        gameState(GS.GAME, GS.SWITCH_WORLD)
        gameState(GS.SWITCH_WORLD, GS.LOADING)
        for _, ev in ipairs({ "WorldCreated", "RegionCreated" }) do
            fire(ev, EVENTS[ev] and stimulus.payload(EVENTS[ev], cycle, payloadCtx, ev) or nil)
        end
        gameState(GS.LOADING, GS.GAME)
        kbs[cycle] = c:luaKB()
        if cycle == 1 then kept = keptTotal() end
    end
    playerLines[#playerLines + 1] = ("relog and world hop: %+.1f KB, %+.1f kept callbacks a cycle"):format(
        (kbs[3] - kbs[1]) / 2, (keptTotal() - kept) / 2)
end

fights.lap("relog and world hop")

-- every other event, many times over
local REPEAT = tonumber(os.getenv("RS3_SIM_REPEAT")) or 40
local NOT_REPEATED = { Logic = true, Draw = true, ServerLogic = true, GameStateChanged = true }
for ev, fields in pairs(EVENTS) do
    if not NOT_REPEATED[ev] and not HOSTED[ev] and not paired[ev] and handlers[ev] and next(handlers[ev]) then
        progress("repeat", ev)
        for k = 1, 10 do fire(ev, fields and stimulus.payload(fields, 2000 + k, payloadCtx, ev) or nil) end
        step(1)
        -- RS3_SIM_TRACE_NEW: who makes components during a repeat
        local realNew = clientMod.fake.new
        if os.getenv("RS3_SIM_TRACE_NEW") then
            local shown = 0
            clientMod.fake.new = function(...)
                shown = shown + 1
                if shown <= 2 then io.stderr:write("NEW during repeat " .. ev .. "\n" .. debug.traceback() .. "\n") end
                return realNew(...)
            end
        end
        local kb, kept = c:luaKB(), keptTotal()
        local rawBefore = collectgarbage("count")
        for k = 1, REPEAT do fire(ev, fields and stimulus.payload(fields, 3000 + k, payloadCtx, ev) or nil) end
        step(2)
        clientMod.fake.new = realNew
        if os.getenv("RS3_SIM_TRACE_NEW") then
            local after = c:luaKB()
            io.stderr:write(("repeat %s: luaKB %+.1f, raw heap %+.1f KB\n"):format(ev, after - kb, collectgarbage("count") - rawBefore))
        end
        local per = (c:luaKB() - kb) / REPEAT
        if per >= 0.1 or keptTotal() > kept then
            playerLines[#playerLines + 1] = ("repeat %s x%d: %+.2f KB, %+.2f kept callbacks a fire"):format(
                ev, REPEAT, per, (keptTotal() - kept) / REPEAT)
            -- what grew: a census each side of a second round, only for events that grew
            local depth, top = tonumber(os.getenv("RS3_SIM_GREW_DEPTH")) or 4, tonumber(os.getenv("RS3_SIM_GREW")) or 3
            local before = holders.census(censusRoots, depth)
            for k = 1, REPEAT do fire(ev, fields and stimulus.payload(fields, 4000 + k, payloadCtx, ev) or nil) end
            step(2)
            for _, g in ipairs(holders.grew(before, holders.census(censusRoots, depth), top)) do
                playerLines[#playerLines + 1] = ("  grew %+.1f KB %+d objects  %s"):format(g.bytes / 1024, g.n, g.path:sub(1, 120))
            end
        end
    end
end

local heap, saved, census = { c:luaKB() }, { storeKB() }, {}
for r = 1, reloads do
    if fights.late() then break end
    fights.lap(r == 1 and "event repeats" or ("reload " .. (r - 1)))
    -- start settings back; flags flipped every other reload
    c:poff(name)
    for k, v in pairs(fights.settingsAtStart or {}) do
        store[k] = copy(v)
        if fights.reach and r % 2 == 0 and type(store[k]) == "table" then
            for field, value in pairs(store[k]) do
                if type(value) == "boolean" then store[k][field] = not value end
            end
        end
    end
    c:pon(name)
    loadsMs[#loadsMs + 1] = c.plugins[name].lastLoadMs
    run(seconds)
    if fights.reach then fights.settle(120) end
    storm()
    if CLICK_ROUNDS > 0 then clickRound() end
    heap[#heap + 1] = c:luaKB() - fights.censusKB
    saved[#saved + 1] = storeKB()
    if r >= reloads - 1 then
        local before = c:luaKB()
        census[#census + 1] = holders.census(censusRoots, 4)
        fights.censusKB = fights.censusKB + c:luaKB() - before
    end
end
-- the plugin's own copies, before its dependencies reload
local mainCopies, mainLoads = c:copies(name), c.plugins[name].loads
-- snapshot before PrettyUI reloads
local keptSnap = { c:keptCallbacks() }
local chainLines = {}
do
    local pm, targets = c.plugins[name], {}
    for env in pairs(pm.copies) do
        if env ~= pm.env then targets[env] = true end
    end
    if next(targets) then
        local function where(f)
            local src = debug.getinfo(f, "S")
            local s = src.source:gsub("\\", "/")
            local who = s:find(dir, 1, true) and name or s:find(root, 1, true) and "dependency" or "model"
            return who, src.short_src:match("[^/\\]+$") .. ":" .. src.linedefined
        end
        local function describe(obj)
            if type(obj) == "function" then
                local who, at = where(obj)
                return who .. " fn " .. at
            elseif type(obj) == "table" and c.byEnv[obj] then
                return "ENV " .. c.byEnv[obj].name
            elseif type(obj) == "table" and rawget(obj, "_kind") then
                return "component " .. tostring(rawget(obj, "_kind")) .. (rawget(obj, "_destroyed") and " (destroyed)" or "")
            end
            return type(obj)
        end
        local owned = function(obj) return type(obj) == "function" and where(obj) == name end
        local roots = { { debug.getregistry(), "registry" }, { c, "client" }, { game, "game" }, { handlers, "events" } }
        local paths = holders.all(roots, targets, owned, 10)
        chainLines[1] = ("chains holding them: %d"):format(#paths)
        for i, path in ipairs(paths) do
            local parts = {}
            for _, s in ipairs(path) do parts[#parts + 1] = s.how .. " > " .. describe(s.obj) end
            chainLines[#chainLines + 1] = ("  %d. %s"):format(i, table.concat(parts, " | "))
        end
    end
end

-- dependency reloads; dependents go off [played]
local DEP_RELOADS = tonumber(os.getenv("RS3_SIM_DEP_RELOADS")) or 3
local depLines = {}
for alias, dep in pairs(fights.late() and {} or c.plugins[name].deps) do
    progress("dependency", dep)
    local depLoadsBefore = c.plugins[dep].loads
    local kbs = {}
    for cycle = 1, DEP_RELOADS do
        c:prl(dep)
        if c.plugins[name].env == nil then c:pon(name) end
        run(seconds)
        storm()
        if CLICK_ROUNDS > 0 then clickRound() end
        kbs[cycle] = c:luaKB() - fights.censusKB
    end
    -- settle: pending requests and callbacks finish before counting
    run(seconds)
    net.drain(15, httpTick)
    kbs[#kbs] = c:luaKB() - fights.censusKB
    local oldDep = 0
    for _, n in ipairs(c:copies(dep)) do
        if n ~= c.plugins[dep].loads and n > depLoadsBefore - 1 then oldDep = oldDep + 1 end
    end
    fights.lap("dependency " .. dep .. " reloaded")
    depLines[#depLines + 1] = ("dependency %s (%s) reloaded %d times: %d old copies of it kept, %+.0f KB a cycle"):format(
        alias, dep, DEP_RELOADS, oldDep, #kbs > 1 and (kbs[#kbs] - kbs[1]) / (#kbs - 1) or 0)
end
local loadParts = {}
for i, ms in ipairs(loadsMs) do
    loadParts[i] = ("%.1f"):format(ms)
end
local loaded = c.plugins[name]
print(("load in game, estimated: %s ms (%.0f KB compiled at load, %.1f ms of it fixed, %d files required at %.1f ms each)")
    :format(table.concat(loadParts, " "), loaded.loadBytes / 1024, c.GAME.reloadFixedMs, loaded.loadFiles or 0,
        c.GAME.requireMsPerFile))
-- window parts on one screen, most at once
for host, parts in pairs(c.parts) do
    if parts.peak >= 200 then
        local by = {}
        for at, n in pairs(parts.atPeak) do by[#by + 1] = { at = at, n = n } end
        table.sort(by, function(a, b) return a.n > b.n or (a.n == b.n and a.at < b.at) end)
        local top = {}
        for i = 1, math.min(5, #by) do top[i] = ("%s x%d"):format(by[i].at, by[i].n) end
        print(("window parts on %d:%d: peak %d of %d (%.0f%%), most from %s"):format(host._props.interfaceID or -1,
            host._props.staticID or -1, parts.peak, clientMod.MAX_PARTS, parts.peak / clientMod.MAX_PARTS * 100,
            table.concat(top, ", ")))
    end
end
print(("Inventory.Find: %d calls, %d of them in the first load"):format(finds.total, findsAtLoad))

--

return { playerLines = playerLines, heap = heap, saved = saved, census = census, mainCopies = mainCopies, mainLoads = mainLoads, keptSnap = keptSnap, chainLines = chainLines, depLines = depLines }
