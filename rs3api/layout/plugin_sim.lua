-- load, reload and leak-check any plugin on the client model
--   lua54 plugin_sim.lua <plugin dir> [reloads] [seconds between]
-- deps from plugin.json, unfaked API globals as counted stand-ins

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local clientMod = dofile(HERE .. "client.lua")
-- made below
local c, world, profile
-- achievement progress by id, from the player profile
local playerAchievements = {}
local holders = dofile(HERE .. "holders.lua")
-- name csvs when the cache lacks them
local STUBS = os.getenv("RS3_STUBS") or (HERE .. "../../../runescape-api-stubs/")
local LIVE = HERE .. "../../data/"
local SHIPPED = HERE .. "../../rs3mcp/names/"
local function exists(p)
    local f = io.open(p, "rb")
    if f then f:close() end
    return f ~= nil
end
-- beta cache unless RS3_SIM_CACHE=live or no beta
local DATA = LIVE
if os.getenv("RS3_SIM_CACHE") ~= "live" and exists(LIVE .. "beta/rs3-cache.db") then DATA = LIVE .. "beta/" end
if not exists(LIVE .. "client/facts.db") then
    io.stderr:write("no client data: run python -m rs3api.simkit install\n")
end
local TYPINGS = HERE .. "../../data/api-typings/"
-- recordings to replay; RS3_SIM_REPLAY=off or a path
local replay = nil
local REPLAY_FILE = os.getenv("RS3_SIM_REPLAY") or (HERE .. "../../data/net/recorded/replay.lua")
if REPLAY_FILE ~= "off" then
    local ok, r = pcall(dofile, REPLAY_FILE)
    if ok and type(r) == "table" then replay = r end
end
-- [played] median frame, client in front, 12-08
local FRAME_MS = tonumber(os.getenv("RS3_SIM_FRAME_MS")) or 10.5

local function slash(p)
    p = p:gsub("\\", "/")
    return p:sub(-1) == "/" and p or p .. "/"
end

local dir = slash(assert(arg[1], "usage: lua54 plugin_sim.lua <plugin dir> [reloads] [seconds]"))
local reloads = tonumber(arg[2]) or 5
local seconds = tonumber(arg[3]) or 10
-- where dependencies live: RS3_DEV_PLUGINS, else beside the plugin
local root = os.getenv("RS3_DEV_PLUGINS") and slash(os.getenv("RS3_DEV_PLUGINS")) or dir:match("^(.*/)[^/]+/$") or "./"
local name = dir:match("([^/]+)/$")

--
-- stand-ins for unfaked API
--

local used = {}

local function standIn(path)
    local fields, result = {}, nil
    local zero = function() return 0 end
    return setmetatable({}, {
        __index = function(_, k)
            -- no list entries
            if math.type(k) == "integer" then return nil end
            local v = fields[k]
            if v == nil then
                v = standIn(path .. "." .. tostring(k))
                fields[k] = v
            end
            return v
        end,
        __newindex = function() end,
        __call = function()
            used[path] = (used[path] or 0) + 1
            result = result or standIn(path .. "()")
            return result
        end,
        __concat = function() return "" end,
        __len = zero,
        __unm = zero,
        __add = zero,
        __sub = zero,
        __mul = zero,
        __div = zero,
        __mod = zero,
        __idiv = zero,
        __lt = function() return false end,
        __le = function() return false end,
        __tostring = function() return "<" .. path .. ">" end,
    })
end

-- [played] typed but nil in game
local NIL_IN_GAME = { Font = true, FontType = true, NPCEntity = true, MiniMenuEntry = true }
-- every global the typings declare
local function apiGlobals()
    local names = {}
    local list = io.popen('dir /b "' .. TYPINGS:gsub("/", "\\") .. '*.lua" 2>nul')
    for file in list:lines() do
        local f = io.open(TYPINGS .. file, "r")
        if f then
            for line in f:lines() do
                local g = line:match("^([%a_][%w_]*) = ") or line:match("^function ([%a_][%w_]*)%(")
                if g and not NIL_IN_GAME[g] then names[g] = true end
            end
            f:close()
        end
    end
    list:close()
    return names
end

--
-- the game, ids loaded on first use
--

local function idTable(t)
    -- that cache's own names (pan), else the stubs
    local f = io.open(DATA .. "names/Vars - " .. t .. ".csv", "r") or io.open(SHIPPED .. "Vars - " .. t .. ".csv", "r")
        or io.open(STUBS .. "csvs/" .. t .. ".csv", "r")
    if f == nil then
        return nil
    end
    local ids, names = {}, {}
    for line in f:lines() do
        local n, key = line:match("^(%-?%d+),([^,]+)")
        if n then
            ids[key] = math.tointeger(tonumber(n))
            names[ids[key]] = key
        end
    end
    f:close()
    -- [played] pairs yields id, name
    return setmetatable(ids, {
        __pairs = function() return next, names, nil end,
        -- [played] an unknown name reads -1
        __index = function(_, k)
            c:_unknown(("id.%s.%s not in our name lists"):format(t, tostring(k)))
            return -1
        end,
    })
end

local id = setmetatable({}, {
    __index = function(t, k)
        local v = idTable(k) or standIn("id." .. k)
        rawset(t, k, v)
        return v
    end,
})

local handlers = {}
-- handler to the plugin that subscribed it
local handlerOwner = setmetatable({}, { __mode = "k" })
local Event = setmetatable({}, {
    __index = function(t, channel)
        local ch = {
            Subscribe = function(ref, fn)
                handlers[channel] = handlers[channel] or {}
                handlers[channel][ref] = fn
                handlerOwner[fn] = c:_caller(2)
            end,
            Unsubscribe = function(ref)
                if handlers[channel] then handlers[channel][ref] = nil end
            end,
        }
        rawset(t, channel, ch)
        return ch
    end,
})

