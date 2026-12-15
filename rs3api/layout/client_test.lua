-- The client model against what gc-probe and Quest Helper showed on beta 951-3.
-- Each check names the in-game result it reproduces.
-- usage: lua client_test.lua

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local FIXTURES = HERE .. "client_fixtures/"
local PRETTYUI = os.getenv("RS3_PRETTYUI") or "C:/ProgramData/Jagex/RuneScape-BETA/dev_plugins/prettyui/"
local clientMod = dofile(HERE .. "client.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL  " .. name .. (detail and ("  " .. detail) or ""))
    end
end

-- anything, callable
local function anything(name)
    return setmetatable({}, {
        __index = function(t, k)
            local v = anything(name .. "." .. tostring(k))
            rawset(t, k, v)
            return v
        end,
        __call = function() return nil end,
        __tostring = function() return name end,
    })
end

-- the game side, just enough for prettyui
local function game()
    local handlers = {}
    local Event = setmetatable({}, { __index = function(t, name)
        local ch = {
            Subscribe = function(ref, fn) handlers[name .. ":" .. ref] = fn end,
            Unsubscribe = function(ref) handlers[name .. ":" .. ref] = nil end,
        }
        rawset(t, name, ch)
        return ch
    end })
    local id = anything("id")
    rawset(id, "Component", setmetatable({
        TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM = 96796734,
        TOPLEVEL_V2__PLUGIN_BUILD_LAYER_TOP = 96797567,
    }, { __index = function(_, k) return "id.Component." .. k end }))
    local vec = function(...) return { ... } end
    return {
        Event = Event,
        id = id,
        log = function() end,
        PersistentDB = anything("PersistentDB"),
        Vector2 = { new = vec },
        Vector4 = { new = vec },
        Mouse = anything("Mouse"),
    }, handlers
end

local function newClient(opts)
    local g = game()
    opts = opts or {}
    opts.game = g
    local c = clientMod.new(opts)
    -- [played] the plugin layers fill the screen at runtime: "parent 1920x1057"
    c:openInterface(1477, {
        boxes = { [62] = { w = 1920, h = 1057 }, [895] = { w = 1920, h = 1057 } },
        shown = { [62] = true, [895] = true },
        onScreen = { [62] = true, [895] = true },
    })
    c:plugin("prettyui", PRETTYUI)
    return c
end

-- probe: hook kept, unhooked freed
do
    local c = newClient()
    c:plugin("hooks", FIXTURES .. "hooks/")
    c:pon("hooks")
    collectgarbage()
    collectgarbage()
    local alive = {}
    for _, name in pairs(c.G.markers) do
        alive[name] = true
    end
    check("callback outlives Destroy (probe: hook kept)", alive.hook == true)
    check("unsubscribed first, freed (probe: unhooked freed)", alive.unhooked == nil)
end

-- child callback after parent Destroy
do
    local c = newClient()
    c:plugin("children", FIXTURES .. "children/")
    c:pon("children")
    collectgarbage()
    collectgarbage()
    check("child's callback outlives parent Destroy (probe)", next(c.G.childMarkers) ~= nil)
end

-- unsubscribing with nothing to remove
do
    local c = newClient()
    local hook = c.ui.Hook.ONMOUSEOVER
    local bare = c.ui.Layer.new(c.screen)
    local ok, err = pcall(bare.UnsubscribeAll, bare, hook)
    check("UnsubscribeAll with no hooks throws (probe)", not ok and tostring(err):find("doesn't have any active hooks", 1, true) ~= nil, tostring(err))
    ok, err = pcall(bare.Unsubscribe, bare, hook)
    check("keyless Unsubscribe with no hooks throws (probe)", not ok and tostring(err):find("doesn't have any active hooks", 1, true) ~= nil, tostring(err))
    ok = pcall(bare.Unsubscribe, bare, hook, "missing")
    check("keyed Unsubscribe never throws (probe)", ok)
    local hooked = c.ui.Layer.new(c.screen)
    hooked:Subscribe(c.ui.Hook.ONCLICK, function() end)
    ok, err = pcall(hooked.UnsubscribeAll, hooked, c.ui.Hook.ONBUTTONPRESSED)
    check("UnsubscribeAll names the kind with other hooks (Quest Helper log)", not ok and tostring(err):find("doesn't have any active hook of type ONBUTTONPRESSED", 1, true) ~= nil, tostring(err))
    ok, err = pcall(hooked.Unsubscribe, hooked, c.ui.Hook.ONMOUSEOVER)
    check("keyless Unsubscribe names the kind with other hooks (gc-probe T9b)", not ok and tostring(err):find("doesn't have any active hook of type ONMOUSEOVER", 1, true) ~= nil, tostring(err))
end

