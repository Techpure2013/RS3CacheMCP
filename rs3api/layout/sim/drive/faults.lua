-- game failures switched on and off, error handlers forced, never-run functions called directly
local S = ...
local clientMod, c, world, name, handlers, fire, store, game, HELD, finds, stimulus, fights, step, run, keptTotal, simMs_live =
    S.clientMod, S.c, S.world, S.name, S.handlers, S.fire, S.store, S.game, S.HELD, S.finds, S.stimulus, S.fights, S.step, S.run, S.keptTotal, S.simMs_live

-- game failures: normal, broken, normal again
fights.FAULTS = {
    { name = "requests fail with a server error", source = "played: status errors keep the body",
        on = function() clientMod.FAULT = { http = "status" } end,
        used = function() return (clientMod.SENT or 0) > 0 end, unused = "it sent no web requests in the whole run",
        hit = function(p) return p.sent > 0 end },
    { name = "requests can't connect", source = "inferred",
        on = function() clientMod.FAULT = { http = "transport" } end,
        used = function() return (clientMod.SENT or 0) > 0 end, unused = "it sent no web requests in the whole run",
        hit = function(p) return p.sent > 0 end },
    { name = "requests answer with a web page instead of data", source = "inferred",
        on = function() clientMod.FAULT = { http = "garbage" } end,
        used = function() return (clientMod.SENT or 0) > 0 end, unused = "it sent no web requests in the whole run",
        hit = function(p) return p.sent > 0 end },
    { name = "network permission switched off", source = "docs: OptionalPermissionChanged; 403 inferred",
        on = function()
            clientMod.FAULT = { http = "denied" }
            fire("OptionalPermissionChanged", { permissionName = "httpAccess", enabled = false })
        end,
        off = function() fire("OptionalPermissionChanged", { permissionName = "httpAccess", enabled = true }) end,
        used = function()
            return (clientMod.SENT or 0) > 0 or (handlers.OptionalPermissionChanged and next(handlers.OptionalPermissionChanged)) ~= nil
        end,
        unused = "it sent no web requests and never listens for permission changes",
        hit = function(p) return p.sent > 0 or (handlers.OptionalPermissionChanged and next(handlers.OptionalPermissionChanged)) ~= nil end },
    { name = "every NPC and ground item leaves", source = "docs: *EntityRemoved",
        on = function()
            for _, kind in ipairs({ "NPCEntity", "ObjStackEntity" }) do
                for _, e in ipairs(world.alive(kind)) do
                    world.remove(kind, e)
                    local field = kind == "NPCEntity" and "npcEntity" or "objStackEntity"
                    local p = { [field] = e }
                    clientMod.USERDATA[p] = true
                    fire(kind:gsub("Entity$", "") .. "EntityRemoved", p)
                end
            end
        end,
        hit = function()
            return (handlers.NPCEntityRemoved and next(handlers.NPCEntityRemoved)
                or handlers.ObjStackEntityRemoved and next(handlers.ObjStackEntityRemoved)) ~= nil
        end },
    { name = "game interfaces close", source = "inferred: GetInterface and GetComponent read nil",
        on = function()
            local api = c.ui.Interfaces
            fights.ifaceApi = { api.GetInterface, api.GetComponent }
            api.GetInterface = function() clientMod.IFACE_READS = (clientMod.IFACE_READS or 0) + 1 return nil end
            api.GetComponent = function() clientMod.IFACE_READS = (clientMod.IFACE_READS or 0) + 1 return nil end
        end,
        off = function()
            local api = c.ui.Interfaces
            api.GetInterface, api.GetComponent = fights.ifaceApi[1], fights.ifaceApi[2]
        end,
        hit = function(p) return p.ifaceReads > 0 end },
    { name = "inventories read as not held", source = "played: unheld reads isValid false, no slots",
        on = function()
            fights.heldAway = {}
            for k, v in pairs(HELD) do fights.heldAway[k] = v end
            for k in pairs(fights.heldAway) do HELD[k] = nil end
        end,
        off = function() for k, v in pairs(fights.heldAway) do HELD[k] = v end end,
        used = function() return finds.total > 0 end, unused = "it never looked up an inventory in the whole run",
        hit = function(p) return p.finds > 0 end },
    { name = "saves are refused", source = "inferred, from a plugin's own note of a size limit",
        on = function() clientMod.FAULT = { dbRefuse = true } end,
        used = function() return (clientMod.SETS or 0) > 0 end, unused = "it saved nothing in the whole run",
        hit = function(p) return p.sets > 0 end },
}

