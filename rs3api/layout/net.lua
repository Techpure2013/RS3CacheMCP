-- The sim's network card: plugin HTTP requests go out for real through curl and
-- come back on the sim clock after their real latency.
--
-- local net = dofile(LAYOUT .. "net.lua")
-- net.send(job), net.tick() each frame, net.pace(frameMs), net.drain(secs), net.report()
--
-- [played] seen in game, [docs] the API docs, [inferred] untested

local net = {}

-- live through netd, or off
net.MODE = os.getenv("RS3_SIM_NET") or "live"
-- who this sim is, for netd's logs
net.PLAYER = os.getenv("RS3_SIM_PLAYER") or "player1"
-- reply to held writes: ok, error, timeout
net.WRITE_REPLY = os.getenv("RS3_SIM_WRITE_REPLY") or "ok"
net.PORT = tonumber(os.getenv("RS3_NET_PORT")) or 47640
net.PARALLEL = 6
net.MAX = tonumber(os.getenv("RS3_SIM_NET_MAX")) or 300
net.TIMEOUT_S = 40

local DIR = ((os.getenv("TEMP") or "."):gsub("\\", "/")) .. "/rs3sim-net/" .. os.time() .. "-" .. math.random(1, 1e9) .. "/"
os.execute('mkdir "' .. DIR:gsub("/", "\\") .. '" 2>nul')

local queue, flying, log, seq = {}, {}, {}, 0
local seen = {}