-- throwing call pins the copy
do
    local c = newClient()
    c:plugin("throwpin", FIXTURES .. "throwpin/")
    c:pon("throwpin")
    c:prl("throwpin")
    c:prl("throwpin")
    c:prl("throwpin")
    local loads = table.concat(c:copies("throwpin"), ",")
    check("a throwing call pins its copy (probe)", rawget(c.G, "pinThrew") == true and loads == "1,3,4", loads)
end

-- probe: window interface found; Quest Helper: parent 1920x1057
do
    local c = newClient()
    local layer = c.ui.Interfaces:GetComponent(96796734)
    check("plugin layer's interface is loaded (probe)", c.ui.Interfaces:GetInterface(layer.interfaceID) ~= nil)
    check("plugin layer is 1920x1057 (Quest Helper log)", layer.width == 1920 and layer.height == 1057,
        layer.width .. "x" .. layer.height)
end

-- probe loads 3 to 19: a plain plugin reloads clean
do
    local c = newClient()
    c:plugin("plain", FIXTURES .. "plain/")
    c:pon("plain")
    c:prl("plain")
    c:prl("plain")
    local loads = c:copies("plain")
    check("plain reload frees old copies (probe)", #loads == 1 and loads[1] == 3, table.concat(loads, ","))
end

-- leftovers cleared at unload
do
    local c = newClient()
    c:plugin("leftover", FIXTURES .. "leftover/")
    c:pon("leftover")
    c:poff("leftover")
    local alive = 0
    for comp in pairs(c.made) do
        if not rawget(comp, "_destroyed") then alive = alive + 1 end
    end
    check("component left at unload is cleared (gc-probe)", c.plugins.leftover.cleared == 1 and alive == 0,
        ("cleared %s, alive %d"):format(tostring(c.plugins.leftover.cleared), alive))
end

-- probe: no debug; canaries cross plugins through _G
do
    local c = newClient()
    c:plugin("plain", FIXTURES .. "plain/")
    c:pon("plain")
    check("no debug library in a plugin (probe)", c.plugins.plain.env.debug == nil)
    check("one _G for all plugins (canaries)", rawget(c.G, "fixtureLoads") == 1)
end

-- probe loads 7, 10, 13 and 8, 11: window and export loads freed
for _, kind in ipairs({ "window", "export" }) do
    local c = newClient()
    c:plugin(kind, FIXTURES .. kind .. "/", { prettyui = "prettyui" })
    c:pon(kind)
    c:prl(kind)
    c:prl(kind)
    local loads = c:copies(kind)
    check(kind .. " reload frees old copies (probe)", #loads == 1, table.concat(loads, ","))
end

-- Quest Helper: kept through prl and poff, freed by prl prettyui
do
    local c = newClient()
    c:plugin("field", FIXTURES .. "field/", { prettyui = "prettyui" })
    c:pon("field")
    c:prl("field")
    c:prl("field")
    check("prettyui callback keeps old copies (Quest Helper prl)", #c:copies("field") == 3)
    c:poff("field")
    check("poff frees nothing (Quest Helper poff)", #c:copies("field") == 3)
    c:pon("field")
    c:prl("prettyui")
    check("prl prettyui turns dependents off (Quest Helper)", c.plugins.field.env == nil)
    check("prl prettyui frees them all (Quest Helper)", #c:copies("field") == 0, table.concat(c:copies("field"), ","))
end

-- the fix asked of the API devs
do
    local c = newClient({ dropOnDestroy = true })
    c:plugin("field", FIXTURES .. "field/", { prettyui = "prettyui" })
    c:pon("field")
    c:prl("field")
    c:prl("field")
    check("with Destroy dropping callbacks, reload is clean", #c:copies("field") == 1)
end

local function fireLogic(handlers, e)
    for key, fn in pairs(handlers) do
        if key:sub(1, 6) == "Logic:" then
            fn(e)
        end
    end
end

-- the profiler: 10000 bytes a tick
do
    local g, handlers = game()
    local c = clientMod.new({ game = g })
    c:plugin("alloc", FIXTURES .. "alloc/")
    c:pon("alloc")
    c:resetProfile()
    for n = 1, 50 do
        fireLogic(handlers, { n = n })
    end
    local row = c:profileReport(1)[1]
    local perCall = row.kbPerSecond / row.calls
    -- the same work, measured directly
    collectgarbage("stop")
    local before = collectgarbage("count")
    local keep = string.rep("x", 10000) .. tostring(1)
    local direct = collectgarbage("count") - before
    collectgarbage("restart")
    check("profiler names the handler", row.key == "Event.Logic fixture-alloc" and row.plugin == "alloc", row.key)
    check("profiler counts the allocation", math.abs(perCall - direct) < 0.03 * direct,
        ("%.2f KB a call, direct %.2f%s"):format(perCall, direct, keep and "" or ""))
end

-- [played] the 1000 ms limit
do
    local g, handlers = game()
    local c = clientMod.new({ game = g })
    c:plugin("busy", FIXTURES .. "busy/")
    c.G.clock = os.clock
    c:pon("busy")
    fireLogic(handlers, { seconds = 0.5 })
    check("500 ms is allowed", #c.errors == 0, c.errors[1])
    fireLogic(handlers, { seconds = 1.5 })
    check("past 1000 ms errors", c.errors[1] ~= nil
        and c.errors[1]:find("Maximum function execution time of 1000 ms exceeded", 1, true) ~= nil, tostring(c.errors[1]))
end

-- coroutine time counted
do
    local function spinMs(name)
        local g, handlers = game()
        local c = clientMod.new({ game = g })
        c:plugin(name, FIXTURES .. name .. "/")
        c.G.clock = os.clock
        c:pon(name)
        fireLogic(handlers, { seconds = 0.3 })
        for _, r in ipairs(c:profileReport(1)) do
            if r.key == "Event.Logic fixture-" .. name then return r.msMost end
        end
        return 0
    end
    local plain, inside = spinMs("busy"), spinMs("cobusy")
    check("coroutine work is timed", inside > 0.5 * plain, ("%.1f ms in a coroutine, %.1f ms plain"):format(inside, plain))
end

-- loop around client calls billed
do
    local function loopMs(onClient)
        local g, handlers = game()
        local c = clientMod.new({ game = g })
        c:plugin("clientcall", FIXTURES .. "clientcall/")
        local find = function(id) return id end
        c.G.Find = onClient and function(id) return c:asModel(find, id) end or find
        c:pon("clientcall")
        fireLogic(handlers, {})
        for _, r in ipairs(c:profileReport(1)) do
            if r.key == "Event.Logic fixture-clientcall" then return r.msMost end
        end
        return 0
    end
    local plain, model = loopMs(false), loopMs(true)
    check("loop around client calls is billed", model > 0.5 * plain and model < 1.5 * plain,
        ("%.2f ms around model calls, %.2f ms plain"):format(model, plain))
end

-- handles from GetComponent and new
do
    local c = newClient()
    local a = c.ui.Interfaces:GetComponent(96796734)
    local b = c.ui.Interfaces:GetComponent(96796734)
    local keyed = { [a] = true }
    check("GetComponent gives a new handle (probe)", not rawequal(a, b) and a == b and keyed[b] == nil)
    local weak = setmetatable({}, { __mode = "k" })
    weak[c.ui.Layer.new(a)] = "live"
    local dead = c.ui.Layer.new(a)
    dead:Destroy()
    weak[dead] = "destroyed"
    dead = nil
    collectgarbage()
    collectgarbage()
    check("the client holds no handles (probe)", next(weak) == nil, tostring(next(weak)))
end

-- unloaded handlers
do
    local g, handlers = game()
    local c = clientMod.new({ game = g })
    c:plugin("ticker", FIXTURES .. "ticker/")
    c:pon("ticker")
    fireLogic(handlers, {})
    c:poff("ticker")
    fireLogic(handlers, {})
    check("an unloaded copy's handlers stop (Quest Helper copies)", rawget(c.G, "tickerCalls") == 1,
        tostring(rawget(c.G, "tickerCalls")))
end

-- throwing handler dropped
do
    local g, handlers = game()
    local c = clientMod.new({ game = g })
    c:plugin("throwhandler", FIXTURES .. "throwhandler/")
    c:pon("throwhandler")
    fireLogic(handlers, {})
    fireLogic(handlers, {})
    check("a throwing handler runs once (probe)", rawget(c.G, "throwCalls") == 1, tostring(rawget(c.G, "throwCalls")))
end

-- a call with the game's sandbox calls
local function sandboxCall(fn)
    local g = game()
    local c = clientMod.new({ game = g })
    c:openInterface(1477, { boxes = { [62] = { w = 1920, h = 1057 } }, shown = { [62] = true } })
    c:plugin("ticker", FIXTURES .. "ticker/")
    local extra0 = c.extraUs
    local result = c:_enter(c.plugins.ticker, "call", fn, c.G)
    return c, c.extraUs - extra0, result
end

-- library work, out of the instruction count
do
    local _, extraUs = sandboxCall(function()
        local t = {}
        for i = 1, 20000 do t[i] = (i * 7919) % 20000 end
        table.sort(t)
    end)
    check("a table.sort of 20000 is priced (lua54 7 ms, no instructions)", extraUs > 3000, ("%.0f us"):format(extraUs))
end

-- userdata in game
do
    local c, _, kind = sandboxCall(function(G)
        return G.type(G.ui.Interfaces:GetComponent(96796734))
    end)
    check("a component reads as userdata (probe objects line)", kind == "userdata", tostring(kind))
    check("plain tables stay tables", c.G.type({}) == "table")
end

-- a caught limit error
do
    local limit = clientMod.LIMIT_MS
    clientMod.LIMIT_MS = 50
    local c, _, after = sandboxCall(function()
        local ok = pcall(function()
            local x = 0
            for i = 1, 1e9 do x = x + i end
        end)
        local y = 0
        for i = 1, 100000 do y = y + i end
        return ok == false and "ran on"
    end)
    clientMod.LIMIT_MS = limit
    check("code after a caught limit error runs (probe limit step)", after == "ran on" and #c.errors == 0,
        tostring(after) .. " " .. tostring(c.errors[1]))
end

-- a plugin's full collect
do
    local c, extraUs = sandboxCall(function(G)
        local junk = {}
        for i = 1, 20000 do junk[i] = { i } end
        junk = nil
        G.collectgarbage("collect")
        return G.collectgarbage("isrunning")
    end)
    local row = c.profile.ticker.call
    -- 1.8 MB heap, 1 ms a MB
    check("a full collect costs the game's heap (probe frames line)", extraUs >= 1700, ("%.0f us"):format(extraUs))
    check("freed garbage is not negative allocation", row.kb > 0, ("%.0f KB"):format(row.kb))
end

-- a deep panel's size, one walk up
do
    local c = newClient()
    local Comp = clientMod.fake.Comp
    local leaf = c.ui.Layer.new(c.screen)
    for _ = 1, 40 do
        leaf = c.ui.Layer.new(leaf)
    end
    local real = clientMod.fake.unwrap and clientMod.fake.unwrap(leaf) or leaf
    local calls, placed = 0, Comp.placed
    Comp.placed = function(...)
        calls = calls + 1
        if calls > 1000 then error("too many placements") end
        return placed(...)
    end
    pcall(Comp.width, real)
    Comp.placed = placed
    check("width 40 deep is one walk up (Highlighter hang)", calls <= 45, calls .. " placements")
end

-- dynamic ids: range and reuse (gc-probe 0.5.0)
do
    local c = newClient()
    local host = c.ui.Interfaces:GetComponent(96796734)
    local ok, err = pcall(c.ui.Sprite.new, host, 210, 256)
    check("dynamic id 256 refused (gc-probe)", not ok
        and tostring(err):find("invalid dynamic ID, expected a value between 0 and 256", 1, true) ~= nil, tostring(err))
    ok, err = pcall(c.ui.Layer.new, host, 252, 1)
    check("category 252 refused (gc-probe panel)", not ok
        and tostring(err):find("invalid dynamic ID", 1, true) ~= nil, tostring(err))
    check("category 240 refused (gc-probe id scope)", not pcall(c.ui.Layer.new, host, 240, 7))
    check("category 235 made (docs)", pcall(c.ui.Layer.new, host, 235, 7))
    local left = c.ui.Layer.new(host, 200, 2)
    c.ui.Sprite.new(left, 210, 0)
    local fresh = c.ui.Layer.new(host, 200, 1)
    ok, err = pcall(c.ui.Text.new, fresh, 210, 0)
    check("same id in a sibling layer refused (gc-probe)", not ok
        and tostring(err):find("a component with this category and ID already exists", 1, true) ~= nil, tostring(err))
    left:Destroy()
    ok, err = pcall(c.ui.Text.new, fresh, 210, 0)
    check("id free again after Destroy", ok, tostring(err))
end

-- the loading marker inside a module (gc-probe 0.5.0)
do
    local c = newClient()
    c:plugin("loading", FIXTURES .. "loading/")
    c:pon("loading")
    local seen = c.G.loadingSeen or {}
    check("__PACKAGES_LOADING names the module chain (gc-probe)",
        seen.main == "main" and seen.module == "main=>sub" and seen.after == "main",
        ("%s / %s / %s"):format(tostring(seen.main), tostring(seen.module), tostring(seen.after)))
end

-- what kept callbacks reach
do
    local c = newClient()
    c:plugin("standin", FIXTURES .. "standin/")
    clientMod.SITES = { api = {}, cpu = {}, alloc = {}, unknown = {}, errors = {}, handlers = {}, kept = {}, requests = {} }
    c:pon("standin")
    collectgarbage()
    c:keptCallbacks()
    local closure, standIn = 0, 0
    for kk, b in pairs(clientMod.SITES.keptBytes or {}) do
        if kk:find("ONMOUSEOVER", 1, true) then closure = b end
        if kk:find("ONCLICK", 1, true) then standIn = b end
    end
    clientMod.SITES = nil
    check("a kept closure over a big table reaches its rows", closure > 30000, ("%d bytes"):format(closure))
    check("a stand-in let go reaches next to nothing", standIn > 0 and standIn < 400, ("%d bytes"):format(standIn))
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