-- a kill, a few clicks, time
local function phase(secs, clicks)
    local errors, sent, ok = #c.errors, clientMod.SENT or 0, clientMod.SUCCEEDED or 0
    local sets, found, ifaceReads = clientMod.SETS or 0, finds.total, clientMod.IFACE_READS or 0
    local seen = {}
    if clientMod.COVER then
        for src, lines in pairs(clientMod.COVER) do
            local copyOf = {}
            for ln in pairs(lines) do copyOf[ln] = true end
            seen[src] = copyOf
        end
    end
    stimulus.explore(c, step, clicks or 40)
    run(secs / 2)
    fights.jump(130)
    run(secs / 2)
    local newLines = {}
    for src, lines in pairs(clientMod.COVER or {}) do
        for ln in pairs(lines) do
            if not (seen[src] and seen[src][ln]) then
                newLines[src] = newLines[src] or {}
                table.insert(newLines[src], ln)
            end
        end
    end
    local messages = {}
    for i = errors + 1, #c.errors do
        local m = c.errors[i]:gsub("%d+", "N")
        messages[m] = (messages[m] or 0) + 1
    end
    return { errors = #c.errors - errors, messages = messages, sent = (clientMod.SENT or 0) - sent,
        succeeded = (clientMod.SUCCEEDED or 0) - ok, lines = newLines, secs = secs + 130,
        sets = (clientMod.SETS or 0) - sets, finds = finds.total - found, ifaceReads = (clientMod.IFACE_READS or 0) - ifaceReads }
end

-- saved keys and their sizes in entries
local function savedShape()
    local out = {}
    local function count(v, depth)
        if type(v) ~= "table" or depth > 3 then return 1 end
        local n = 0
        for _, x in pairs(v) do n = n + count(x, depth + 1) end
        return n
    end
    for k, v in pairs(store) do out[k] = count(v, 0) end
    return out
end

