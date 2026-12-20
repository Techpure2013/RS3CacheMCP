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
    ok, err = pcall(bare.Unsubscribe, bare, hook, "missing")
    check("keyed Unsubscribe with no hooks throws (api-check run 4)",
        not ok and tostring(err):find("doesn't have any active hooks", 1, true) ~= nil, tostring(err))
    local hooked = c.ui.Layer.new(c.screen)
    hooked:Subscribe(c.ui.Hook.ONCLICK, function() end)
    ok, err = pcall(hooked.UnsubscribeAll, hooked, c.ui.Hook.ONBUTTONPRESSED)
    check("UnsubscribeAll names the kind with other hooks (Quest Helper log)", not ok and tostring(err):find("doesn't have any active hook of type ONBUTTONPRESSED", 1, true) ~= nil, tostring(err))
    ok, err = pcall(hooked.Unsubscribe, hooked, c.ui.Hook.ONMOUSEOVER)
    check("keyless Unsubscribe names the kind with other hooks (gc-probe T9b)", not ok and tostring(err):find("doesn't have any active hook of type ONMOUSEOVER", 1, true) ~= nil, tostring(err))
end

-- lists and combos, run 8
do
    local c = newClient()
    local u = c.ui
    local list = u.List.new(c.screen)
    check("a list takes a repeated id (run 8)", list:Add("a", 1) and list:Add("b", 1) and #list.entries == 2)
    local combo = u.ComboField.new(c.screen)
    check("a combo refuses a repeated id (run 8)", combo:Add("a", 1) == true and combo:Add("b", 1) == false)
    check("a combo picks nothing as made (run 8)", combo.selectedID == -1 and combo.hasSelection == false)
    list:SetEntries({ "a", "b", "c" })
    local ids = {}
    for i, e in ipairs(list.entries) do ids[i] = e.id end
    check("plain labels number from 0 (run 8)", table.concat(ids, " ") == "0 1 2")
    check("entries is a new table each read (run 8)", not rawequal(list.entries, list.entries))
    check("maxSelected is 1 as made (run 8)", list.maxSelected == 1)

    local heard = {}
    list:Subscribe(u.Hook.ONSELECTIONCHANGED, "a", function() heard[#heard + 1] = "a" end)
    list:SetEntrySelected(1, true, true)
    local during = #heard
    c.input.tick()
    check("selection events come a frame late, twice (run 8)", during == 0 and #heard == 2, during .. " " .. #heard)
    heard = {}
    list:SetEntrySelected(2, false, false)
    c.input.tick()
    check("no events unless asked (run 8)", #heard == 0)

    combo:Add("c", 2)
    combo:Add("d", 3)
    check("Select gives nothing back (run 8)", combo:Select(2) == nil and combo.selectedID == 2)
    combo:Remove(2)
    check("the selection moves when its entry goes (run 8)", combo.selectedID == 1, tostring(combo.selectedID))
    combo:Clear()
    check("a cleared combo reads -1 (run 8)", combo.selectedID == -1)
    local carousel = u.Carousel.new(c.screen)
    carousel:Add(1, "a")
    check("a carousel picks its first (run 8)", carousel.selectedID == 1)
    carousel:Clear()
    check("a cleared carousel reads 0 (run 8)", carousel.selectedID == 0)

    local radio = u.RadioGroup.new(c.screen)
    check("RadioGroup:SetEntries is absent (run 8)", radio.SetEntries == nil)
    clientMod.CRASHES = nil
    c:frameCheck()
    check("an empty radio group drawn is a crash (run 7)", clientMod.CRASHES ~= nil and #clientMod.CRASHES.order == 1)
    clientMod.CRASHES = nil
    local filled = u.RadioGroup.new(c.screen)
    filled:Add(1, "a")
    radio:Destroy()
    c:frameCheck()
    check("a filled one is not", clientMod.CRASHES == nil)
end

-- text boxes, checks and buttons, run 9
do
    local c = newClient()
    local u = c.ui
    local f = u.InputField.new(c.screen)
    f.content = "abc"
    check("content before Setup is dropped (run 9)", f.content == "" and f.maxLength == 0)
    f:Setup(u.TextContentVisibilityMode.VISIBLE, u.InputFieldFilterMode.NONE, 5)
    f.content = "abcdefgh"
    check("content is cut to maxLength (run 9)", f.content == "abcde")
    check("text.content is not the content (run 9)", f.text.content == "")
    check("filterMode is read-only (run 9)", not pcall(function() f.filterMode = 1 end))
    check("content takes no number (run 9)", not pcall(function() f.content = 5 end))
    local heard = {}
    f:Subscribe(u.Hook.ONCONTENTCHANGED, function(_, a, b) heard[#heard + 1] = a .. " " .. b end)
    f.content = "abcde"
    local during = #heard
    c.input.tick()
    check("a content write is heard late, unchanged too (run 9)", during == 0 and heard[1] == "0 abcde")
    local n = u.InputField.new(c.screen)
    n:Setup(u.TextContentVisibilityMode.VISIBLE, u.InputFieldFilterMode.NUMERIC, 0)
    n.content = "12a"
    check("NUMERIC keeps the digits; 0 reads 255 (run 9)", n.content == "12" and n.contentQuantity == 12
        and n.maxLength == 255)

    local b = u.Button.new(c.screen)
    b.isToggled = true
    check("isToggled needs canToggle (run 9)", b.isToggled == false)
    b.canToggle = true
    b.isToggled = true
    check("with it, it holds (run 9)", b.isToggled == true)
    b.text.content = "abc"
    check("a button's label is its text (run 9)", b.label == "abc" and b.mode == 1 and b.associatedObjectID == -1)
    local k = u.Check.new(c.screen)
    k.buttonSize = 300
    check("buttonSize keeps a byte (run 9)", k.buttonSize == 44 and k.value == false and k.alignment == -1)
    check("value takes no string (run 9)", not pcall(function() k.value = "yes" end))

    local l = u.Layer.new(c.screen)
    l:SetPos(2147483648, 1e12)
    l:SetSize(-2147483649, 1.6)
    check("SetPos and SetSize wrap at 32 bits (run 10)", l.position.x == -2147483648
        and l.position.y == -727379968 and l.size.width == 2147483647 and l.size.height == 2)
end

-- MoveToFront after Destroy, run 4
do
    local c = newClient()
    local part = c.ui.Layer.new(c.screen)
    part:Destroy()
    clientMod.CRASHES = nil
    local ok = pcall(part.MoveToFront, part)
    check("MoveToFront after Destroy is a crash (api-check run 4)", not ok and clientMod.CRASHES and #clientMod.CRASHES.order == 1)
    clientMod.CRASHES = nil
    local live = c.ui.Layer.new(c.screen)
    check("MoveToFront on a live part is fine", pcall(live.MoveToFront, live))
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

-- ids left out: api-check run 2, 12-17
do
    local c = newClient()
    local host = c.ui.Interfaces:GetComponent(96796734)
    local a, b, d = c.ui.Layer.new(host), c.ui.Layer.new(host), c.ui.Layer.new(host)
    local had = b.dynamicID
    b:Destroy()
    b = c.ui.Layer.new(host)
    check("three made get 0, 1, 2", a.dynamicID == 0 and had == 1 and d.dynamicID == 2,
        ("%d %d %d"):format(a.dynamicID, had, d.dynamicID))
    check("a freed id is taken again", b.dynamicID == 1, tostring(b.dynamicID))
    local child = c.ui.Layer.new(a)
    check("a child of 0 gets 3", child.dynamicID == 3, tostring(child.dynamicID))
    local boxed = c.ui.Layer.new(host, 7, 4)
    local inner = c.ui.Layer.new(boxed)
    check("a child takes its parent's category", inner.categoryID == 7 and inner.dynamicID == 5,
        ("%d:%d"):format(inner.categoryID, inner.dynamicID))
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

-- one screen holds 4096 parts (a player's log, 12-16)
do
    local c = newClient()
    c:plugin("parts", FIXTURES .. "parts/")
    local parts = c:pon("parts")
    local some, many = {}, {}
    for i = 1, 5000 do many[i] = i end
    for i = 1, 100 do some[i] = i end
    parts.draw(some)
    local host = next(c.parts)
    local count = c.parts[host]
    check("parts are counted by the line that makes them", count.live == 101 and count.byLine["main.lua:6"] == 100,
        ("%d live"):format(count.live))
    parts.clear()
    check("DeleteAll gives its parts back", count.live == 1, ("%d live"):format(count.live))
    local ok, err = pcall(parts.draw, many)
    check("part 4097 is refused in the client's words",
        not ok and tostring(err):find("Failed to create Text (category=0 ID=4096) - invalid dynamic ID", 1, true) ~= nil,
        tostring(err))
    parts.drop()
    check("Destroy gives the children's back", count.live == 0 and count.peak == 4096, ("%d live"):format(count.live))
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