local function readAll(path, binary)
    local f = io.open(path, binary and "rb" or "r")
    if f == nil then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function writeAll(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

-- curl config strings: backslash and quote escaped
local function quoted(s)
    return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local win = function(p) return (p:gsub("/", "\\")) end

-- netd up, started once if not
local netdUp = false
local function ensureNetd()
    if netdUp then return end
    -- up only when it answers
    local probe = ('curl.exe -s -o nul -m 3 http://127.0.0.1:%d/ 2>nul'):format(net.PORT)
    local _, _, code = os.execute(probe)
    if code ~= 0 then
        -- detached: no shared pipes
        local dir = HERE:match("^%a:") and HERE or (io.popen("cd"):read("l") .. "/" .. HERE)
        os.execute(('powershell -NoProfile -Command "Start-Process python -WindowStyle Hidden '
            .. '-ArgumentList \'\\"%snetd.py\\"\', %d" >nul 2>nul'):format(win(dir), net.PORT))
        for _ = 1, 10 do
            local _, _, again = os.execute(probe)
            code = again
            if code == 0 then break end
        end
    end
    netdUp = code == 0
end

local function start(job)
    ensureNetd()
    seq = seq + 1
    local base = DIR .. seq
    job.files = { cfg = base .. ".cfg", cmd = base .. ".cmd", body = base .. ".body", head = base .. ".head",
        meta = base .. ".meta", err = base .. ".err", fin = base .. ".fin", out = base .. ".out" }
    local f = job.files
    local cfg = {
        "url = " .. quoted(("http://127.0.0.1:%d/fetch"):format(net.PORT)),
        "request = \"POST\"",
        "output = " .. quoted(f.body),
        "dump-header = " .. quoted(f.head),
        "write-out = " .. quoted("%{http_code} %{time_total} %{size_download} %{time_starttransfer}"),
        "max-time = " .. net.TIMEOUT_S,
        "silent", "show-error",
        "header = " .. quoted("X-Sim-Player: " .. net.PLAYER),
        "header = " .. quoted("X-Sim-Plugin: " .. tostring(job.plugin)),
        "header = " .. quoted("X-Sim-Method: " .. job.method),
        "header = " .. quoted("X-Sim-Url: " .. job.url),
        "header = " .. quoted("X-Sim-Write-Reply: " .. net.WRITE_REPLY),
        "header = \"Expect:\"",
    }
    for i, h in ipairs(job.headers) do cfg[#cfg + 1] = "header = " .. quoted(("X-Sim-Header-%d: %s"):format(i, h)) end
    writeAll(f.out, job.body or "")
    cfg[#cfg + 1] = "data-binary = " .. quoted("@" .. f.out)
    writeAll(f.cfg, table.concat(cfg, "\n") .. "\n")
    writeAll(f.cmd, ("@curl.exe -K \"%s\" > \"%s\" 2> \"%s\"\r\n@echo %%errorlevel%% > \"%s\"\r\n")
        :format(win(f.cfg), win(f.meta), win(f.err), win(f.fin)))
    -- cmd /c, not start's /k
    os.execute('start "" /b cmd /c "' .. win(f.cmd) .. '" >nul 2>nul')
    job.startClock = os.clock()
    flying[#flying + 1] = job
end

--- A request from a plugin: url, method, headers, body, done(result)
function net.send(job)
    job.headers = job.headers or {}
    local entry = { plugin = job.plugin, method = job.method, url = job.url, bytesOut = #(job.body or "") }
    log[#log + 1] = entry
    job.entry = entry
    if net.MODE == "off" then
        entry.kind = "offline"
        job.result = { failed = true, errorInfo = "offline in the sim", ms = 0 }
    elseif job.denied then
        -- [inferred] a url outside the manifest fails
        entry.kind = "denied"
        job.result = { failed = true, errorInfo = job.denied, ms = 0 }
    elseif #log > net.MAX then
        local prior = job.method == "GET" and seen[job.url]
        entry.kind = prior and "replayed" or "over the run cap"
        job.result = prior or { failed = true, errorInfo = "over the sim's request cap", ms = 0 }
    else
        entry.kind = "live"
        queue[#queue + 1] = job
        return
    end
    job.ready = true
    flying[#flying + 1] = job
end

-- netd's X-Sim-* reply headers
local function simHeaders(head)
    local h = {}
    for k, v in head:gmatch("[Xx]%-[Ss]im%-([%w%-]+):[ \t]*([^\r\n]*)") do h[k:lower()] = v end
    return h
end

local function finish(job)
    local f = job.files
    local exit = tonumber((readAll(f.fin) or ""):match("%d+")) or -1
    local h = simHeaders(readAll(f.head, true) or "")
    local raw = readAll(f.body, true) or ""
    local headBytes = tonumber(h["head-bytes"]) or 0
    local r = {
        code = tonumber(h.code) or 0, ms = tonumber(h.ms) or 0, firstByteMs = tonumber(h["first-ms"]) or 0,
        header = raw:sub(1, headBytes), data = raw:sub(headBytes + 1),
        source = h.source or "?", problems = h.problems,
        timedOut = h["timed-out"] == "1", exit = exit,
        errorInfo = h.error or (readAll(f.err) or ""):gsub("%s+$", ""),
    }
    -- sim-side network failure
    r.failed = exit ~= 0 or r.code == 0
    if exit ~= 0 then r.errorInfo = "sim network: curl exit " .. exit .. " " .. r.errorInfo end
    for _, p in pairs(f) do os.remove(p) end
    if job.method == "GET" and not r.failed then seen[job.url] = r end
    return r
end

--- Starts queued requests and collects finished ones; returns the ones to deliver
function net.tick()
    while #queue > 0 and #flying < net.PARALLEL do
        start(table.remove(queue, 1))
    end
    local done = {}
    for i = #flying, 1, -1 do
        local job = flying[i]
        if not job.ready and job.files and readAll(job.files.fin) then
            job.result = finish(job)
            job.ready = true
            -- lands after its real latency, shared replies too
            job.due = (job.startClock or os.clock()) + (job.result.ms or 0) / 1000
        end
        if job.ready and os.clock() >= (job.due or 0) then
            table.remove(flying, i)
            local e, r = job.entry, job.result
            e.code, e.ms, e.bytesIn, e.firstByteMs = r.code or 0, r.ms or 0, #(r.data or ""), r.firstByteMs
            e.failed, e.timedOut, e.errorInfo = r.failed, r.timedOut, r.errorInfo
            e.kind = r.source or e.kind
            e.problems = r.problems
            done[#done + 1] = job
        end
    end
    return done
end

--- Requests still out on the wire
function net.busy()
    return #queue + #flying > 0
end

local lastFrame = os.clock()
--- With requests out, a frame takes its real length, so replies land on time
function net.pace(frameMs)
    if net.busy() then
        local due = lastFrame + frameMs / 1000
        while os.clock() < due do end
    end
    lastFrame = os.clock()
end

--- Waits for what is still out, up to secs, calling tickFn each round
function net.drain(secs, tickFn)
    local stop = os.clock() + secs
    while net.busy() and os.clock() < stop do
        tickFn()
    end
end

--- Every request made, in order
function net.requests()
    return log
end

return net