local fire
-- the live view, set when RS3_SIM_LIVE is
local LIVE
do
    local GONE = { NPCEntityRemoved = "npcEntity", PlayerEntityRemoved = "playerEntity",
        ObjStackEntityRemoved = "objStackEntity", LocEntityRemoved = "locEntity" }
    -- valid for the first handler only [Drop Log source]
    fire = function(channel, payload)
        local list = {}
        local refs = {}
        for ref in pairs(handlers[channel] or {}) do refs[#refs + 1] = ref end
        table.sort(refs, function(a, b) return tostring(a) < tostring(b) end)
        for _, ref in ipairs(refs) do list[#list + 1] = handlers[channel][ref] end
        local field = GONE[channel]
        local gone = field and type(payload) == "table" and payload[field]
        if type(gone) ~= "table" then gone = nil end
        if gone then rawset(gone, "isValid", true) end
        local was = clientMod.DRAWING
        clientMod.DRAWING = channel == "Draw" or channel == "EntityDraw"
        if LIVE and #list > 0 and channel ~= "Logic" and channel ~= "ServerLogic" and not clientMod.DRAWING then
            LIVE.event = channel
        end
        for i, fn in ipairs(list) do
            fn(payload)
            if i == 1 and gone then rawset(gone, "isValid", false) end
        end
        clientMod.DRAWING = was
        if gone then rawset(gone, "isValid", false) end
    end
end

-- [played] Get hands back a copy (gc-probe T6)
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[copy(k)] = copy(x) end
    return out
end

-- in memory, by the method's name
local store = {}
local PersistentDB = setmetatable({}, {
    __index = function(_, method)
        if method:match("^Get") then
            return function(_, key) return copy(store[key]) end
        elseif method:match("^Set") then
            return function(_, key, value)
                -- refused save [inferred]
                clientMod.SETS = (clientMod.SETS or 0) + 1
                if clientMod.FAULT and clientMod.FAULT.dbRefuse then return false end
                store[key] = copy(value)
            end
        elseif method:match("^CheckExists") then
            return function(_, key) return store[key] ~= nil end
        elseif method == "Delete" then
            return function(_, key) store[key] = nil end
        elseif method == "Clear" then
            return function() store = {} end
        elseif method == "IterateEntries" then
            -- [inferred] the stopping entry counts
            return function(_, callback)
                local keys = {}
                for k in pairs(store) do keys[#keys + 1] = k end
                local n = 0
                for _, k in ipairs(keys) do
                    if store[k] ~= nil then
                        n = n + 1
                        if callback(k, copy(store[k])) == true then break end
                    end
                end
                return n
            end
        end
        return standIn("PersistentDB." .. method)
    end,
})

-- vectors [docs math/vector]
local vector
do
    local m = assert(loadfile(HERE .. "sim/game/vectors.lua"))({ clientMod = clientMod })
    vector = m.vector
end
local config
local logs = {}
local game = {
    id = id,
    Event = Event,
    PersistentDB = PersistentDB,
    Vector2 = vector({ "x", "y" }),
    Vector3 = vector({ "x", "y", "z" }),
    Vector4 = vector({ "x", "y", "z", "w" }),
    -- console in game: last 60 lines kept
    -- log to a file, off the heap
    log = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        logs.n = (logs.n or 0) + 1
        if logs.file == nil then
            -- io.tmpfile wants the drive root on Windows
            logs.path = ((os.getenv("TEMP") or "."):gsub("\\", "/")) .. ("/rs3sim-log-%d-%d.txt"):format(os.time(), math.random(1, 1e9))
            logs.file = assert(io.open(logs.path, "w+"))
        end
        logs.file:write((table.concat(parts, " "):gsub("\n", " ")), "\n")
    end,
    -- fills "{}" placeholders
    formatStr = function(fmt, ...)
        local args, i = { ... }, 0
        return (tostring(fmt):gsub("{}", function()
            i = i + 1
            return tostring(args[i])
        end))
    end,
    clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
    lerp = function(a, b, t) return a + (b - a) * t end,
}
game.print = game.log

-- native hints and coordinate types [docs]
local FINE, grid
do
    local m = assert(loadfile(HERE .. "sim/game/coords.lua"))({ clientMod = clientMod, game = game })
    FINE, grid = m.FINE, m.grid
end
-- the player, entity lists, shapes and inventories
local me, HELD, filled, finds
do
    local m = assert(loadfile(HERE .. "sim/game/world.lua"))({ clientMod = clientMod, replay = replay, game = game, FINE = FINE, grid = grid, c_live = function() return c end, world_live = function() return world end, config_live = function() return config end })
    me, HELD, filled, finds = m.me, m.HELD, m.filled, m.finds
end
-- config.*, from the cache database through configdump.py
local CONFIG, CONFIG_TYPES, missingField, paramMethods, typeMembers, configApi
do
    local m = assert(loadfile(HERE .. "sim/game/config.lua"))({ clientMod = clientMod, DATA = DATA, standIn = standIn, id = id, config = config, game = game, c_live = function() return c end })
    CONFIG, CONFIG_TYPES, missingField, paramMethods, typeMembers, configApi, config = m.CONFIG, m.CONFIG_TYPES, m.missingField, m.paramMethods, m.typeMembers, m.configApi, m.config
end
-- var.*, quest state, progress and db tables
local VAR_DOMAINS, varValues, method
do
    local m = assert(loadfile(HERE .. "sim/game/vars.lua"))({ clientMod = clientMod, playerAchievements = playerAchievements, DATA = DATA, standIn = standIn, config = config, game = game, CONFIG = CONFIG, paramMethods = paramMethods, typeMembers = typeMembers, configApi = configApi, c_live = function() return c end })
    VAR_DOMAINS, varValues, method = m.VAR_DOMAINS, m.varValues, m.method
end
-- enums, sound, opaque values and input
local TYPINGS, stimulus, enums, up
do
    local m = assert(loadfile(HERE .. "sim/game/misc.lua"))({ HERE = HERE, clientMod = clientMod, replay = replay, game = game, me = me, c_live = function() return c end, profile_live = function() return profile end })
    TYPINGS, stimulus, enums, up = m.TYPINGS, m.stimulus, m.enums, m.up
end
-- HTTP through the network card (net.lua)
local net = dofile(HERE .. "net.lua")
local httpMethods = {
    Cancel = function(r) r.cancelled = true end,
}
-- [docs] errors on an active request
function httpMethods.AddHeader(r, key, value)
    if r._active then error("AddHeader called on an active request", 2) end
    r._headers[#r._headers + 1] = tostring(key) .. ": " .. tostring(value)
end

-- [docs] httpAccess and a manifest url
local function deniedFor(owner, url)
    local plugin = owner and owner.env and rawget(owner.env, "Plugin")
    if plugin == nil then return "no plugin owns this request" end
    if not plugin.HasPermission(game.PluginPermissions.httpAccess) then return "httpAccess not granted" end
    for _, base in pairs(plugin.urls or {}) do
        if url:sub(1, #base) == base then return nil end
    end
    return "url not in the manifest"
end

local HTTP_TRACE = os.getenv("RS3_SIM_HTTP_TRACE") ~= nil
-- sim clock, advanced by the frame loop below
local simMs = 0
local function send(r, method, body, done, progress)
    local owner = c:_caller(3)
    r._active = true
    clientMod.SENT = (clientMod.SENT or 0) + 1
    -- RS3_SIM_HTTP_TRACE: who asked for each request
    if HTTP_TRACE then
        io.stderr:write(("http %s %s at sim %.1f s\n%s\n"):format(method, r.url, simMs / 1000, debug.traceback("", 2)))
    end
    local traced = nil
    if clientMod.SITES then
        traced = { plugin = owner and owner.name, method = method, url = r.url, at = simMs / 1000,
            frames = c:_frames(3, 8), bytesOut = body and #body or 0 }
        local list = clientMod.SITES.requests
        list[#list + 1] = traced
    end
    net.send({
        plugin = owner and owner.name, method = method, url = r.url, headers = r._headers, body = body,
        denied = deniedFor(owner, r.url), request = r, owner = owner, done = done, progress = progress,
        traced = traced,
    })
end
function httpMethods.Get(r, done, progress) send(r, "GET", nil, done, progress) end
function httpMethods.Post(r, data, done, progress) send(r, "POST", data, done, progress) end
local httpMeta = { __index = httpMethods }
clientMod.USERDATA_META[httpMeta] = true
game.HTTPRequest = {
    new = function(base, path)
        -- [played] 952-4: new itself throws ungranted
        local owner = c:_caller(2)
        local plugin = owner and owner.env and rawget(owner.env, "Plugin")
        if plugin and not plugin.HasPermission(game.PluginPermissions.httpAccess) then
            error("This plugin doesn't have the required httpAccess permission for this function", 2)
        end
        return setmetatable({
            baseURL = base, path = path, url = tostring(base) .. (path or ""), cancelled = false, data = "",
            header = "", downloadedBytes = 0, downloadTotalBytes = 0, errorCode = 0, errorInfo = "",
            failed = false, finished = false, successful = false, timedOut = false, responseCode = 0,
            _headers = {},
        }, httpMeta)
    end,
}

-- result fields; 400 up fails [inferred]
local function deliver(job)
    local r, res = job.request, job.result
    -- failure under test
    local fault = clientMod.FAULT and clientMod.FAULT.http
    if fault == "status" then
        res = { code = 503, data = "Service Unavailable", header = "", ms = res.ms }
    elseif fault == "transport" then
        res = { code = 0, failed = true, data = "", header = "", errorInfo = "Couldn't connect to server", ms = res.ms }
    elseif fault == "denied" then
        res = { code = 403, data = "Forbidden", header = "", ms = res.ms }
    elseif fault == "garbage" then
        res = { code = 200, data = "<html>not what was asked for", header = "", ms = res.ms }
    end
    if job.traced then
        local t = job.traced
        t.code, t.bytesIn, t.ms = res.code or 0, #(res.data or ""), res.ms
        t.failed, t.error, t.cancelled = res.failed == true or (res.code or 0) >= 400, res.errorInfo, r.cancelled
    end
    r._active = false
    if r.cancelled then return end
    r.finished = true
    r.responseCode = res.code or 0
    r.timedOut = res.timedOut == true
    -- [played] status errors keep the body
    r.failed = res.failed == true or (res.code or 0) >= 400
    r.successful = not r.failed
    if r.successful then clientMod.SUCCEEDED = (clientMod.SUCCEEDED or 0) + 1 end
    local transport = res.failed == true and (res.code or 0) == 0
    r.errorCode = 0
    r.errorInfo = transport and (res.errorInfo or "") or ""
    r.data = res.data or ""
    r.header = res.header or ""
    r.downloadedBytes = #(res.data or "")
    r.downloadTotalBytes = r.downloadedBytes
    r.progress = r.downloadedBytes > 0 and 1 or nil
    local owner = job.owner
    if owner and owner.env then
        -- [inferred] one progress call, then completion
        if job.progress then c:_enter(owner, "HTTP progress", job.progress, r) end
        if job.done then
            c:_enter(owner, "HTTP callback", job.done, r)
            -- the response's frame: its busiest lines
            local st, t = c.lastCall, job.traced
            if t and st and st.passes then
                local top, total = {}, 0
                for k, n in pairs(st.passes) do
                    top[#top + 1] = { at = k, n = n }
                    total = total + n
                end
                table.sort(top, function(a, b) return a.n > b.n end)
                t.work = { passes = total, kb = st.kb, ms = st.own * clientMod.EVERY / clientMod.PER_MS,
                    top = { table.unpack(top, 1, math.min(60, #top)) } }
            end
        end
    end
end

local function httpTick()
    for _, job in ipairs(net.tick()) do deliver(job) end
end

-- the plugin's own, not the client's
local OWN = { PluginShutdown = true, onRegionUpdated = true, onWorldUpdated = true, Interfaces = true, Plugin = true }
for g in pairs(apiGlobals()) do
    if game[g] == nil and not OWN[g] and g ~= "ui" and g ~= "utils" then
        game[g] = standIn(g)
    end
end

--
-- the client, the plugin and its dependencies
--

clientMod.TRACE = true
-- RS3_SIM_CALLS: count Lua calls by callee
if os.getenv("RS3_SIM_CALLS") then clientMod.CALLS = {} end
-- RS3_SIM_COVERAGE=file: lines run, for coverage.py
if os.getenv("RS3_SIM_COVERAGE") then clientMod.COVER = {} end
-- RS3_SIM_FORCE: forced conditions
do
    local planFile = os.getenv("RS3_SIM_FORCE")
    if planFile then
        clientMod.COVER = clientMod.COVER or {}
        clientMod.FORCE = dofile(planFile)
        clientMod.FORCE_BY = {}
        for src, lines in pairs(clientMod.FORCE) do
            if type(src) == "string" and src:sub(1, 1) == "@" then
                clientMod.FORCE_BY[(src:gsub("\\", "/"):lower())] = lines
            end
        end
        clientMod.FORCED = {}
        local probe = {}
        local reads = 0
        local function more()
            reads = reads + 1
            if reads > 5000 then return nil end
            return probe
        end
        local realEnter = clientMod._enter
        clientMod._enter = function(self, ...)
            if self.depth == 0 then reads = 0 end
            return realEnter(self, ...)
        end
        local probeMeta = {
            __index = more, __call = more,
            __len = function() return 1 end, __tostring = function() return "probe" end,
            __concat = function(a, b) return tostring(a) .. tostring(b) end,
            __lt = function() return false end, __le = function() return true end,
            __add = function() return 1 end, __sub = function() return 1 end, __mul = function() return 1 end,
            __div = function() return 1 end, __mod = function() return 0 end, __unm = function() return -1 end,
        }
        setmetatable(probe, probeMeta)
        clientMod.PROBE = probe
        local function valueOf(v)
            if v.probe then return probe end
            if v.list then
                local out = {}
                for i = 1, v.list do out[i] = probe end
                return out
            end
            if v.empty then return {} end
            if v.none then return nil end
            return v.lit
        end
        clientMod.FORCE_APPLY = function(entry, level)
            -- level 3: the running function
            local fn = debug.getinfo(level, "f").func
            local done = {}
            for _, a in ipairs(entry.actions) do
                local value = valueOf(a.value)
                local localAt, upAt, current
                for i = 1, 255 do
                    local n, v = debug.getlocal(level, i)
                    if n == nil then break end
                    if n == a.root then localAt, current = i, v end
                end
                if localAt == nil then
                    for i = 1, 255 do
                        local n, v = debug.getupvalue(fn, i)
                        if n == nil then break end
                        if n == a.root then upAt, current = i, v end
                        if n == "_ENV" and upAt == nil and type(v) == "table" then current = v[a.root] end
                    end
                end
                local ok = false
                if #a.path == 0 then
                    if localAt then ok = debug.setlocal(level, localAt, value) ~= nil
                    elseif upAt then ok = debug.setupvalue(fn, upAt, value) ~= nil end
                elseif type(current) == "table" then
                    local t = current
                    for i = 1, #a.path - 1 do
                        if type(t) ~= "table" then break end
                        t = t[a.path[i]]
                    end
                    if type(t) == "table" then
                        ok = pcall(function() t[a.path[#a.path]] = value end)
                    end
                end
                done[#done + 1] = { what = a.root .. (#a.path > 0 and ("." .. table.concat(a.path, ".")) or ""), set = ok }
            end
            local info = debug.getinfo(level, "Sl")
            clientMod.FORCED[#clientMod.FORCED + 1] = { source = info.source, line = info.currentline,
                text = entry.text, done = done, errorsBefore = c and #c.errors or 0 }
        end
    end
end
-- RS3_SIM_FINDINGS=file: the trace pass
local FINDINGS = os.getenv("RS3_SIM_FINDINGS")
if FINDINGS then
    clientMod.SITES = { api = {}, cpu = {}, alloc = {}, unknown = {}, errors = {}, handlers = {}, kept = {},
        requests = {} }
    clientMod.COVER = clientMod.COVER or {}
end
-- warn: coverage on the line hook
if (os.getenv("RS3_SIM_COVERAGE") or FINDINGS) and not os.getenv("RS3_SIM_PROBES") then
    io.stderr:write("coverage by line hook, about 400x slower: build flags with probes.py, then RS3_SIM_PROBES\n")
end
-- RS3_SIM_TRACE_CALLS=0: findings without per-line call counts
if os.getenv("RS3_SIM_TRACE_CALLS") == "0" then clientMod.TRACE_CALLS = false end
-- statement flags, RS3_SIM_PROBES=map.lua: coverage with no line hook
if os.getenv("RS3_SIM_PROBES") then
    clientMod.PROBED = dofile(os.getenv("RS3_SIM_PROBES"))
    clientMod.COVER = clientMod.COVER or {}
end
-- lean unless RS3_SIM_MEASURE=1
clientMod.LEAN = os.getenv("RS3_SIM_MEASURE") ~= "1" and (os.getenv("RS3_SIM_REACH") ~= nil or FINDINGS ~= nil
    or os.getenv("RS3_SIM_FORCE") ~= nil or os.getenv("RS3_SIM_FAULTS") ~= nil)
if clientMod.LEAN then clientMod.EVERY = 997 end
c = clientMod.new({ game = game, lines = os.getenv("RS3_SIM_LINES") ~= nil or FINDINGS ~= nil, lean = clientMod.LEAN })
local full = { w = 1920, h = 1057 }
c:openInterface(1477, {
    boxes = { [62] = full, [895] = full },
    shown = { [62] = true, [895] = true },
    onScreen = { [62] = true, [895] = true },
})
-- chat boxes, as when logged in [inferred]
for _, iface in ipairs({ 137, 464, 1467, 1470, 1471, 1472, 1529 }) do
    c:openInterface(iface)
end
-- recorded interfaces that have a dump
local ifacesMissing = {}
for _, iface in ipairs(replay and replay.ifaces or {}) do
    local f = io.open(clientMod.IFACES .. "iface-" .. iface .. ".lua", "r")
    if f then
        f:close()
        if c.ifaces[iface] == nil then c:openInterface(iface) end
    else
        ifacesMissing[#ifacesMissing + 1] = iface
    end
end

local function manifest(d)
    local f = io.open(d .. "plugin.json", "r")
    if f == nil then
        return {}
    end
    local text = f:read("a")
    f:close()
    local deps = {}
    local function read(block, optional)
        -- folder names, and mod.io ids for plugins/<id> in the client
        for _, pattern in ipairs({ '"([^"]+)"%s*:%s*"([^"]+)"', '"([^"]+)"%s*:%s*(%d+)' }) do
            for alias, folder in (block or ""):gmatch(pattern) do
                local present = io.open(slash(root .. folder) .. "plugin.json", "r")
                if present then present:close() end
                if not optional or present then deps[alias] = folder end
                if optional and not present then
                    io.stderr:write(("optional dependency %s (%s) not found under %s: running without it\n")
                        :format(alias, folder, root))
                end
            end
        end
    end
    read(text:match('"requiredDependencies"%s*:%s*(%b{})'), false)
    -- optional ones when installed, unless RS3_SIM_OPTIONAL=off
    if os.getenv("RS3_SIM_OPTIONAL") ~= "off" then
        read(text:match('"optionalDependencies"%s*:%s*(%b{})'), true)
    end
    return deps
end

local function register(n, d, seen)
    if seen[n] then return end
    seen[n] = true
    local deps = {}
    for alias, folder in pairs(manifest(d)) do
        register(folder, slash(root .. folder), seen)
        deps[alias] = folder
    end
    c:plugin(n, d, deps)
end
register(name, dir, {})

-- preload ids and config, client data in game
local wanted = {}
for _, p in pairs(c.plugins) do
    local list = io.popen('dir /s /b "' .. p.dir:gsub("/", "\\") .. '*.lua" 2>nul')
    for path in list:lines() do
        local f = io.open(path, "r")
        if f then
            local text = f:read("a")
            for t in text:gmatch("[^%w_]id%.(%u[%w_]*)") do
                local _ = id[t]
            end
            for t in text:gmatch("config%.(%u[%w_]*)") do
                if CONFIG_TYPES[t] then wanted[t] = true end
            end
            for t in text:gmatch("var%.(Var%w+)") do
                if VAR_DOMAINS[t] then wanted[t] = true end
            end
            f:close()
        end
    end
    list:close()
end
if wanted.Enum then
    for _, t in ipairs({ "Quest", "Obj", "NPC", "Struct", "DBRow" }) do wanted[t] = true end
end
local types = {}
for t in pairs(wanted) do types[#types + 1] = t end
if #types > 0 then
    os.execute(('set "RS3_CONFIG_DB=%srs3-cache.db" && python -I "%sconfigdump.py" "%s" %s >nul'):format(DATA, HERE,
        CONFIG, table.concat(types, " ")))
    for _, t in ipairs(types) do
        local _ = VAR_DOMAINS[t] and game.var[t] or config[t]
    end
end

local tick = 0

-- heap cap
local MAX_KB = (tonumber(os.getenv("RS3_SIM_MAX_MB")) or 2048) * 1024
local HEAPLOG = os.getenv("RS3_SIM_HEAPLOG") ~= nil

local function capped()
    local kb = collectgarbage("count")
    if HEAPLOG then print(("tick %6d  heap %9.0f KB"):format(tick, kb)) end
    if kb <= MAX_KB then return end
    print(("heap past %d MB at tick %d, stopped; model-side KB so far %.0f"):format(MAX_KB // 1024, tick, c.modelKB))
    local rows = c:profileReport(1)
    table.sort(rows, function(a, b) return a.kbPerSecond > b.kbPerSecond end)
    for i = 1, math.min(8, #rows) do
        print(("  %-12s %-50s %10.0f KB over %d calls"):format(rows[i].plugin, rows[i].key:sub(1, 50),
            rows[i].kbPerSecond, rows[i].calls))
    end
    os.exit(2)
end

-- [played] tick clocks, apart from frames
local LOGIC_MS, SERVER_TICKS = 20, 30
local logicMs = 0

-- kills on a timeline and reach mode, one table for the local limit
local fights = {
    every = tonumber(os.getenv("RS3_SIM_KILL_EVERY")) or 750,
    queue = {},
    reach = os.getenv("RS3_SIM_REACH") ~= nil or os.getenv("RS3_SIM_FINDINGS") ~= nil,
    budget = tonumber(os.getenv("RS3_SIM_BUDGET_S")),
}
-- RS3_SIM_BUDGET_S: past it, the rest is skipped and the run still reports
fights.late = function()
    if not fights.budget or os.clock() < fights.budget then return false end
    if not fights.lateAt then
        fights.lateAt = fights.laps and fights.laps[#fights.laps] and fights.laps[#fights.laps][1] or "start"
        io.stderr:write(("out of time: %g s budget spent after %s\n"):format(tonumber(os.getenv("RS3_SIM_BUDGET_S")), fights.lateAt))
    end
    return true
end
stimulus.late = fights.late
-- RS3_SIM_FIRST: click the control showing this text first
stimulus.first = os.getenv("RS3_SIM_FIRST") and os.getenv("RS3_SIM_FIRST"):lower() or nil
local function runFights()
    if fights.start and fights.every > 0 and tick % fights.every == 0 then fights.start() end
    local due, queue = {}, fights.queue
    for i = #queue, 1, -1 do
        if queue[i].at <= tick then
            table.insert(due, 1, table.remove(queue, i))
        end
    end
    table.sort(due, function(a, b) return a.at < b.at or (a.at == b.at and a.n < b.n) end)
    for _, f in ipairs(due) do f.fn() end
end

-- n frames
local function step(n)
    for _ = 1, n do
        if fights.sampler and simMs >= (fights.nextSample or 0) then fights.sampler() end
        if collectgarbage("count") > clientMod.MAX_KB then
            io.stderr:write(("memory cap: Lua heap %.0f MB between plugin calls, at %.1f s\n%s\n")
                :format(collectgarbage("count") / 1024, simMs / 1000, debug.traceback("", 2)))
            io.stdout:flush()
            os.exit(3)
        end
        net.pace(FRAME_MS)
        simMs = simMs + FRAME_MS
        while logicMs + LOGIC_MS <= simMs do
            logicMs = logicMs + LOGIC_MS
            if tick % 50 == 0 then capped() end
            tick = tick + 1
            fire("Logic", { logicTick = tick })
            runFights()
            if tick % SERVER_TICKS == 0 then
                fire("ServerLogic", {})
            end
        end
        c.input.tick()
        c:frameCheck()
        httpTick()
        -- lean: every 4th frame drawn
        clientMod.FRAME = (clientMod.FRAME or 0) + 1
        if not clientMod.LEAN or clientMod.FRAME % 4 == 0 then
            fire("Draw", { timeDeltaSecs = FRAME_MS * (clientMod.LEAN and 4 or 1) / 1000 })
        end
        if LIVE then LIVE.tick() end
    end
end

-- wall and simulated time a phase took, to stderr as it ends
fights.lapAt, fights.lapSim, fights.laps = os.clock(), 0, {}
fights.lap = function(label)
    local now = os.clock()
    local wall, sim = now - fights.lapAt, (simMs - fights.lapSim) / 1000
    local lap = { label, wall, sim, at = (simMs - (fights.jumpedMs or 0)) / 1000 }
    fights.laps[#fights.laps + 1] = lap
    -- calls by line this phase
    local sites = clientMod.SITES
    if sites then
        local totals, prev, diff = {}, fights.apiPrev or {}, {}
        for src, byLine in pairs(sites.api) do
            for line, byName in pairs(byLine) do
                for callName, n in pairs(byName) do
                    local key = src .. "\0" .. line .. "\0" .. callName
                    totals[key] = n
                    local d = n - (prev[key] or 0)
                    if d > 0 then diff[#diff + 1] = { key = key, n = d } end
                end
            end
        end
        table.sort(diff, function(a, b) return a.n > b.n end)
        lap.api = {}
        for i = 1, math.min(60, #diff) do
            local src, line, callName = diff[i].key:match("^(.-)%z(%d+)%z(.*)$")
            lap.api[i] = { path = src:sub(2), line = tonumber(line), name = callName, n = diff[i].n }
        end
        fights.apiPrev = totals
    end
    local layouts, layoutSecs = c.input.layouts - (fights.layoutsPrev or 0), c.input.layoutSecs - (fights.layoutSecsPrev or 0)
    fights.layoutsPrev, fights.layoutSecsPrev = c.input.layouts, c.input.layoutSecs
    io.stderr:write(("phase %-20s %7.1f s wall %8.1f s simulated %6.0f MB  %d layouts %.1f s\n"):format(label, wall, sim,
        collectgarbage("count") / 1024, layouts, layoutSecs))
    io.stderr:flush()
    fights.lapAt, fights.lapSim = now, simMs
end

local function run(secs)
    step(math.floor(secs * 1000 / FRAME_MS))
end

-- wait out a load; seconds waited
fights.settle = function(capSecs)
    local function spent()
        local t = 0
        for _, s in pairs(c.profile[name] or {}) do t = t + s.gameMs end
        return t
    end
    local frames, waited, peak, quiet = 50, 0, 0, 0
    while waited < capSecs * 1000 and quiet < 3 do
        local before = spent()
        step(frames)
        waited = waited + frames * FRAME_MS
        local perFrame = (spent() - before) / frames
        peak = math.max(peak, perFrame)
        quiet = (perFrame < 0.2 or perFrame <= peak / 2) and quiet + 1 or 0
    end
    return waited / 1000
end

-- every subscribed event, three payloads each
local EVENTS = stimulus.events(TYPINGS)
-- the player's account [RS3_SIM_PLAYER]
local function setVar(varId, value)
    local h = game.var.VarPlayer.FromID(varId)
    if h == nil then return end
    local row = rawget(h, "__row")
    if row.isVarBit then
        local old = varValues.VarPlayer[row.baseId] or 0
        varValues.VarPlayer[row.baseId] = (old & ~row.varBitMask) | ((value << row.shift) & row.varBitMask)
    else
        varValues.VarPlayer[row.id] = value
    end
end
do
    local quests = {}
    local ok, data = pcall(dofile, CONFIG .. "Quest.lua")
    for _, s in pairs(ok and data.rows or {}) do
        local q = load("return " .. s)()
        local x = clientMod.questVarOf(q.id)
        q.questVar = x and x.varId and x or nil
        quests[#quests + 1] = q
    end
    profile = dofile(HERE .. "simplayer.lua").new(net.PLAYER, {
        skills = getmetatable(game.SkillType).__index, quests = quests,
    })
    for _, q in ipairs(profile.finished) do setVar(q.questVar.varId, q.questVar.endState) end
    for _, q in ipairs(profile.started) do setVar(q.questVar.varId, q.questVar.startState) end
    -- RS3_SIM_VARS: a real account's vars over it
    if os.getenv("RS3_SIM_VARS") then
        for varId, value in pairs(dofile(os.getenv("RS3_SIM_VARS"))) do setVar(varId, value) end
    end
    for id, v in pairs(profile.achievements) do playerAchievements[id] = v end
    me.displayName = profile.displayName
    -- saved rows seeded, RS3_SIM_SEED
    local seedFile = os.getenv("RS3_SIM_SEED")
    if seedFile then
        local mine = (string.gsub(string.lower(profile.displayName), "[^%w]", "_"))
        local function rename(v)
            if type(v) == "string" then return (v:gsub("@CHAR@", mine)) end
            if type(v) ~= "table" then return v end
            local out = {}
            for k, x in pairs(v) do out[rename(k)] = rename(x) end
            return out
        end
        -- log only; RS3_SIM_SEED_SETTINGS=1 adds view settings
        local settingsToo = os.getenv("RS3_SIM_SEED_SETTINGS") == "1"
        for k, v in pairs(dofile(seedFile)) do
            if settingsToo or not k:find("[Ss]ettings") then store[rename(k)] = rename(v) end
        end
    end
    HELD[93].items = profile.backpack
    HELD[94].items = profile.worn
    HELD[623].items = { { 995, profile.coins } }
end

local payloadCtx
payloadCtx = {
    name = me.displayName, enums = enums, standIn = standIn,
    classes = stimulus.classes(TYPINGS),
    unknown = function(what) c:_unknown(what) end,
    userdata = function(v) clientMod.USERDATA[v] = true end,
    make = {
        CoordGrid = function() return me.coordGrid end,
        Vector3 = function() return game.Vector3.new(me.position.x, 0, me.position.z) end,
        ObjType = function() return config.Obj.FromID(379) end,
        InvTypeProxy = function() return config.Inv.FromID(93) end,
        PlayerEntity = function() return me end,
        Component = function()
            return payloadCtx.layer or c.ui.Layer.new(c.ui.Interfaces:GetComponent(96796734))
        end,
        -- varbit set through its base
        VarType = function(i)
            varValues.VarPlayer[3814] = i << 5
            return game.var.VarPlayer.TOPLEVEL_V2_ACTIVE_SKINSET
        end,
    },
}

-- the world around the player
local menuComponent
world = dofile(HERE .. "simworld.lua").new({
    config = config, grid = grid, vec3 = game.Vector3.new, center = me.coordGrid, enums = game,
    drops = dofile(HERE .. "drops.lua"), dropsDir = HERE .. "../../data/client/drops/",
    typed = function(kind, i) return stimulus.object(kind, i, payloadCtx, 2) end,
    mark = function(v) clientMod.USERDATA[v] = true end,
    component = function()
        menuComponent = menuComponent or c.ui.Layer.new(c.ui.Interfaces:GetComponent(96796734))
        return menuComponent
    end,
})
payloadCtx.world = world
world.populate()

-- recorded var and inventory changes as event payloads
if replay then
    local changes = {}
    for _, v in ipairs(replay.vars or {}) do
        local domain = (v.domain == "VarBit" or v.varbit) and "VarPlayer" or v.domain
        local api = game.var[domain or "VarPlayer"]
        local h = type(api) == "table" and api.FromID and api.FromID(v.id)
        if h ~= nil then
            for _, ch in ipairs(v.changes) do
                changes[#changes + 1] = { handle = h, id = v.id, domain = domain, old = ch[1], new = ch[2] }
            end
        end
    end
    local invEvents = {}
    for _, inv in ipairs(replay.invs or {}) do
        local cfg = config.Inv.FromID(inv.id)
        if cfg ~= nil then
            local slots = {}
            for _, it in ipairs(inv.snaps[#inv.snaps] or {}) do slots[#slots + 1] = it[1] end
            invEvents[#invEvents + 1] = { inv = cfg, slots = slots }
        end
    end
    local baseEvent = world.event
    world.event = function(ev, i)
        if ev == "VarTransmit" and #changes > 0 then
            local ch = changes[(i - 1) % #changes + 1]
            if ch.domain == "VarPlayer" and math.type(ch.new) == "integer" then setVar(ch.id, ch.new) end
            return { var = ch.handle, oldValue = ch.old, newValue = ch.new }
        elseif ev:match("^Inventory") and #invEvents > 0 then
            local e = invEvents[(i - 1) % #invEvents + 1]
            return { inv = e.inv, slotsUpdated = e.slots }
        end
        return baseEvent(ev, i)
    end
end

-- kills on a timeline, the boss round, inventory activity and the source vocabulary
assert(loadfile(HERE .. "sim/drive/fights.lua"))({ HERE = HERE, clientMod = clientMod, world = world, profile = profile, dir = dir, fire = fire, config = config, game = game, me = me, HELD = HELD, varValues = varValues, SERVER_TICKS = SERVER_TICKS, fights = fights, setVar = setVar, tick_live = function() return tick end })
local eventsFired, eventErrors = {}, {}
-- per-plugin layer [docs], DeleteAll [inferred]
local HOSTED = { SettingsLayerReady = true, ContentLayerReady = true }
local hostLayers = {}
-- drop host layers a plugin destroyed
local function pruneHosts()
    for key, layer in pairs(hostLayers) do
        if rawget(clientMod.fake.unwrap(layer), "_destroyed") then hostLayers[key] = nil end
    end
end
local function hostLayer(owner, ev)
    local key = (owner and owner.name or "?") .. " " .. ev
    pruneHosts()
    local layer = hostLayers[key]
    if layer == nil then
        layer = c.ui.Layer.new(c.ui.Interfaces:GetComponent(96796734))
        -- [inferred] panel size off a 12-20 screenshot
        layer:SetPos(1600, 600)
        layer:SetSize(540, 448)
        hostLayers[key] = layer
    else
        layer:DeleteAll()
    end
    return layer
end

-- each subscriber gets its own layer
local function fireHosted(ev, fields, i)
    local list = {}
    for _, fn in pairs(handlers[ev]) do list[#list + 1] = fn end
    for _, fn in ipairs(list) do
        payloadCtx.layer = hostLayer(handlerOwner[fn], ev)
        fn(stimulus.payload(fields, i, payloadCtx, ev))
    end
    payloadCtx.layer = nil
end

-- RS3_SIM_PROGRESS=1: phases to stderr
local PROGRESS = os.getenv("RS3_SIM_PROGRESS") ~= nil
if PROGRESS then clientMod.SAMPLES = {} end

-- phase, then busiest lines
local function progress(...)
    if not PROGRESS then return end
    io.stderr:write(os.clock(), " ", table.concat({ ... }, " "), "\n")
    local top = {}
    for at, n in pairs(clientMod.SAMPLES or {}) do top[#top + 1] = { at, n } end
    table.sort(top, function(a, b) return a[2] > b[2] end)
    for i = 1, math.min(12, #top) do io.stderr:write("    ", top[i][1], " ", top[i][2], "\n") end
    clientMod.SAMPLES = {}
end

local function storm()
    local names = {}
    for ev in pairs(EVENTS) do names[#names + 1] = ev end
    table.sort(names)
    for _, ev in ipairs(names) do
        local fields = EVENTS[ev]
        if handlers[ev] and next(handlers[ev]) and ev ~= "Logic" and ev ~= "Draw" and ev ~= "ServerLogic" then
            local before = #c.errors
            for i = 1, 3 do
                progress("event", ev, i)
                if HOSTED[ev] and fields then
                    fireHosted(ev, fields, i)
                else
                    fire(ev, fields and stimulus.payload(fields, i, payloadCtx, ev) or nil)
                end
                step(2)
            end
            eventsFired[ev] = (eventsFired[ev] or 0) + 3
            eventErrors[ev] = (eventErrors[ev] or 0) + (#c.errors - before)
        end
    end
end

local CLICK_ROUNDS = tonumber(os.getenv("RS3_SIM_CLICK_ROUNDS")) or 4
local CLICK_CAP = tonumber(os.getenv("RS3_SIM_CLICK_CAP")) or (fights.reach and 1500 or 120)
local function keptTotal()
    local n = 0
    for _, k in pairs(c:keptCallbacks()) do n = n + k end
    return n
end
if os.getenv("RS3_SIM_LIVE") then
    LIVE = assert(loadfile(HERE .. "sim/live.lua"))({ HERE = HERE, c = c, clientMod = clientMod, stimulus = stimulus,
        keptTotal = keptTotal, fights = fights, name = name, dir = os.getenv("RS3_SIM_LIVE"),
        simMs = function() return simMs end })
end
local clickRounds = {}
-- census results, out of the heap figures
fights.censusKB = 0
-- memory over time, every 5 s
if FINDINGS or os.getenv("RS3_SIM_TIMELINE") then
    fights.timeline = {}
    fights.sampler = function()
        fights.nextSample = simMs + 5000
        fights.timeline[#fights.timeline + 1] = { t = (simMs - (fights.jumpedMs or 0)) / 1000,
            kb = c:luaKB() - fights.censusKB, kept = keptTotal(), live = stimulus.live(c) }
    end
end
-- the var driver: vars a click starts watching, walked through their values
assert(loadfile(HERE .. "sim/drive/vars.lua"))({ clientMod = clientMod, c = c, fire = fire, game = game, varValues = varValues, stimulus = stimulus, fights = fights, step = step })
local function clickRound()
    progress("clicks")
    -- RS3_SIM_EXPLORE_LOG=file: each pick, click and pass end
    local logPath = os.getenv("RS3_SIM_EXPLORE_LOG")
    if logPath then
        local f = io.open(logPath, "a")
        f:write(("-- pass %d\n"):format(#clickRounds + 1))
        stimulus.log = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
            f:write(table.concat(parts, "\t"), "\n")
            f:flush()
        end
    end
    local before = #c.errors
    if fights.settingsAtStart == nil then
        fights.settingsAtStart = {}
        for k, v in pairs(store) do
            local low = type(k) == "string" and k:lower() or ""
            if low:find("setting") or low:find("config") or low:find("option") or low:find("pref") then
                fights.settingsAtStart[k] = copy(v)
            end
        end
    end
    -- one plugin panel a pass [inferred]
    local panel = #clickRounds % 2 == 1 and handlers.SettingsLayerReady and next(handlers.SettingsLayerReady)
        and "SettingsLayerReady" or "ContentLayerReady"
    if handlers[panel] and next(handlers[panel]) then
        pruneHosts()
        for _, layer in pairs(hostLayers) do layer._props.hidden = true end
        fireHosted(panel, EVENTS[panel], 1)
        pruneHosts()
        -- [inferred] one plugin's panel a pass
        local keys = {}
        for key in pairs(hostLayers) do
            if key:sub(-#panel) == panel then keys[#keys + 1] = key end
        end
        table.sort(keys)
        if #keys > 0 then
            hostLayers[keys[(#clickRounds // 2) % #keys + 1]]._props.hidden = false
        end
        step(2)
        if stimulus.log then
            for k, v in pairs(store) do
                if type(k) == "string" and k:find("[Ss]ettings") and type(v) == "table" then
                    stimulus.log("saved", k, "liteView=" .. tostring(v.liteView), "liteX=" .. tostring(v.liteX))
                end
            end
            for key, layer in pairs(hostLayers) do
                local x, y = c:centre(layer)
                stimulus.log("panel", key, layer._props.hidden and "hidden" or "shown", #(layer._children or {}),
                    x, y, #stimulus.targets(c))
            end
        end
    end
    -- after the first passes, a short pass: reloads are for leaks
    local cap = #clickRounds < CLICK_ROUNDS and CLICK_CAP or (tonumber(os.getenv("RS3_SIM_RELOAD_CLICKS")) or 150)
    local clicks, missed = stimulus.explore(c, step, cap)
    step(10)
    clickRounds[#clickRounds + 1] = {
        clicks = clicks, missed = missed, kb = c:luaKB() - fights.censusKB, live = stimulus.live(c), kept = keptTotal(),
        errors = #c.errors - before,
    }
end

-- saved data, on disk in game
local function storeKB()
    local s = holders.census({ { store, "store" } }, 0)
    return (s.store and s.store.bytes or 0) / 1024
end

-- a handle reaches its component
holders.through = function(o)
    local real = type(o) == "table" and clientMod.fake.unwrap(o)
    if real and real ~= o then return real, "handle" end
end

local censusRoots = { { c, "client" }, { game, "game" }, { handlers, "events" }, { store, "persistentdb" },
    { debug.getregistry(), "registry" } }
local baseline = c:luaKB()
c:pon(name)
fights.lap("load")
local loadsMs = { c.plugins[name].lastLoadMs }
local findsAtLoad = finds.total
run(seconds)
fights.lap("first seconds")
if fights.reach then fights.settled = fights.settle(120) end
fights.lap("settle")
-- write the build layer for specdiff
if os.getenv("RS3_SIM_SPEC") then
    assert(loadfile(HERE .. "sim/checks/specout.lua"))({ HERE = HERE, c = c, clientMod = clientMod })(
        os.getenv("RS3_SIM_SPEC"), 96796734)
    os.exit(0)
end
storm()
fights.lap("event storm")
for _ = 1, CLICK_ROUNDS do
    if fights.late() then break end
    clickRound()
end
fights.lap("click passes")

-- the clocks jumped, timers fire
fights.jump = function(secs)
    local servers = math.min(200, secs * 1000 // (LOGIC_MS * SERVER_TICKS))
    tick = tick + secs * 1000 // LOGIC_MS
    simMs, logicMs = simMs + secs * 1000, logicMs + secs * 1000
    fights.jumpedMs = (fights.jumpedMs or 0) + secs * 1000
    for _ = 1, servers do fire("ServerLogic", {}) end
    fire("Logic", { logicTick = tick })
    step(5)
end

-- game failures switched on and off, error handlers forced, never-run functions called directly
assert(loadfile(HERE .. "sim/drive/faults.lua"))({ clientMod = clientMod, c = c, world = world, name = name, handlers = handlers, fire = fire, store = store, game = game, HELD = HELD, finds = finds, stimulus = stimulus, fights = fights, step = step, run = run, keptTotal = keptTotal, simMs_live = function() return simMs end })
if fights.reach then
    if not fights.late() then fights.sent = fights.vocab(step) end
    fights.lap("source vocabulary")
    if not fights.late() then fights.bosses = fights.round(step) end
    fights.lap("boss round")
    if not fights.late() then fights.changes = fights.activity(step) end
    fights.lap("inventory activity")
    -- call counts cover play; the leak checks after run untraced
    clientMod.TRACE_CALLS = false
    -- RS3_SIM_NOFAULTS: forced runs
    if not os.getenv("RS3_SIM_NOFAULTS") and not fights.late() then fights.faultResults = fights.faultTest() end
    fights.lap("failures")
    if not os.getenv("RS3_SIM_NOFAULTS") and not fights.late() then fights.forcedResults = fights.forceHandlers() end
    fights.lap("handlers forced")
    -- direct calls even when late: each one is bounded on its own
    fights.calledResults = fights.forceCalls(clientMod.FORCE and clientMod.FORCE.__calls)
    fights.lap("direct calls")
    -- clocks jumped a minute, two, an hour, a day
    if not fights.late() then
        for _, secs in ipairs({ 65, 130, 3600, 86400 }) do fights.jump(secs) end
    end
    fights.lap("clock jumps")
elseif os.getenv("RS3_SIM_FAULTS") then
    fights.faultResults = fights.faultTest()
    fights.forcedResults = fights.forceHandlers()
    fights.calledResults = fights.forceCalls(clientMod.FORCE and clientMod.FORCE.__calls)
end

-- leak checks: panels reopened, idle, world churn, relog, event repeats, reloads and dependency reloads
local playerLines, heap, saved, census, mainCopies, mainLoads, keptSnap, chainLines, depLines
do
    local m = assert(loadfile(HERE .. "sim/checks/leaks.lua"))({ clientMod = clientMod, c = c, holders = holders, dir = dir, reloads = reloads, seconds = seconds, root = root, name = name, handlers = handlers, fire = fire, copy = copy, store = store, game = game, finds = finds, stimulus = stimulus, net = net, httpTick = httpTick, fights = fights, step = step, run = run, EVENTS = EVENTS, payloadCtx = payloadCtx, HOSTED = HOSTED, fireHosted = fireHosted, progress = progress, storm = storm, CLICK_ROUNDS = CLICK_ROUNDS, keptTotal = keptTotal, clickRound = clickRound, storeKB = storeKB, censusRoots = censusRoots, loadsMs = loadsMs, findsAtLoad = findsAtLoad })
    playerLines, heap, saved, census, mainCopies, mainLoads, keptSnap, chainLines, depLines = m.playerLines, m.heap, m.saved, m.census, m.mainCopies, m.mainLoads, m.keptSnap, m.chainLines, m.depLines
end
-- report
assert(loadfile(HERE .. "sim/findings.lua"))({
    FINDINGS = FINDINGS,
    HERE = HERE,
    CLICK_ROUNDS = CLICK_ROUNDS,
    baseline = baseline,
    c = c,
    census = census,
    chainLines = chainLines,
    clickRounds = clickRounds,
    clientMod = clientMod,
    depLines = depLines,
    dir = dir,
    eventErrors = eventErrors,
    eventsFired = eventsFired,
    fights = fights,
    game = game,
    handlers = handlers,
    heap = heap,
    holders = holders,
    httpTick = httpTick,
    ifacesMissing = ifacesMissing,
    keptSnap = keptSnap,
    logs = logs,
    mainCopies = mainCopies,
    mainLoads = mainLoads,
    missingField = missingField,
    name = name,
    net = net,
    playerLines = playerLines,
    reloads = reloads,
    replay = replay,
    saved = saved,
    seconds = seconds,
    simMs = simMs,
    stimulus = stimulus,
    used = used,
})