-- each plugin pcall fails once
fights.forceHandlers = function()
    -- plugins read these from the client's shared globals
    local G = c.G
    local realPcall, realXpcall = rawget(G, "pcall") or pcall, rawget(G, "xpcall") or xpcall
    local fired = {}
    local function mine(source)
        return type(source) == "string" and c:_isPluginSource(source)
    end
    local function forced()
        local info = debug.getinfo(3, "Sl")
        if not info or not mine(info.source) then return nil end
        local key = info.source .. ":" .. info.currentline
        if fired[key] then return nil end
        fired[key] = { source = info.source, line = info.currentline, at = simMs_live(), errorsBefore = #c.errors }
        return "forced failure (test) at " .. info.short_src .. ":" .. info.currentline
    end
    rawset(G, "pcall", function(fn, ...)
        local msg = forced()
        if msg then return false, msg end
        return realPcall(fn, ...)
    end)
    rawset(G, "xpcall", function(fn, handler, ...)
        local msg = forced()
        if msg then return false, handler(msg) end
        return realXpcall(fn, handler, ...)
    end)
    local seen = {}
    for src, lines in pairs(clientMod.COVER or {}) do
        local copyOf = {}
        for ln in pairs(lines) do copyOf[ln] = true end
        seen[src] = copyOf
    end
    local during = phase(20)
    rawset(G, "pcall", realPcall)
    rawset(G, "xpcall", realXpcall)
    local after = phase(5)
    -- errors to the site forced before them
    local sites = {}
    for key, f in pairs(fired) do
        f.key, f.errors, f.lines = key, {}, {}
        sites[#sites + 1] = f
    end
    table.sort(sites, function(a, b) return a.at < b.at or (a.at == b.at and a.key < b.key) end)
    for i, f in ipairs(sites) do
        local upto = sites[i + 1] and sites[i + 1].errorsBefore or nil
        for k = f.errorsBefore + 1, upto or #c.errors - after.errors do
            f.errors[#f.errors + 1] = c.errors[k]
        end
    end
    -- new lines to the nearest site above
    for src, lines in pairs(during.lines) do
        for _, ln in ipairs(lines) do
            local best
            for _, f in ipairs(sites) do
                if f.source == src and f.line <= ln and (best == nil or f.line > best.line) then best = f end
            end
            if best then table.insert(best.lines, ln) end
        end
    end
    for _, f in ipairs(sites) do table.sort(f.lines) end
    return { sites = sites, afterErrors = after.errors, afterMessages = after.messages }
end

-- never-run functions, called directly
fights.forceCalls = function(targets)
    local p = c.plugins[name]
    if not (p and p.env and targets and #targets > 0) then return {} end
    local want = {}
    for _, t in ipairs(targets) do want[t.source .. ":" .. t.line] = t end
    local found, seen, queue, visits = {}, {}, {}, 0
    -- every function met: source, first and last line
    local met = {}
    local function push(v)
        if (type(v) == "table" or type(v) == "function") and not seen[v] and not clientMod.USERDATA[v] then
            seen[v] = true
            queue[#queue + 1] = v
        end
    end
    local function walk()
        while #queue > 0 and visits < 300000 do
            local v = table.remove(queue)
            visits = visits + 1
            if type(v) == "function" then
                local info = debug.getinfo(v, "S")
                local key = info.source .. ":" .. info.linedefined
                if want[key] and not found[key] then found[key] = v end
                met[#met + 1] = { fn = v, source = info.source, first = info.linedefined, last = info.lastlinedefined }
                for i = 1, 255 do
                    local n, up = debug.getupvalue(v, i)
                    if n == nil then break end
                    push(up)
                end
            else
                for k, x in next, v do
                    push(k)
                    push(x)
                end
            end
        end
    end
    for _, sim in ipairs({ c, c.G, game, store, world, handlers }) do if sim then seen[sim] = true end end
    push(p.env)
    push(rawget(p.env, "__PACKAGES_LOADED"))
    for _, list in pairs(handlers) do for _, fn in pairs(list) do push(fn) end end
    walk()
    local NUM = { "tick", "now", "count", "amount", "size", "width", "height", "level", "value", "index", "delta",
        "ms", "secs", "time", "epoch", "kills", "limit", "max", "min", "x", "y", "w", "h", "n", "i", "id", "at" }
    local STR = { "name", "text", "msg", "message", "key", "title", "label", "source", "kind", "mode", "query", "str" }
    local function guess(param)
        local low = param:lower()
        if low:match("^on%u") or param:match("^on%u") or low:match("fn$") or low:match("cb$") or low:find("callback") then
            return function() return clientMod.PROBE end
        end
        if low:match("^is") or low:match("^has") or low:match("^can") or low == "force" or low == "finish" then return true end
        for _, w in ipairs(STR) do if low == w or low:match(w .. "$") then return "Dragon bones" end end
        for _, w in ipairs(NUM) do if low == w or low:match(w .. "$") or low:match("id$") then return 100 end end
        return clientMod.PROBE
    end
    -- made inside another function: call that one
    local via, called = {}, {}
    local function enclosing(t)
        local best
        for _, m in ipairs(met) do
            if m.source == t.source and m.first < t.line and t.line <= m.last and (best == nil or m.first > best.first) then
                best = m
            end
        end
        return best
    end
    for _ = 1, 3 do
        local any = false
        for key, t in pairs(want) do
            local outer = not found[key] and enclosing(t)
            if outer then
                via[key] = outer
                if not called[outer.fn] then
                    called[outer.fn] = true
                    local info, args = debug.getinfo(outer.fn, "u"), {}
                    for i = 1, info.nparams do args[i] = guess(debug.getlocal(outer.fn, i) or "arg") end
                    clientMod.FORCED_CALL = true
                    local got = table.pack(c:_enter(p, "forced call " .. t.name .. "'s maker", outer.fn,
                        table.unpack(args, 1, info.nparams)))
                    clientMod.FORCED_CALL = nil
                    for i = 1, got.n do push(got[i]) end
                    step(1)
                    any = true
                end
            end
        end
        if not any then break end
        walk()
    end
    local results = {}
    for key, t in pairs(want) do
        local fn = found[key]
        if fn == nil then
            local outer = via[key]
            results[#results + 1] = { name = t.name, source = t.source, line = t.line, found = false,
                maker = outer and outer.first or nil }
        else
            local info, args = debug.getinfo(fn, "u"), {}
            for i = 1, info.nparams do args[i] = guess(debug.getlocal(fn, i) or "arg") end
            local before = #c.errors
            clientMod.FORCED_CALL = true
            c:_enter(p, "forced call " .. t.name, fn, table.unpack(args, 1, info.nparams))
            clientMod.FORCED_CALL = nil
            results[#results + 1] = { name = t.name, source = t.source, line = t.line, found = true,
                error = #c.errors > before and c.errors[#c.errors] or nil }
            step(1)
        end
    end
    table.sort(results, function(a, b) return a.source < b.source or (a.source == b.source and a.line < b.line) end)
    return results
end

-- a failure the plugin could not meet, its checks unrun
fights.unexercised = function(f)
    local why = "not exercised: " .. f.unused
    local checks = {}
    for i, name in ipairs({ "no uncaught error while it failed", "no error repeated", "no retry storm",
        "back to normal after", "saved data kept", "nothing left behind" }) do
        checks[i] = { name, "skip", why }
    end
    return { name = f.name, source = f.source, checks = checks, during = {}, exercised = false,
        afterLines = {}, messages = {}, unused = f.unused }
end

fights.faultTest = function()
    local results = {}
    for _, f in ipairs(fights.FAULTS) do
        if f.used and not f.used() then
            results[#results + 1] = fights.unexercised(f)
            goto nextFault
        end
        local before = phase(5, 10)
        local saved, kept, live = savedShape(), keptTotal(), stimulus.live(c)
        f.on()
        local broken = phase(10)
        clientMod.FAULT = nil
        if f.off then f.off() end
        local after = phase(10, 20)
        local lost = {}
        for k, n in pairs(savedShape()) do saved[k] = saved[k] and { saved[k], n } end
        for k, v in pairs(saved) do
            if type(v) ~= "table" then
                lost[#lost + 1] = k .. " gone"
            elseif v[2] < v[1] * 0.9 then
                lost[#lost + 1] = ("%s %d to %d entries"):format(k, v[1], v[2])
            end
        end
        local repeated = 0
        for _, n in pairs(broken.messages) do repeated = math.max(repeated, n) end
        local perMin = function(p) return p.sent * 60 / p.secs end
        local exercised = f.hit == nil or f.hit(broken)
        local checks = {
            { "no uncaught error while it failed", broken.errors == 0, ("%d errors"):format(broken.errors) },
            { "no error repeated", repeated <= 3, ("most repeated: %d times"):format(repeated) },
            { "no retry storm", perMin(broken) <= math.max(30, 2 * perMin(before)),
                ("%.0f requests a minute failing, %.0f before"):format(perMin(broken), perMin(before)) },
            { "back to normal after", after.errors == 0 and (before.succeeded == 0 or after.succeeded > 0),
                ("%d errors after, %d requests succeeded after"):format(after.errors, after.succeeded) },
            { "saved data kept", #lost == 0, #lost == 0 and "every saved key kept" or table.concat(lost, "; ") },
            { "nothing left behind", keptTotal() <= kept + 5 and stimulus.live(c) <= live + 50,
                ("kept callbacks %d to %d, live components %d to %d"):format(kept, keptTotal(), live, stimulus.live(c)) },
        }
        if not exercised then
            for _, chk in ipairs(checks) do chk[2], chk[3] = "skip", "not exercised: the plugin never used what was broken" end
        end
        results[#results + 1] = { name = f.name, source = f.source, checks = checks, during = broken.lines,
            exercised = exercised,
            afterLines = after.lines, messages = broken.messages }
        ::nextFault::
    end
    return results
end

