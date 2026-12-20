-- Plugin host for reload tests, on uifake.
--
-- local client = dofile(LAYOUT .. "client.lua").new({ game = globals })
-- client:plugin("prettyui", dir)
-- client:plugin("quest-helper", dir, { prettyui = "prettyui" })
-- client:pon(name), client:poff(name), client:prl(name)
--
-- [played] seen in game, [inferred] untested

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local fake = dofile(HERE .. "uifake.lua")
local csvm = dofile(HERE .. "csvm.lua")

local client = {}
client.__index = client
client.fake = fake
client.IFACES = HERE .. "../../data/client/ifaces/"

-- instance the methods report to
local current

local LUA = {
    "assert", "error", "ipairs", "pairs", "next", "pcall", "xpcall", "print", "select", "type", "tonumber",
    "tostring", "rawequal", "rawget", "rawset", "rawlen", "setmetatable", "getmetatable", "load",
    "string", "table", "math", "coroutine", "collectgarbage", "_VERSION",
}

-- cache kinds to component kinds
local KIND = { [0] = "Layer", [3] = "Rectangle", [4] = "Text", [5] = "Sprite", [6] = "Model" }

-- flagged copies, from probes.py
client.PROBED = nil

local function normPath(p)
    return (p:gsub("\\", "/"):lower())
end

--- A plugin file's chunk, flagged when it can be
function client.loadSource(path, env)
    if client.LOADED then client.LOADED[#client.LOADED + 1] = path end
    local copy = client.PROBED and client.PROBED.files[normPath(path)]
    if copy then
        local f = assert(io.open(copy, "rb"))
        local text = f:read("a")
        f:close()
        return load(text, "@" .. path, "t", env)
    end
    return loadfile(path, "t", env)
end

-- a statement's first run: covered, forced
function client.probeHit(id)
    local p = client.PROBED.probes[id]
    if p == nil then return end
    if client.COVER then
        local ran = client.COVER[p.src]
        if ran == nil then
            ran = {}
            client.COVER[p.src] = ran
        end
        for _, r in ipairs(p.rows) do ran[r] = true end
    end
    local plan = client.FORCE and client.FORCE_BY and client.FORCE_BY[normPath(p.src)]
    if plan then
        for _, line in ipairs({ p.line, table.unpack(p.alt or {}) }) do
            local entry = plan[line]
            if entry and not entry.done then
                entry.done = true
                -- level 4 is the plugin
                client.FORCE_APPLY(entry, 4)
            end
        end
    end
end

-- callback source, forced values too
-- a function's source, once per function, for the line hook
local srcOf = setmetatable({}, { __mode = "k" })
-- per function: plugin code or not; a caller's source when it is
local pluginFn = setmetatable({}, { __mode = "k" })
local pluginSrcOf = setmetatable({}, { __mode = "k" })

local function fnInfo(fn)
    if type(fn) == "function" then return debug.getinfo(fn, "S") end
    return { source = "=forced value", short_src = "forced value", linedefined = 0 }
end

local function hookName(hook)
    return (tostring(hook):gsub("^ui%.Hook%.", ""))
end

-- client.SITES: plugin lines, trace pass
local pluginSrc = {}

--- Is a chunk source a plugin file
function client:_isPluginSource(src)
    local known = pluginSrc[src]
    if known ~= nil then return known end
    local yes = false
    if src:sub(1, 1) == "@" then
        local path = src:sub(2):gsub("\\", "/"):lower()
        for _, p in pairs(self.plugins) do
            local dir = p.dir:gsub("\\", "/"):lower()
            if path:sub(1, #dir) == dir then
                yes = true
                break
            end
        end
    end
    pluginSrc[src] = yes
    return yes
end

--- Plugin frames, innermost first
function client:_frames(level, most)
    local out = {}
    for l = level, level + 80 do
        if #out >= most then break end
        local info = debug.getinfo(l, "Sl")
        if info == nil then break end
        if info.currentline > 0 and self:_isPluginSource(info.source) then
            out[#out + 1] = { info.source:sub(2), info.currentline }
        end
    end
    return out
end

function client:_unknown(what)
    self.unknowns[what] = (self.unknowns[what] or 0) + 1
    local sites = client.SITES
    if sites then
        local at = self:_frames(3, 1)[1]
        if at then
            local bySite = sites.unknown[what] or {}
            sites.unknown[what] = bySite
            local k = at[1] .. ":" .. at[2]
            bySite[k] = (bySite[k] or 0) + 1
        end
    end
end

-- plugin whose code is running
function client:_caller(level)
    for l = level, level + 60 do
        local info = debug.getinfo(l, "f")
        if info == nil then
            break
        end
        for i = 1, 255 do
            local name, v = debug.getupvalue(info.func, i)
            if name == nil then
                break
            end
            if name == "_ENV" then
                local p = self.byEnv[v]
                if p ~= nil then
                    return p
                end
                break
            end
        end
    end
    -- else the plugin being run
    return self.running
end

--
-- calls into a plugin: allocation, time, the limit
--

client.LIMIT_MS = 1000

-- the model's own code, which in game is the client's C++
local MODEL = { "uifake.lua", "client.lua", "input.lua", "csvm.lua", "plugin_sim.lua", "tests/fake/", "tests\\fake\\" }

-- the real library functions, once a process
local RAW = debug.getregistry().rs3simLib or {}
debug.getregistry().rs3simLib = RAW
local find = RAW.find or string.find

local function isModel(src)
    for _, m in ipairs(MODEL) do
        if find(src, m, 1, true) then
            return true
        end
    end
    return false
end

-- widths are the client's C++ in game: counted, not timed
-- [played] costs measured in game
-- [played] gc-probe 0.3.0, seven loads
client.GAME = {
    -- 273k and 195k a ms; background reads 2.5
    luaFactor = 1.6,
    -- text width, a call plus a char (12-12)
    widthUsPerCall = 0.054,
    widthUsPerChar = 0.0041,
    -- a ui.Text made, its setters charged apart
    componentUs = 3.6,
    -- empty Draw handler, 1000 a frame (12-12)
    handlerUs = 0.87,
    -- 20000 small tables a frame: 4.17 ms (12-12)
    allocUsPerKB = 2.25,
    -- load(); require ran near half that
    compileKBPerMs = 49,
    -- gc-probe's own reload, less its compile
    reloadFixedMs = 6.5,
    -- a part made, less its SetPos and SetSize
    componentKB = 0.2,
    -- full collect: 28.2 ms at 28.3 MB (12-12)
    collectMsPerMB = 1.0,
    -- heap at a plugin's first line
    heapAtStartKB = 1826,
    -- require: 231 KB in 8.5 ms
    requireKBPerMs = 27,
    -- 20 small files in 42.8 ms (12-12)
    requireMsPerFile = 2.1,
    -- [inferred] library calls against lua54
    libFactor = 1.6,
    -- [played] api-check run 3 (12-17)
    -- a method on a part: SetPos, MoveToFront
    placeKB = 0.063,
    placeUs = 0.35,
    -- a field read, a method's lookup included
    readUs = 0.3,
    -- Subscribe, past any method
    subscribeUs = 2.5,
    -- ui.Interfaces:GetComponent, a new handle
    findKB = 0.101,
    -- an entry in a read of entries: a list's, a combo's (run 8)
    listEntryKB = 0.074,
    comboEntryKB = 0.004,
    -- SetEntries, an entry
    entryUs = 0.45,
    findUs = 2,
    -- canvas Add calls
    canvasOpKB = 0.064,
    canvasOpUs = 0.1,
    -- a field written
    fieldUs = 0.3,
    -- a text or sprite part read (run 9)
    subKB = 0.11,
}

--- In-game ms for one call's work
function client.inGameMs(ownMs, chars, built, widths, kb, extraUs)
    local g = client.GAME
    local us = (chars or 0) * g.widthUsPerChar + (widths or 0) * g.widthUsPerCall + (built or 0) * g.componentUs
        + math.max(kb or 0, 0) * g.allocUsPerKB + g.handlerUs + (extraUs or 0)
    return ownMs * g.luaFactor + us / 1000
end

--- In-game ms for a plugin load
function client.loadMs(bytes, mainChunkMs, files)
    local g = client.GAME
    return g.reloadFixedMs + bytes / 1024 / g.compileKBPerMs + mainChunkMs + (files or 0) * g.requireMsPerFile
end

--- Client-side work, uncharged
function client:asModel(fn, ...)
    local st = self.call
    -- already uncharged: nested, or outside a call
    if st == nil or st.inModel then return fn(...) end
    -- the hook bills this to the model
    st.inModel = true
    local kb, t, hookKB = collectgarbage("count"), os.clock(), st.hook
    local result = table.pack(pcall(fn, ...))
    st.inModel = false
    self.modelKB = self.modelKB + (collectgarbage("count") - kb) - (st.hook - hookKB)
    self.modelClock = self.modelClock + (os.clock() - t)
    if not result[1] then error(result[2], 0) end
    return table.unpack(result, 2, result.n)
end

-- coroutines keep the caller's hook
function client.hookedCoroutines()
    local co = {}
    for k, v in pairs(coroutine) do
        co[k] = v
    end
    function co.resume(thread, ...)
        local hook, mask, count = debug.gethook()
        if hook then
            debug.sethook(thread, hook, mask, count)
        else
            debug.sethook(thread)
        end
        return coroutine.resume(thread, ...)
    end
    function co.wrap(fn)
        local thread = coroutine.create(fn)
        return function(...)
            local out = table.pack(co.resume(thread, ...))
            if not out[1] then
                error(out[2], 0)
            end
            return table.unpack(out, 2, out.n)
        end
    end
    return co
end

-- per-call allocation cap
client.CALL_KB_CAP = 128 * 1024

function client:_record(owner, key, kb, ms, widths, chars, built, floor, extraUs)
    local name = owner and owner.name or "?"
    local byKey = self.profile[name] or {}
    self.profile[name] = byKey
    local s = byKey[key]
        or { calls = 0, kb = 0, ms = 0, maxMs = 0, maxWidths = 0, maxChars = 0, chars = 0, built = 0, gameMs = 0, maxGameMs = 0 }
    byKey[key] = s
    s.calls, s.kb, s.ms = s.calls + 1, s.kb + kb, s.ms + ms
    s.kbFloor = s.kbFloor or floor
    s.chars, s.built = s.chars + chars, s.built + (built or 0)
    local game = client.inGameMs(ms, chars, built, widths, kb, extraUs)
    s.gameMs = s.gameMs + game
    if game > s.maxGameMs then
        s.maxGameMs = game
    end
    if ms > s.maxMs then
        s.maxMs = ms
    end
    if widths > s.maxWidths then
        s.maxWidths, s.maxChars = widths, chars
    end
end

-- instructions between count samples, prime against loop aliasing
client.EVERY = 97
-- Lua heap at which a run stops, RS3_SIM_MAX_MB
client.MAX_KB = (tonumber(os.getenv("RS3_SIM_MAX_MB")) or 1536) * 1024
-- one forced call's growth before it is stopped
client.FORCED_CALL_KB = 256 * 1024
-- trace pass: collect every this many KB
client.TRACE_COLLECT_KB = 128 * 1024

-- lua54 instructions a ms here
local function calibrate()
    local start, x = os.clock(), 0
    -- [measured] two instructions a turn
    for i = 1, 30000000 do
        x = x + i
    end
    return 2 * 30000000 / ((os.clock() - start) * 1000)
end
client.PER_MS = calibrate()

-- [played] what reads as userdata
client.USERDATA = setmetatable({}, { __mode = "k" })
client.USERDATA_META = setmetatable({}, { __mode = "k" })

function client.typeOf(v)
    local t = type(v)
    if t == "table" and (client.USERDATA[v] or client.USERDATA_META[debug.getmetatable(v) or v]) then
        return "userdata"
    end
    return t
end

-- [played] running and incremental; stop and restart untested
function client:_pluginCollect(opt, ...)
    opt = opt or "collect"
    local now = collectgarbage("count")
    if opt == "isrunning" then
        return true
    elseif opt == "count" then
        return client.GAME.heapAtStartKB + now - (self.heapBaseKB or now)
    elseif opt == "stop" or opt == "restart" then
        self:_unknown("collectgarbage " .. opt .. " by a plugin: ignored, untested in game")
        return 0
    end
    local result = collectgarbage(opt, ...)
    local after = collectgarbage("count")
    self.freedKB = self.freedKB + math.max(now - after, 0)
    if opt == "collect" then
        local heapKB = client.GAME.heapAtStartKB + math.max(after - (self.heapBaseKB or after), 0)
        self.extraUs = self.extraUs + heapKB / 1024 * client.GAME.collectMsPerMB * 1000
    end
    return result
end

-- [measured] C library calls, timed by wall clock
local LIB = {
    string = { "format", "rep", "gsub", "find", "match", "byte", "char", "upper", "lower", "reverse", "pack",
        "unpack", "sub" },
    table = { "concat", "sort", "insert", "remove", "move", "unpack" },
}

-- wall time of a library call
local function billLib(t, ...)
    local secs = os.clock() - t
    local c = RAW.client
    local st = c and c.call
    if st and not st.inModel then
        st.libCalls = st.libCalls + 1
        if secs > 0 then
            local kb, hook = collectgarbage("count"), st.hook
            st.libTicks = st.libTicks + 1
            if not isModel(debug.getinfo(2, "S").short_src) then
                st.libOwnTicks, st.libSecs = st.libOwnTicks + 1, st.libSecs + secs
            end
            st.hook = hook + (collectgarbage("count") - kb)
        end
    end
    return ...
end

-- a call's library time, less the timer's own
local function libUs(st)
    if st.libTicks == 0 then return 0 end
    local own = st.libCalls * st.libOwnTicks / st.libTicks
    return math.max(st.libSecs * 1e6 - own * (RAW.libOverUs or 0), 0)
end

local function timedLib(fn)
    return function(...)
        local c = RAW.client
        if c == nil or c.call == nil then
            return fn(...)
        end
        -- callbacks are Lua, counted already
        for i = 1, select("#", ...) do
            if type((select(i, ...))) == "function" then
                return fn(...)
            end
        end
        return billLib(os.clock(), fn(...))
    end
end

function client.timeLibraries()
    if RAW.find then return end
    RAW.find = string.find
    for lib, names in pairs(LIB) do
        for _, name in ipairs(names) do
            _G[lib][name] = timedLib(_G[lib][name])
        end
    end
    local gmatch = string.gmatch
    string.gmatch = function(...)
        return timedLib(gmatch(...))
    end
end

-- timer overhead, measured once
local CALIBRATE = "local s = 'a' for _ = 1, 300000 do s:byte() end"

function client:_calibrateLib()
    if RAW.libOverUs then return end
    RAW.libOverUs = 0
    local extra = self.extraUs
    self:_enter(nil, "lib timer", assert(load(CALIBRATE, "=lib timer")))
    local st = self.lastCall
    RAW.libOverUs = st.libOwnTicks > 0 and st.libSecs * 1e6 / (st.libCalls * st.libOwnTicks / st.libTicks) or 0
    self.profile["?"], self.extraUs = nil, extra
end

-- the collector's work, between calls
function client:_collectStep()
    collectgarbage("stop")
    local now = collectgarbage("count")
    local grown = now - (self.gcMark or now)
    if grown > 0 then
        collectgarbage("step", math.ceil(grown))
    end
    self.gcMark = collectgarbage("count")
end

-- [played] a call past 1000 ms errors: wall time, less the model's share
-- costs are the plugin's own instructions: the fakes are C++ in game
-- the hook's own allocation is taken out of every figure
function client:_enter(owner, key, fn, ...)
    if self.depth > 0 then
        return fn(...)
    end
    self.depth, self.running = 1, owner
    local start = os.clock()
    local modelKB0, modelClock0 = self.modelKB, self.modelClock
    local freed0, extra0 = self.freedKB, self.extraUs
    local lines = self.lines
    -- hook KB so far, and the plugin's own count at the last line
    local st = { hook = 0, last = 0, src = nil, line = nil, own = 0, model = 0, inModel = false,
        libCalls = 0, libTicks = 0, libOwnTicks = 0, libSecs = 0 }
    self.call = st
    local widthsBefore, charsBefore, builtBefore = self.widthCalls, self.widthChars, self.built
    local after
    local function finish(...)
        debug.sethook()
        after = collectgarbage("count")
        return ...
    end
    collectgarbage("stop")
    -- client.CALLS: Lua calls by callee and calling plugin
    local calls = client.CALLS
    -- client.COVER: lines run; plugin calls only
    local cover = owner and client.COVER or nil
    local sites = owner and client.SITES or nil
    if sites and fn and owner then
        local hk = owner.name .. "\0" .. key
        if sites.handlers[hk] == nil then
            local fi = fnInfo(fn)
            if self:_isPluginSource(fi.source) then sites.handlers[hk] = { fi.source:sub(2), fi.linedefined } end
        end
    end
    -- client.TRACE_CALLS false: no call counts, leak checks run at full speed
    local mask = (((lines or cover) and not client.PROBED) and "l" or "") .. ((calls or (sites and client.TRACE_CALLS ~= false)) and "c" or "")
    -- an HTTP callback: passes of each plugin line
    local passes, mine = key == "HTTP callback" and owner and {} or nil, {}
    if passes and not mask:find("l", 1, true) then mask = "l" .. mask end
    st.passes = passes
    -- trace pass: bounded hook garbage
    local function trimHook()
        local now = collectgarbage("count")
        if now - (st.trimBase or st.before) < client.TRACE_COLLECT_KB then return end
        collectgarbage("collect")
        if not st.gcOn then collectgarbage("stop") end
        local after = collectgarbage("count")
        st.hook = st.hook - (now - after)
        st.trimBase = after
    end
    -- line counting time, left out of the limit
    local hookSecs = 0
    local function hook(event, line)
        local t0 = passes and os.clock()
        local entry = collectgarbage("count")
        -- forced call guard
        if client.FORCED_CALL and not st.limitHit then
            local grew = entry - st.before
            local secs = os.clock() - start
            if grew > client.FORCED_CALL_KB or secs > 1 then
                st.limitHit = true
                error(("forced call stopped: %.0f MB grown, %.1f s"):format(grew / 1024, secs), 2)
            end
        end
        if entry > client.MAX_KB then
            -- over the cap: stop, say where
            io.stderr:write(("memory cap: Lua heap %.0f MB, over %.0f MB, in %s\n%s\n"):format(entry / 1024,
                client.MAX_KB / 1024, tostring(key), debug.traceback("", 2)))
            io.stdout:flush()
            os.exit(3)
        end
        if event == "call" or event == "tail call" then
            if calls then
                local at = debug.getinfo(2, "S")
                if at.what == "Lua" then
                    local ck = at.short_src .. ":" .. at.linedefined
                    local byOwner = calls[ck] or {}
                    calls[ck] = byOwner
                    local who = owner and owner.name or "client"
                    byOwner[who] = (byOwner[who] or 0) + 1
                end
            end
            -- client calls from plugin lines
            if sites then
                local callee = debug.getinfo(2, "f").func
                local calleeMine = pluginFn[callee]
                if calleeMine == nil then
                    calleeMine = self:_isPluginSource(fnInfo(callee).source)
                    pluginFn[callee] = calleeMine
                end
                if not calleeMine then
                    local caller = debug.getinfo(3, "fl")
                    local callerFn = caller and caller.func
                    local callerSrc = callerFn and pluginSrcOf[callerFn]
                    if callerFn and callerSrc == nil then
                        local s = fnInfo(callerFn).source
                        callerSrc = self:_isPluginSource(s) and s or false
                        pluginSrcOf[callerFn] = callerSrc
                    end
                    if callerSrc and caller.currentline > 0 then
                        local byLine = sites.api[callerSrc] or {}
                        sites.api[callerSrc] = byLine
                        local byName = byLine[caller.currentline] or {}
                        byLine[caller.currentline] = byName
                        local nm = debug.getinfo(2, "n").name or "?"
                        byName[nm] = (byName[nm] or 0) + 1
                    end
                end
            end
            st.hook = st.hook + (collectgarbage("count") - entry)
            if sites then trimHook() end
            if t0 then hookSecs = hookSecs + (os.clock() - t0) end
            return
        end
        -- over the cap: collector back on
        if not st.gcOn and entry - st.before - st.hook > client.CALL_KB_CAP then
            st.gcOn, st.capKB = true, entry - st.before - st.hook
            -- full collect, then restart
            collectgarbage("collect")
            collectgarbage("restart")
            entry = collectgarbage("count")
        end
        if event == "count" and st.inModel then
            st.model = st.model + 1
        elseif event == "count" then
            if client.SAMPLES then
                local at = debug.getinfo(2, "Sl")
                local key = at.short_src:match("[^/\\]+$") .. ":" .. at.currentline
                client.SAMPLES[key] = (client.SAMPLES[key] or 0) + 1
                -- a long call: top lines every 20 s
                if os.clock() > (client.SAMPLE_AT or 20) then
                    client.SAMPLE_AT = os.clock() + 20
                    local top = {}
                    for k, n in pairs(client.SAMPLES) do top[#top + 1] = { k, n } end
                    table.sort(top, function(a, b) return a[2] > b[2] end)
                    io.stderr:write(os.clock(), " in a call\n")
                    for i = 1, math.min(14, #top) do io.stderr:write("    ", top[i][1], " ", top[i][2], "\n") end
                    client.SAMPLES = {}
                end
            end
            local here = debug.getinfo(2, "Sl")
            if isModel(here.short_src) then
                st.model = st.model + 1
            else
                st.own = st.own + 1
                if sites and here.currentline > 0 and self:_isPluginSource(here.source) then
                    local byLine = sites.cpu[here.source] or {}
                    sites.cpu[here.source] = byLine
                    byLine[here.currentline] = (byLine[here.currentline] or 0) + 1
                    -- flagged runs: memory by sample
                    if lines and client.PROBED then
                        local userNow = entry - st.hook - (self.modelKB - modelKB0) + (self.freedKB - freed0)
                        local byAlloc = sites.alloc[here.source] or {}
                        sites.alloc[here.source] = byAlloc
                        byAlloc[here.currentline] = (byAlloc[here.currentline] or 0) + (userNow - (st.lastSample or st.before))
                        st.lastSample = userNow
                    end
                end
            end
            local wall = os.clock() - start - (self.modelClock - modelClock0) - hookSecs
            -- [played] raised once a call
            -- tracing: ten times the limit; forcing three, its loops end sooner
            if not st.limitHit and wall * 1000 * st.own / (st.own + st.model) > client.LIMIT_MS * (client.FORCE and 3 or sites and 10 or 1) then
                st.limitHit = true
                -- [played] the client's text
                error(("Maximum function execution time of %d ms exceeded in Lua (method unknown, line %d)")
                    :format(client.LIMIT_MS, debug.getinfo(2, "l").currentline or -1), 2)
            end
        elseif not st.inModel then
            local fn = debug.getinfo(2, "f").func
            local info = srcOf[fn]
            if info == nil then
                info = debug.getinfo(fn, "S")
                srcOf[fn] = info
            end
            if passes and line then
                local own = mine[info.source]
                if own == nil then
                    own = self:_isPluginSource(info.source)
                    mine[info.source] = own
                end
                if own then
                    local k = info.source .. ":" .. line
                    passes[k] = (passes[k] or 0) + 1
                end
            end
            if cover then
                local ran = cover[info.source]
                if ran == nil then
                    ran = {}
                    cover[info.source] = ran
                end
                ran[line] = true
                -- forced values, once
                local plan = client.FORCE and client.FORCE[info.source]
                local entry = plan and plan[line]
                if entry and not entry.done then
                    entry.done = true
                    client.FORCE_APPLY(entry, 3)
                end
            end
            if lines then
                local userNow = entry - st.hook - (self.modelKB - modelKB0) + (self.freedKB - freed0)
                if st.src ~= nil then
                    local bySrc = lines[st.src] or {}
                    lines[st.src] = bySrc
                    bySrc[st.line] = (bySrc[st.line] or 0) + (userNow - st.last)
                    if sites and st.full and self:_isPluginSource(st.full) then
                        local byLine = sites.alloc[st.full] or {}
                        sites.alloc[st.full] = byLine
                        byLine[st.line] = (byLine[st.line] or 0) + (userNow - st.last)
                    end
                end
                st.src, st.full, st.line, st.last = info.short_src, info.source, line, userNow
            end
        end
        st.hook = st.hook + (collectgarbage("count") - entry)
        if sites then trimHook() end
        if t0 then hookSecs = hookSecs + (os.clock() - t0) end
        -- [measured] lua54 counts the hook's own instructions
        if event == "count" then return debug.sethook(hook, mask, client.EVERY) end
    end
    st.before = collectgarbage("count")
    debug.sethook(hook, mask, client.EVERY)
    local before = st.before
    st.last = before
    local onError = client.TRACE and debug.traceback or tostring
    local errFrames
    if sites then
        local plain = onError
        onError = function(msg)
            errFrames = self:_frames(2, 12)
            return plain(msg)
        end
    end
    local result = table.pack(finish(xpcall(fn, onError, ...)))
    local kb = after - before - st.hook - (self.modelKB - modelKB0) + (self.freedKB - freed0)
    if st.gcOn then
        kb = math.max(kb, st.capKB)
    elseif kb < -64 then
        self:_unknown(("%s: heap fell %.0f KB with the collector stopped (raw %.0f, hook %.0f, model %.0f)")
            :format(key, -kb, after - before, st.hook, self.modelKB - modelKB0))
    end
    st.kb = kb
    self:_collectStep()
    self.depth, self.running, self.call, self.lastCall = 0, nil, nil, st
    self.extraUs = self.extraUs + libUs(st) * client.GAME.libFactor
    self.modelMs = self.modelMs + st.model * client.EVERY / client.PER_MS
    self:_record(owner, key, kb, st.own * client.EVERY / client.PER_MS, self.widthCalls - widthsBefore,
        self.widthChars - charsBefore, self.built - builtBefore, st.gcOn, self.extraUs - extra0)
    if not result[1] then
        self.errors[#self.errors + 1] = key .. ": " .. tostring(result[2])
        if sites then
            sites.errors[#sites.errors + 1] = { plugin = owner and owner.name, call = key,
                message = tostring(result[2]):match("^[^\n]*"), frames = errFrames or {} }
        end
        return nil
    end
    return table.unpack(result, 2, result.n)
end

-- callbacks run through _enter
function fake.fire(c, hook, ...)
    local list = c._hooks[hook]
    if list == nil then
        return nil
    end
    local copy = {}
    for i, l in ipairs(list) do
        copy[i] = l
    end
    local last = nil
    for _, l in ipairs(copy) do
        local info = fnInfo(l.fn)
        local key = ("%s %s:%d"):format(hookName(hook), info.short_src:match("[^/\\]+$"), info.linedefined)
        last = current:_enter(l.owner, key, l.fn, c, ...)
        -- nil counts as true
        if last == false then
            return false
        end
    end
    return last
end

--
-- components
--

local methods = fake.methods
local base = { Subscribe = methods.Subscribe, Destroy = methods.Destroy, Unsubscribe = methods.Unsubscribe,
    DeleteAll = methods.DeleteAll }

-- the game's cost of a call, inside a plugin call
local function charge(us, kb)
    if current == nil or current.call == nil then return end
    current.extraUs = current.extraUs + us
    current.modelKB = current.modelKB - kb
end

--- A game object: its measured size charged
function client.made(kb, fn, ...)
    if current == nil or current.call == nil then return fn(...) end
    local out = current:asModel(fn, ...)
    charge(0, kb)
    return out
end

-- the fake keeps each op: the client's business
for _, name in ipairs({ "AddText", "AddRectangle", "AddOutline", "AddSprite", "AddLine", "AddGradientH", "AddGradientV" }) do
    local add = methods[name]
    methods[name] = function(...)
        charge(client.GAME.canvasOpUs, client.GAME.canvasOpKB)
        if current == nil then return add(...) end
        return current:asModel(add, ...)
    end
end

do
    local compMeta = fake.metas[1]
    local write, read = compMeta.__newindex, compMeta.__index
    compMeta.__newindex = function(c, k, v)
        charge(client.GAME.fieldUs, 0)
        return write(c, k, v)
    end
    -- a method's lookup is a read too
    compMeta.__index = function(c, k)
        local v = read(c, k)
        local made = type(v) == "table" and getmetatable(v) == fake.subMeta
        charge(client.GAME.readUs, made and client.GAME.subKB or 0)
        return v
    end
end

-- listener keeps its plugin
function methods:Subscribe(hook, a, b)
    self = fake.unwrap(self)
    base.Subscribe(self, hook, a, b)
    local key = b ~= nil and a or ""
    local owner = current:_caller(3)
    for _, l in ipairs(self._hooks[hook]) do
        if l.id == key then
            l.owner = owner
        end
    end
    current.hooked[self] = true
end

-- [played] pins the caller until restart
local function throw(message)
    local p = current:_caller(3)
    if p ~= nil and p.env ~= nil then
        current.pinned[#current.pinned + 1] = p.env
    end
    error(message, 3)
end

local NO_HOOKS = "Component doesn't have any active hooks"

-- [played] throws with nothing to remove
function methods:UnsubscribeAll(hook)
    self = fake.unwrap(self)
    if next(self._hooks) == nil then
        throw(NO_HOOKS)
    elseif self._hooks[hook] == nil then
        throw("Component doesn't have any active hook of type " .. hookName(hook))
    end
    self._hooks[hook] = nil
end

-- [played] throws with no hooks at all, keyed or not; keyless without that hook
function methods:Unsubscribe(hook, key)
    self = fake.unwrap(self)
    if next(self._hooks) == nil then
        throw(NO_HOOKS)
    end
    if self._hooks[hook] == nil then
        if key == nil then
            throw("Component doesn't have any active hook of type " .. hookName(hook))
        end
        return
    end
    base.Unsubscribe(self, hook, key)
end

-- live parts in category 0, per static they hang from
-- [reported] a player's client refused ID 4096, 12-16
client.MAX_PARTS = 4096

local function staticOf(comp)
    while comp._parent ~= nil and comp._props.categoryID ~= -1 do comp = comp._parent end
    return comp
end

-- the plugin line that made a part
local function madeAt(plugin)
    if not plugin then return "?" end
    local dir = plugin.dir:gsub("\\", "/"):lower()
    for l = 4, 40 do
        local info = debug.getinfo(l, "Sl")
        if info == nil then break end
        local path = info.source:gsub("\\", "/")
        local _, stop = path:lower():find(dir, 1, true)
        if stop ~= nil then
            return path:sub(stop + 1) .. ":" .. info.currentline
        end
    end
    return "?"
end

local function countPart(c, plugin)
    local host = staticOf(c)
    local at = madeAt(plugin)
    rawset(c, "_host", host)
    rawset(c, "_at", at)
    local parts = current.parts[host] or { live = 0, peak = 0, snapped = 0, byLine = {}, atPeak = {} }
    current.parts[host] = parts
    parts.live = parts.live + 1
    parts.byLine[at] = (parts.byLine[at] or 0) + 1
    parts.peak = math.max(parts.peak, parts.live)
    -- who held them, a tenth apart
    if parts.live > parts.snapped * 1.1 then
        parts.snapped, parts.atPeak = parts.live, {}
        for at, n in pairs(parts.byLine) do parts.atPeak[at] = n end
    end
end

-- ids taken under a static, by category
local function idsOf(host, category)
    local byHost = current.ids[host]
    if byHost == nil then
        byHost = {}
        current.ids[host] = byHost
    end
    local taken = byHost[category]
    if taken == nil then
        taken = {}
        byHost[category] = taken
    end
    return taken
end

local function takeId(c)
    local p = c._props
    if p.categoryID < 0 then return end
    local host = staticOf(c._parent or c)
    idsOf(host, p.categoryID)[p.dynamicID] = c
    rawset(c, "_idHost", host)
end

local function freeId(c)
    local host = rawget(c, "_idHost")
    if not host then return end
    local taken = idsOf(host, c._props.categoryID)
    if taken[c._props.dynamicID] == c then taken[c._props.dynamicID] = nil end
    rawset(c, "_idHost", false)
end

-- [played] lowest free id past the parent's
local function freeIdAfter(parent, category)
    local pp = parent._props
    local start = (pp.categoryID or -1) >= 0 and (pp.dynamicID or -1) + 1 or 0
    local taken = idsOf(staticOf(parent), category)
    local limit = category == 0 and client.MAX_PARTS - 1 or 255
    for id = start, limit do
        if taken[id] == nil then return id end
    end
end

local function dropPart(c)
    local host = rawget(c, "_host")
    local parts = host and current.parts[host]
    if not parts then return end
    local at = rawget(c, "_at")
    parts.live, parts.byLine[at] = parts.live - 1, parts.byLine[at] - 1
    rawset(c, "_host", false)
end

-- [played] callbacks outlive Destroy, children's too
local function destroy(comp)
    comp = fake.unwrap(comp)
    if comp._destroyed then
        return
    end
    base.Destroy(comp)
    dropPart(comp)
    freeId(comp)
    current.dead[comp] = true
    for _, k in ipairs({ table.unpack(comp._children) }) do
        destroy(k)
    end
    if current.dropOnDestroy then
        comp._hooks = {}
    elseif next(comp._hooks) ~= nil then
        current.kept[comp] = true
    end
end
methods.Destroy = destroy

-- a crash the real client has, by plugin line
local function crashed(at, what)
    local seen = client.CRASHES or { order = {} }
    client.CRASHES = seen
    local key = at .. " " .. what
    if seen[key] == nil then
        seen[key] = 0
        seen.order[#seen.order + 1] = key
    end
    seen[key] = seen[key] + 1
end

-- [played] run 7: an empty radio group drawn, divide by zero
function client:frameCheck()
    for r in pairs(self.radios) do
        local drawn = not r._destroyed and #(r._props.entries or {}) == 0
        local at = r
        while drawn and at ~= nil do
            if at._props and at._props.hidden then drawn = false end
            at = at._parent
        end
        if drawn then
            self.radios[r] = nil
            local who = r._creator
            crashed(who and who.name or "?", "an empty RadioGroup drawn")
        end
    end
end

-- [played] MoveToFront after Destroy: a crash (run 4)
do
    local toFront = methods.MoveToFront
    function methods:MoveToFront(...)
        if fake.unwrap(self)._destroyed then
            local info = debug.getinfo(2, "Sl")
            local at = ("%s:%d MoveToFront after Destroy"):format(info.short_src:match("[^/\\]+$"), info.currentline)
            local seen = client.CRASHES or { order = {} }
            client.CRASHES = seen
            if seen[at] == nil then
                seen[at] = 0
                seen.order[#seen.order + 1] = at
            end
            seen[at] = seen[at] + 1
            error("MoveToFront after Destroy: the real client crashes here", 2)
        end
        return toFront(self, ...)
    end
end

-- entries live in the client: the fake's tables are its own
for _, name in ipairs({ "Add", "SetEntries", "Clear", "Remove", "Select", "SetEntrySelected", "UnselectAll",
    "GetEntrySelected", "HasEntry", "SetSelectionLimits", "GetSelectedValue" }) do
    local call = methods[name]
    methods[name] = function(...)
        if current == nil or current.call == nil then return call(...) end
        return current:asModel(call, ...)
    end
end
methods.SetOptionSelected = methods.SetEntrySelected
do
    local setEntries = methods.SetEntries
    function methods:SetEntries(entries, ...)
        local n = 0
        for _ in pairs(type(entries) == "table" and entries or {}) do n = n + 1 end
        charge(client.GAME.entryUs * n, 0)
        return setEntries(self, entries, ...)
    end
end

-- [played] a read of entries builds new objects (run 8)
do
    local read = fake.reads.entries
    fake.reads.entries = function(c)
        local per = c._kind == "List" and client.GAME.listEntryKB or client.GAME.comboEntryKB
        return client.made(per * #(c._props.entries or {}), read, c)
    end
end

-- [played] each part method call: 63 bytes (run 4)
local UNCHARGED = { Destroy = true, DeleteAll = true, AddText = true, AddRectangle = true, AddOutline = true,
    AddSprite = true, AddLine = true, AddGradientH = true, AddGradientV = true }
for name, call in pairs(methods) do
    if not UNCHARGED[name] and type(call) == "function" then
        methods[name] = function(...)
            charge(client.GAME.placeUs, client.GAME.placeKB)
            return call(...)
        end
    end
end

do
    local subscribe = methods.Subscribe
    function methods:Subscribe(...)
        charge(client.GAME.subscribeUs, 0)
        return current:asModel(subscribe, self, ...)
    end
end

local function dropAll(comp)
    for _, k in ipairs(comp._children) do
        dropPart(k)
        freeId(k)
        dropAll(k)
    end
end
function methods:DeleteAll()
    dropAll(fake.unwrap(self))
    return base.DeleteAll(self)
end

-- static or dynamic children, hosted roots skipped
-- [played] a true return stops it (Quest Helper's ifacewalk)
local function iterate(wantStatic)
    return function(self, fn)
        for _, k in ipairs({ table.unpack(self._children) }) do
            local static = k._props.categoryID == -1
            if not k._destroyed and not k._hostedRoot and static == wantStatic then
                if fn(k, fake.Comp.visible(k)) then
                    return
                end
            end
        end
    end
end
methods.IterateStaticComponents = iterate(true)
methods.IterateDynamicComponents = iterate(false)

-- ids for a Lua-made component
local function findDynamic(list, category, dynamic)
    for _, c in ipairs(list) do
        if c._props.categoryID == category and c._props.dynamicID == dynamic and not c._destroyed then
            return c
        end
        local nested = findDynamic(c._children, category, dynamic)
        if nested ~= nil then
            return nested
        end
    end
end

local function made(kind, parent, category, dynamic)
    parent = fake.unwrap(parent)
    -- [played] the client's messages, gc-probe 0.5.0
    -- [docs] categories 0-235; [played] 240 and 252 refused
    local badCategory = category ~= nil and (category < 0 or category > 235)
    if badCategory or (dynamic ~= nil and (dynamic < 0 or dynamic > 255)) then
        error(("Failed to create %s (category=%s ID=%s) - invalid dynamic ID, expected a value between 0 and 256")
            :format(kind, tostring(category), tostring(dynamic)), 3)
    end
    if category ~= nil and dynamic ~= nil and parent ~= nil then
        -- [inferred] unique under the static it hangs from
        local root = parent
        while root._parent ~= nil and root._props.categoryID ~= -1 do root = root._parent end
        if findDynamic(root._children, category, dynamic) ~= nil then
            error(("Failed to create %s (category=%s ID=%s) - a component with this category and ID already exists.")
                :format(kind, tostring(category), tostring(dynamic)), 3)
        end
    end
    if category == nil and parent ~= nil then
        local parts = current.parts[staticOf(parent)]
        if parts ~= nil and parts.live >= client.MAX_PARTS then
            error(("Failed to create %s (category=0 ID=%d) - invalid dynamic ID, expected a value between 0 and 4096")
                :format(kind, client.MAX_PARTS), 3)
        end
    end
    local kb, st = collectgarbage("count"), current.call
    local hook0 = st and st.hook or 0
    local c = fake.new(kind, parent)
    c._excessKB = 0
    local p = parent and parent._props or {}
    c._props.interfaceID = p.interfaceID or -1
    c._props.staticID = p.staticID or -1
    -- [played] a child takes its parent's category
    local pc = parent and parent._props.categoryID
    c._props.categoryID = category or (pc and pc >= 0 and pc) or 0
    c._props.dynamicID = dynamic or (parent and freeIdAfter(parent, c._props.categoryID))
        or (#(parent and parent._children or {}) - 1)
    takeId(c)
    c._creator = current:_caller(3) or false
    if c._props.categoryID == 0 then
        countPart(c, c._creator)
    end
    if c._creator == nil and os.getenv("RS3_SIM_TRACE_ORPHAN") and not current.orphanTraced then
        current.orphanTraced = true
        print("made outside a plugin call: " .. debug.traceback("", 2))
    end
    current.made[c] = true
    if kind == "RadioGroup" then current.radios[c] = true end
    current.built = current.built + 1
    local h = fake.handle(c)
    -- the fake's weight past the game's, less the hook's
    c._excessKB = collectgarbage("count") - kb - ((st and st.hook or 0) - hook0) - client.GAME.componentKB
    current.modelKB = current.modelKB + c._excessKB
    return h
end

function client:_getComponent(a, b, category, dynamic)
    -- [inferred] wording; points at the plugin's line
    if a == nil then
        error("bad argument #1 to 'GetComponent' (number expected, got nil)", 3)
    end
    if b == nil then
        a, b = a >> 16, a & 0xFFFF
    end
    -- kills the client past pcall
    if dynamic ~= nil and category == nil then
        error("GetComponent was given a dynamicID with a nil categoryID", 2)
    end
    local statics = self.statics[a]
    local static = statics and statics[b]
    if static == nil or category == nil then
        return static
    end
    return findDynamic(static._children, category, dynamic)
end

--
-- interfaces
--

--- An interface off the cache
---@param opts table? host, boxes (measured, by static), shown, onScreen (statics placed on the screen)
function client:openInterface(iface, opts)
    opts = opts or {}
    local defs = {}
    for _, d in ipairs(dofile(client.IFACES .. "iface-" .. iface .. ".lua")) do
        defs[d.id] = d
    end
    local comps = {}
    local host = opts.host or self.screen
    local function build(sid)
        if comps[sid] ~= nil then
            return comps[sid]
        end
        local d = defs[sid]
        local parent = d.parent ~= nil and defs[d.parent] ~= nil and build(d.parent) or host
        if opts.onScreen and opts.onScreen[sid] then
            parent = self.screen
        end
        local c = fake.new(KIND[d.kind] or "Layer", parent)
        -- [played] parent crosses in, children do not
        if parent == host and opts.host ~= nil then
            c._hostedRoot = true
        end
        c._props.interfaceID, c._props.staticID = iface, sid
        c._props.categoryID, c._props.dynamicID = -1, -1
        c._props.hidden = d.hidden == true and not (opts.shown and opts.shown[sid])
        if d.text ~= nil then
            c._props.content = d.text
            c._props.font = d.font
        end
        local box = opts.boxes and opts.boxes[sid]
        if box ~= nil then
            c:SetPos(box.x or 0, box.y or 0)
            c:SetSize(box.w, box.h)
        else
            csvm.place(c, d.x, d.y, d.xMode, d.yMode)
            csvm.resize(c, d.w, d.h, d.wMode, d.hMode)
            self:_unknown("cache box, not measured: interface " .. iface)
        end
        comps[sid] = c
        return c
    end
    -- [played] statics unbroken from 0
    for sid = 0, #defs do
        if defs[sid] ~= nil then
            build(sid)
        end
    end
    self.statics[iface] = comps
    self.ifaces[iface] = {
        id = iface,
        GetComponent = function(_, sid) return fake.handle(comps[sid]) end,
    }
    return comps
end

--- A component the game's own scripts add at runtime
---@param props table content, x, y, w, h, hidden
function client:addGameDynamic(parent, kind, category, dynamic, props)
    local c = fake.new(kind, parent)
    c._props.interfaceID, c._props.staticID = parent._props.interfaceID, parent._props.staticID
    c._props.categoryID, c._props.dynamicID = category, dynamic
    takeId(c)
    c._props.content = props.content
    c._props.hidden = props.hidden == true
    c:SetPos(props.x or 0, props.y or 0)
    c:SetSize(props.w or 0, props.h or 0, props.wp or 0, props.hp or 0)
    return c
end

function client:closeInterface(iface)
    for _, c in pairs(self.statics[iface] or {}) do
        destroy(c)
    end
    self.statics[iface], self.ifaces[iface] = nil, nil
end

--
-- plugins
--

function client:plugin(name, dir, deps)
    self.plugins[name] = {
        name = name,
        dir = dir,
        deps = deps or {},
        loads = 0,
        copies = setmetatable({}, { __mode = "k" }),
    }
end

local function dependsOn(p, name)
    for _, dep in pairs(p.deps) do
        if dep == name then
            return true
        end
    end
    return false
end

-- Plugin.resources, per the docs: names without extension, folders as tables
local function resources(dir)
    local root = {}
    local base = (dir .. "resources"):gsub("/", "\\")
    local list = io.popen('dir /s /b "' .. base .. '" 2>nul')
    if list == nil then
        return root
    end
    for path in list:lines() do
        local rel = path:match("^.-[\\/]resources[\\/](.+)$") or ""
        local name, ext = rel:match("^(.-)%.(%a+)$")
        if name ~= nil and (ext == "png" or ext == "ogg") then
            local t = root
            local parts = {}
            for part in name:gmatch("[^\\]+") do
                parts[#parts + 1] = part
            end
            for i = 1, #parts - 1 do
                t[parts[i]] = t[parts[i]] or {}
                t = t[parts[i]]
            end
            t[parts[#parts]] = {
                path = path,
                loaded = false,
                inUse = false,
                Load = function(self)
                    self.loaded = true
                    return 0
                end,
                Unload = function(self) self.loaded = false end,
            }
        end
    end
    list:close()
    return root
end

-- Plugin.urls and permissions from plugin.json, per the docs
function client.pluginTable(dir, res, perms)
    local f = io.open(dir .. "plugin.json", "r")
    local text = f and f:read("a") or ""
    if f then f:close() end
    local urls = {}
    for k, v in (text:match('"urls"%s*:%s*(%b{})') or ""):gmatch('"([^"]+)"%s*:%s*"([^"]*)"') do
        urls[k] = v
    end
    local granted = {}
    for _, key in ipairs({ "requiredPermissions", "optionalPermissions" }) do
        for perm in (text:match('"' .. key .. '"%s*:%s*(%b[])') or ""):gmatch('"([^"]+)"') do
            granted[perm] = true
        end
    end
    return {
        resources = res,
        urls = urls,
        -- [inferred] optional ones granted
        HasPermission = function(perm)
            for name, v in pairs(type(perms) == "table" and perms or {}) do
                if v == perm and granted[name] then return true end
            end
            return granted[perm] == true
        end,
    }
end

-- [played] fresh env each load, shared _G
local function fileSize(path)
    local f = io.open(path, "rb")
    if f == nil then
        return 0
    end
    local size = f:seek("end")
    f:close()
    return size
end

function client:pon(name)
    local p = self.plugins[name]
    if p.env ~= nil then
        return p.exports
    end
    for _, dep in pairs(p.deps) do
        self:pon(dep)
    end
    -- the sim's own heap, before any plugin
    if self.heapBaseKB == nil then
        collectgarbage()
        self.heapBaseKB = collectgarbage("count")
    end
    p.loads = p.loads + 1
    local env = setmetatable({}, { __index = self.G })
    self.byEnv[env] = p
    p.env = env
    p.copies[env] = p.loads
    local loaded = {}
    rawset(env, "__PACKAGES_LOADED", loaded)
    -- [played] a string and a userdata; values unread
    rawset(env, "__PACKAGES_LOADING", "main")
    local this = { name = p.name }
    client.USERDATA[this] = true
    rawset(env, "__THIS_PLUGIN", this)
    rawset(env, "Plugin", client.pluginTable(p.dir, resources(p.dir), rawget(self.G, "PluginPermissions")))
    rawset(env, "require", function(mod)
        local key = mod:find("/", 1, true) and mod or mod:gsub("%.", "/")
        if loaded[key] == nil then
            local path, chunk, why
            for _, candidate in ipairs({ p.dir .. key .. ".lua", p.dir .. key .. "/init.lua" }) do
                local f = io.open(candidate, "r")
                if f then
                    f:close()
                    path = candidate
                    chunk, why = client.loadSource(candidate, env)
                    if chunk == nil then error(why, 2) end
                    break
                end
            end
            if chunk == nil then
                -- missing module: nil [inferred]
                if os.getenv("RS3_SIM_REQUIRE_STRICT") then error(("module '%s' not found"):format(mod), 2) end
                self:_unknown(("require of missing module %s returned nil"):format(mod))
                return nil
            end
            if p.inLoad then
                p.loadBytes = p.loadBytes + fileSize(path)
                p.loadFiles = p.loadFiles + 1
            else
                self.extraUs = self.extraUs + (fileSize(path) / 1024 / client.GAME.requireKBPerMs
                    + client.GAME.requireMsPerFile) * 1000
            end
            -- [played] "main=>probe/basics" while a module runs
            local loading = rawget(env, "__PACKAGES_LOADING")
            rawset(env, "__PACKAGES_LOADING", tostring(loading) .. "=>" .. mod)
            local result = chunk(mod)
            rawset(env, "__PACKAGES_LOADING", loading)
            loaded[key] = result == nil and true or result
        end
        -- [played] string modules come back nil
        if type(loaded[key]) == "string" then
            return nil
        end
        return loaded[key]
    end)
    for alias, dep in pairs(p.deps) do
        rawset(env, alias, self.plugins[dep].exports)
    end
    local row = (self.profile[p.name] or {}).load
    local gameBefore = row and row.gameMs or 0
    p.inLoad, p.loadBytes, p.loadFiles = true, fileSize(p.dir .. "main.lua"), 0
    p.exports = self:_enter(p, "load", assert(client.loadSource(p.dir .. "main.lua", env)))
    p.inLoad = false
    p.lastLoadMs = client.loadMs(p.loadBytes, self.profile[p.name].load.gameMs - gameBefore, p.loadFiles)
    return p.exports
end

-- [played] unload frees its own callbacks
function client:_release(p)
    -- [played] an unloaded copy's handlers stop
    for _, sub in ipairs(p.events or {}) do
        sub.channel.Unsubscribe(sub.ref)
    end
    p.events, p.eventIndex = nil, nil
    for comp in pairs(self.hooked) do
        for hook, list in pairs(comp._hooks) do
            for i = #list, 1, -1 do
                if list[i].owner == p then
                    table.remove(list, i)
                end
            end
            if #list == 0 then
                comp._hooks[hook] = nil
            end
        end
        if next(comp._hooks) == nil then
            self.kept[comp] = nil
        end
    end
end

-- [played] dependents go off and stay off
function client:poff(name)
    local p = self.plugins[name]
    if p.env == nil then
        return
    end
    for _, other in pairs(self.plugins) do
        if dependsOn(other, name) then
            self:poff(other.name)
        end
    end
    local shutdown = rawget(p.env, "PluginShutdown")
    if shutdown ~= nil then
        self:_enter(p, "shutdown", shutdown)
    end
    self:_release(p)
    -- [played] unload clears its leftovers
    local left = {}
    for c in pairs(self.made) do
        if not rawget(c, "_destroyed") and rawget(c, "_creator") == p then
            left[#left + 1] = c
        end
    end
    for _, c in ipairs(left) do
        destroy(c)
    end
    p.cleared = (p.cleared or 0) + #left
    p.env, p.exports = nil, nil
end

function client:prl(name)
    self:poff(name)
    return self:pon(name)
end

--
-- reports
--

--- Loads still alive after a full collect
function client:copies(name)
    collectgarbage()
    collectgarbage()
    local loads = {}
    for _, n in pairs(self.plugins[name].copies) do
        loads[#loads + 1] = n
    end
    table.sort(loads)
    return loads
end

--- Lua heap in KB, dead components cut to their callbacks
--- comparable with collectgarbage("count") in game
-- weak table at its live size
local function compact(t, dense)
    local fresh = setmetatable({}, getmetatable(t))
    for k, v in pairs(t) do
        if dense then fresh[#fresh + 1] = v else fresh[k] = v end
    end
    return fresh
end

function client:luaKB()
    for comp in pairs(self.dead) do
        for k in pairs(comp) do
            if k ~= "_hooks" and k ~= "_destroyed" and k ~= "_kind" then
                comp[k] = nil
            end
        end
    end
    collectgarbage()
    collectgarbage()
    -- model tables, not the plugin's
    client.USERDATA, client.USERDATA_META = compact(client.USERDATA), compact(client.USERDATA_META)
    self.made, self.hooked = compact(self.made), compact(self.hooked)
    fake.all = compact(fake.all, true)
    collectgarbage()
    collectgarbage()
    -- destroyed shells: C++ side in game
    local shells = 0
    for comp in pairs(self.dead) do
        local n = 0
        for _ in next, comp do n = n + 1 end
        shells = shells + 56 + 32 * n
    end
    -- live fakes, at the game's weight
    local excess = 0
    for _, comp in pairs(fake.all) do
        if not comp._destroyed then
            excess = excess + (comp._excessKB or 0)
        end
    end
    return collectgarbage("count") - shells / 1024 - excess
end

--- Calls into plugins over that many seconds, most allocation first
function client:profileReport(seconds)
    local rows = {}
    for plugin, byKey in pairs(self.profile) do
        for key, s in pairs(byKey) do
            rows[#rows + 1] = {
                plugin = plugin,
                key = key,
                calls = s.calls,
                kbPerSecond = s.kb / seconds,
                msAverage = s.ms / s.calls,
                msMost = s.maxMs,
                kbFloor = s.kbFloor,
                gameMsAverage = s.gameMs / s.calls,
                gameMsMost = s.maxGameMs,
                built = s.built,
                widthsMost = s.maxWidths,
                charsMost = s.maxChars,
            }
        end
    end
    table.sort(rows, function(a, b) return a.kbPerSecond > b.kbPerSecond end)
    return rows
end

--- Lines by KB allocated, when made with lines = true
function client:lineReport(top)
    local rows = {}
    for src, byLine in pairs(self.lines or {}) do
        for line, kb in pairs(byLine) do
            rows[#rows + 1] = { at = src:match("[^/\\]+$") .. ":" .. line, kb = kb, model = isModel(src) }
        end
    end
    table.sort(rows, function(a, b) return a.kb > b.kb end)
    for i = #rows, (top or #rows) + 1, -1 do
        rows[i] = nil
    end
    return rows
end

function client:resetProfile()
    self.profile = {}
    if self.lines then
        self.lines = {}
    end
end

--- A drawn component whose text holds this
function client:find(text)
    local function walk(c)
        for _, k in ipairs(c._children) do
            if not (k._props.hidden or k._destroyed) then
                local content = k._props.content
                if type(content) == "string" and content:find(text, 1, true) then
                    return k
                end
                local found = walk(k)
                if found ~= nil then
                    return found
                end
            end
        end
    end
    return walk(self.screen)
end

function client:centre(c)
    local b = fake.Comp.box(c)
    return b.x + b.w // 2, b.y + b.h // 2
end

--- Callbacks kept on destroyed components, by plugin
-- rough bytes a kept callback still reaches: upvalues three levels down; envs and components not walked
local reachOf = setmetatable({}, { __mode = "k" })
local function reachBytes(self, fn)
    local got = reachOf[fn]
    if got then return got end
    local seen, total = {}, 0
    local function walk(v, depth)
        local kind = type(v)
        if kind == "string" then
            total = total + 24 + #v
            return
        end
        if (kind ~= "table" and kind ~= "function") or seen[v] or depth > 3 then return end
        seen[v] = true
        if kind == "function" then
            total = total + 40
            for i = 1, 255 do
                local n, x = debug.getupvalue(v, i)
                if n == nil then break end
                total = total + 16
                if n ~= "_ENV" then walk(x, depth + 1) end
            end
        elseif self.byEnv[v] or v == self.G or rawget(v, "_kind") ~= nil then
            total = total + 64
        else
            total = total + 56
            for k, x in next, v do
                total = total + 32
                walk(k, depth + 1)
                walk(x, depth + 1)
            end
        end
    end
    walk(fn, 0)
    reachOf[fn] = total
    return total
end

function client:keptCallbacks()
    local out, where, fresh, bytes = {}, {}, {}, {}
    for comp in pairs(self.kept) do
        for hook, list in pairs(comp._hooks) do
            for _, l in ipairs(list) do
                local who = l.owner and l.owner.name or "?"
                out[who] = (out[who] or 0) + 1
                local info = fnInfo(l.fn)
                local at = ("%s %s on %s, %s:%d"):format(who, hookName(hook), tostring(rawget(comp, "_kind")),
                    info.short_src:match("[^/\\]+$"), info.linedefined)
                where[at] = (where[at] or 0) + 1
                local kk = table.concat({ who, hookName(hook), tostring(rawget(comp, "_kind")),
                    info.source:sub(2), tostring(info.linedefined) }, "\0")
                fresh[kk] = (fresh[kk] or 0) + 1
                if client.SITES then bytes[kk] = (bytes[kk] or 0) + reachBytes(self, l.fn) end
            end
        end
    end
    -- the most each site held at any count, and what that reached
    if client.SITES then
        local keptBytes = client.SITES.keptBytes or {}
        client.SITES.keptBytes = keptBytes
        for kk, n in pairs(fresh) do
            if n > (client.SITES.kept[kk] or 0) then keptBytes[kk] = bytes[kk] end
            client.SITES.kept[kk] = math.max(client.SITES.kept[kk] or 0, n)
        end
    end
    return out, where
end

--
-- setup
--

---@param opts table? game (globals), screen ({w, h}), dropOnDestroy (the asked-for fix)
function client.new(opts)
    opts = opts or {}
    local self = setmetatable({
        plugins = {},
        byEnv = setmetatable({}, { __mode = "k" }),
        hooked = setmetatable({}, { __mode = "k" }),
        made = setmetatable({}, { __mode = "k" }),
        radios = setmetatable({}, { __mode = "k" }),
        -- components created, ever
        built = 0,
        dead = setmetatable({}, { __mode = "k" }),
        kept = {},
        -- envs held by a throwing call
        pinned = {},
        statics = {},
        -- category 0 parts by static
        parts = setmetatable({}, { __mode = "k" }),
        ids = setmetatable({}, { __mode = "k" }),
        ifaces = {},
        unknowns = {},
        errors = {},
        profile = {},
        lines = opts.lines and {} or nil,
        depth = 0,
        modelMs = 0,
        -- client-side work, off the plugin
        modelKB = 0,
        modelClock = 0,
        widthCalls = 0,
        widthChars = 0,
        -- freed by a plugin's own collect
        freedKB = 0,
        -- client time the other counters miss
        extraUs = 0,
        dropOnDestroy = opts.dropOnDestroy == true,
    }, client)
    current = self
    RAW.client = self

    -- [played] Lua 5.4, incremental
    collectgarbage("incremental")
    if _VERSION ~= "Lua 5.4" then
        self:_unknown(_VERSION .. ", not the client's 5.4: strings are counted differently")
    end

    local w, h = 1920, 1057
    if opts.screen then
        w, h = opts.screen[1], opts.screen[2]
    end
    self.screen = fake.install(w, h)
    -- components are not Lua memory
    fake.all = setmetatable({}, { __mode = "v" })
    local ui = _G.ui
    for _, kind in ipairs(fake.KINDS) do
        ui[kind] = { new = function(parent, category, dynamic) return made(kind, parent, category, dynamic) end }
    end
    ui.Interfaces = {
        GetComponent = function(_, ...)
            charge(client.GAME.findUs, client.GAME.findKB)
            return self:asModel(function(...) return fake.handle(self:_getComponent(...)) end, ...)
        end,
        GetInterface = function(_, iface) return self.ifaces[iface] end,
    }
    client.USERDATA[ui.Interfaces] = true
    self.ui = ui

    -- [played] shared _G, no debug
    local G = {}
    for _, name in ipairs(LUA) do
        G[name] = _G[name]
    end
    G.coroutine = client.hookedCoroutines()
    -- statement flags: the first set of each records it
    if client.PROBED then
        G.__C = setmetatable({}, { __newindex = function(t, k, v)
            rawset(t, k, v)
            client.probeHit(k)
        end })
    end
    -- library timing, off when lean
    if not opts.lean then client.timeLibraries() end
    G.type = client.typeOf
    -- compiling at run time
    G.load = function(chunk, ...)
        if type(chunk) == "string" then
            self.extraUs = self.extraUs + #chunk / 1024 / client.GAME.compileKBPerMs * 1000
        end
        return load(chunk, ...)
    end
    G.collectgarbage = function(...) return self:_pluginCollect(...) end
    for _, meta in ipairs(fake.metas) do
        client.USERDATA_META[meta] = true
    end
    for name, v in pairs(opts.game or {}) do
        G[name] = v
    end
    -- event handlers run through _enter
    local gameEvent = (opts.game or {}).Event
    if gameEvent ~= nil then
        G.Event = setmetatable({}, { __index = function(t, name)
            local real = gameEvent[name]
            local channel = {
                Subscribe = function(ref, fn)
                    local owner = self:_caller(3)
                    local key = "Event." .. name .. " " .. tostring(ref)
                    if owner ~= nil then
                        -- resubscribing replaces
                        owner.events = owner.events or {}
                        owner.eventIndex = owner.eventIndex or {}
                        local slot = name .. "\0" .. tostring(ref)
                        if owner.eventIndex[slot] == nil then
                            owner.events[#owner.events + 1] = { channel = real, ref = ref }
                            owner.eventIndex[slot] = true
                        end
                    end
                    return real.Subscribe(ref, function(...)
                        local before = #self.errors
                        local result = table.pack(self:_enter(owner, key, fn, ...))
                        -- [played] dropped after its first error
                        if #self.errors > before then
                            real.Unsubscribe(ref)
                        end
                        return table.unpack(result, 1, result.n)
                    end)
                end,
                Unsubscribe = function(ref) return real.Unsubscribe(ref) end,
            }
            rawset(t, name, channel)
            return channel
        end })
    end
    self.input = dofile(HERE .. "input.lua")
    self.input.attach(fake)
    G.ui = ui
    G.utils = {
        CalcTextWidth = function(font, text)
            self.widthCalls = self.widthCalls + 1
            self.widthChars = self.widthChars + #tostring(text)
            return fake.lineWidth(font, tostring(text)) or 0
        end,
    }
    local gameConfig = (opts.game or {}).config
    local function fromGame(k) return gameConfig and gameConfig[k] end
    G.config = setmetatable({ Font = _G.config.Font }, {
        __index = function(t, k)
            local ok, v = pcall(fromGame, k)
            if ok and v ~= nil then
                return v
            end
            self:_unknown("config." .. tostring(k) .. " not in the game fake")
            local e = setmetatable({}, { __index = function(_, m) return "config." .. tostring(k) .. "." .. tostring(m) end })
            rawset(t, k, e)
            return e
        end,
    })
    G._G = G
    self.G = G
    self:_calibrateLib()
    return self
end

return client
