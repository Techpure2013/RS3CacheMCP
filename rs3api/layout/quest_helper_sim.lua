-- Quest Helper on client.lua with the Quests journal open.
-- Lua 5.4, from a Quest Helper checkout with no temp code:
--   lua54 <this> reload [n] [client] [detail] [windows]
--   lua54 <this> profile [seconds] [lines] [windows]
--   lua54 <this> play [rounds]   (PLAY_QUESTS=n quests a round)
--   lua54 <this> click [search]
-- client: Destroy drops callbacks. detail: Quest Helper destroys its detail scroll.
-- windows: Quest Helper's windows open, as saved.

package.path = "./?.lua;" .. package.path
local LAYOUT = "C:/Users/Techp/Desktop/rs3cache/rs3api/layout/"
local PRETTYUI = os.getenv("RS3_PRETTYUI") or "C:/ProgramData/Jagex/RuneScape-BETA/dev_plugins/prettyui/"
local clientMod = dofile(LAYOUT .. "client.lua")
local fakeGame = require("tests/fake/game")

local mode = arg[1] or "reload"
local count = tonumber(arg[2]) or 5
local flags = {}
for i = 3, #arg do
    flags[arg[i]] = true
end
if mode == "play" or mode == "click" then
    flags.windows = true
end

-- CoordFine:ToCoordGrid is in the typings, not in Quest Helper's fake
local core = require("tests/fake/game/core")
local object, gameRef = core.object, nil
core.object = function(kind, fields, optional)
    if kind == "CoordFine" and fields.ToCoordGrid == nil then
        fields.ToCoordGrid = function(self) return gameRef.CoordGrid.new(self) end
    end
    return object(kind, fields, optional)
end

local game = fakeGame.new()
gameRef = game
-- a returning player: windows open, first-run choice made
if flags.windows then
    game.saved["ui-visible"] = { main = true, detail = true }
    game.saved["quest-helper-settings-v1"] = { assistanceChosen = true }
end
local globals = {}
for _, name in ipairs(game.GLOBALS) do
    if name ~= "ui" and name ~= "utils" and name ~= "prettyui" then
        globals[name] = game[name]
    end
end
globals.log = function() end

local c = clientMod.new({ game = globals, dropOnDestroy = flags.client, lines = flags.lines })
c:_unknown("CoordFine:ToCoordGrid added to Quest Helper's fake game")
-- newer prettyui sprites missing from Quest Helper's vocab
local sprites = game.id.Sprite
local strict = getmetatable(sprites)
setmetatable(sprites, {
    __index = function(t, k)
        local ok, v = pcall(strict.__index, t, k)
        if ok then return v end
        c:_unknown("sprite not in Quest Helper's vocab: " .. tostring(k))
        rawset(t, k, 0)
        return 0
    end,
})
local area = game.id.Component.TOPLEVEL_V2__GAME_AREA & 0xFFFF
local content = game.id.Component.TOPLEVEL_V2__QUESTLIST_WINDOW_CONTENT & 0xFFFF
local full = { w = 1920, h = 1057 }
c:openInterface(1477, {
    boxes = { [62] = full, [895] = full, [area] = full, [content] = { x = 1400, y = 200, w = 480, h = 560 } },
    shown = { [62] = true, [895] = true, [area] = true, [content] = true },
    onScreen = { [62] = true, [895] = true, [area] = true, [content] = true },
})
c:openInterface(190, { host = c.statics[1477][content] })
-- journal rows the clientscript builds; shape from Quest Helper's filter
local QUESTS = game.id.Component.QUESTLIST_V4__QUESTS & 0xFFFF
local titles = dofile("C:/Users/Techp/Desktop/rs3cache/data/client/quests/titles.lua")
for i, title in ipairs(titles) do
    c:addGameDynamic(c.statics[190][QUESTS], "Text", 0, i - 1, { content = title, y = (i - 1) * 15, h = 15, wp = 1 })
end
c:_unknown("journal rows: order and colour tags guessed")
c:plugin("prettyui", PRETTYUI)
c:plugin("quest-helper", "./", { prettyui = "prettyui" })

-- logic ticks with input, a server tick every 30
local function logic(n)
    for _ = 1, n do
        game.logicTick = game.logicTick + 1
        game.fire("Logic", { logicTick = game.logicTick })
        c.input.tick()
        if game.logicTick % game.LOGIC_PER_SERVER_TICK == 0 then
            game.fire("ServerLogic", {})
        end
    end
end

-- Quest Helper's detail scroll, destroyed on shutdown
local function detailFix()
    local env = c.plugins["quest-helper"].env
    local UI, Detail = env.require("src/ui/main"), env.require("src/ui/detail")
    local destroy = UI.destroy
    UI.destroy = function(self, ...)
        if Detail.scroll then
            Detail.scroll:Destroy()
            Detail.scroll = nil
        end
        return destroy(self, ...)
    end
end

local function load()
    c:pon("quest-helper")
    if flags.detail then
        detailFix()
    end
    logic(90)
end

local function report()
    for _, e in ipairs(c.errors) do
        print("error: " .. e)
    end
    local unknown = {}
    for what, n in pairs(c.unknowns) do
        unknown[#unknown + 1] = ("%s x%d"):format(what, n)
    end
    table.sort(unknown)
    for _, u in ipairs(unknown) do
        print("unknown: " .. u)
    end
end

local function keptText()
    local out = {}
    for who, n in pairs(c:keptCallbacks()) do
        out[#out + 1] = who .. " " .. n
    end
    table.sort(out)
    return table.concat(out, ", ")
end


-- a press and release where the mouse is
local function click(x, y)
    c.input.move(x, y)
    logic(1)
    c.input.down()
    logic(1)
    c.input.up()
    logic(1)
end

local function walkShown(visit)
    local function walk(k)
        for _, ch in ipairs(k._children) do
            if not (ch._props.hidden or ch._destroyed) then
                visit(ch)
                walk(ch)
            end
        end
    end
    walk(c.screen)
end

-- the overview's back arrow, left of its twin
local backIds = { [game.id.Sprite.AIF_PAGINATION_BUTTONS_3] = true, [game.id.Sprite.AIF_PAGINATION_BUTTONS_4] = true }
local function back()
    local best
    walkShown(function(ch)
        if backIds[ch._props.spriteID] and ch._hooks[ui.Hook.ONCLICK] then
            if best == nil or c.fake.Comp.box(ch).x < c.fake.Comp.box(best).x then
                best = ch
            end
        end
    end)
    return best
end

-- clickable row texts the mouse reaches, top first
local function rows()
    local found, reached = {}, {}
    walkShown(function(ch)
        local content = ch._props.content
        local clickable = ch._hooks[ui.Hook.ONCLICK] or ch._parent._hooks[ui.Hook.ONCLICK]
        if ch._kind == "Text" and type(content) == "string" and content ~= "" and clickable then
            found[#found + 1] = ch
        end
    end)
    for _, t in ipairs(found) do
        local x, y = c:centre(t)
        for _, k in ipairs(c.input.under(x, y)) do
            if k == t._parent or k == t then
                reached[#reached + 1] = { text = t._props.content, x = x, y = y }
                break
            end
        end
    end
    table.sort(reached, function(a, b) return a.y < b.y end)
    return reached
end

local function slowest(n)
    local rows = c:profileReport(1)
    table.sort(rows, function(a, b) return a.msMost > b.msMost end)
    for i = 1, math.min(n, #rows) do
        local r = rows[i]
        print(("    %-14s %-52s %8.1f ms %6d widths %9d chars, in game ~%.0f ms"):format(r.plugin, r.key:sub(1, 52),
            r.msMost, r.widthsMost, r.charsMost, r.gameMsMost))
    end
end

game.setGameState("GAME")

-- a call's own Lua ms, running total
local function callMs(key)
    local s = (c.profile["quest-helper"] or {})[key]
    return s and s.ms or 0
end

-- every call's own Lua ms, both plugins
local function allMs()
    local total = 0
    for _, name in ipairs({ "quest-helper", "prettyui" }) do
        for _, s in pairs(c.profile[name] or {}) do
            total = total + s.ms
        end
    end
    return total
end

if mode == "reload" then
    load()
    for i = 1, count do
        local down, up, built, all = callMs("shutdown"), callMs("load"), c.built, allMs()
        c:poff("quest-helper")
        load()
        print(("reload %2d: shutdown %5.1f ms, load %5.1f ms, all calls %6.1f ms, %d components built"):format(i,
            callMs("shutdown") - down, callMs("load") - up, allMs() - all, c.built - built))
    end
    local loads = c:copies("quest-helper")
    print(("old copies kept: %d of %d   Lua heap: %.0f KB   kept callbacks: %s"):format(#loads - 1, count, c:luaKB(),
        keptText()))
    report()
elseif mode == "holders" then
    -- chains holding the old copy
    local holders = dofile(LAYOUT .. "holders.lua")
    load()
    -- picked: a quest open first
    if flags.picked then
        local row = rows()[1]
        click(row.x, row.y)
        logic(10)
        print(("picked %q"):format(row.text))
    end
    c:poff("quest-helper")
    load()
    collectgarbage()
    collectgarbage()
    local p, targets = c.plugins["quest-helper"], {}
    for env in pairs(p.copies) do
        if env ~= p.env then targets[env] = true end
    end
    local function where(f)
        local src = debug.getinfo(f, "S")
        return src.source:sub(1, 3) == "@./" and "QH" or src.source:find("prettyui", 1, true) and "prettyui" or "model",
            src.short_src:match("[^/\\]+$") .. ":" .. src.linedefined
    end
    local function describe(obj)
        if type(obj) == "function" then
            local who, at = where(obj)
            return ("%s fn %s"):format(who, at)
        elseif type(obj) == "table" and c.byEnv[obj] then
            return "ENV " .. c.byEnv[obj].name
        elseif type(obj) == "table" and rawget(obj, "_kind") then
            return "component " .. tostring(rawget(obj, "_kind")) .. (rawget(obj, "_destroyed") and " (destroyed)" or "")
        end
        return type(obj)
    end
    local roots = { { debug.getregistry(), "registry" }, { c, "client" }, { game, "game" } }
    local owned = function(obj) return type(obj) == "function" and where(obj) == "QH" end
    local paths = holders.all(roots, targets, owned, tonumber(arg[2]) or 20)
    print(("old copies: %d, holder paths: %d"):format(#(c:copies("quest-helper")) - 1, #paths))
    for i, path in ipairs(paths) do
        local steps = {}
        for _, s in ipairs(path) do
            steps[#steps + 1] = s.how .. " > " .. describe(s.obj)
        end
        print(("%2d. %s"):format(i, table.concat(steps, " | ")))
    end
elseif mode == "profile" then
    load()
    logic(150)
    c:resetProfile()
    c.modelMs = 0
    logic(count * 50)
    local totals = {}
    for _, r in ipairs(c:profileReport(count)) do
        totals[r.plugin] = (totals[r.plugin] or 0) + r.kbPerSecond
    end
    for plugin, kb in pairs(totals) do
        print(("%-14s %7.1f KB/s"):format(plugin, kb))
    end
    print(("%-14s %-58s %8s %7s %7s %7s %8s"):format("plugin", "call", "KB/s", "calls/s", "ms avg", "ms most", "game ms"))
    for i, r in ipairs(c:profileReport(count)) do
        if i > 14 then
            break
        end
        print(("%-14s %-58s %8.1f %7.1f %7.2f %7.2f %8.2f"):format(r.plugin, r.key:sub(1, 58), r.kbPerSecond,
            r.calls / count, r.msAverage, r.msMost, r.gameMsAverage))
    end
    if flags.lines then
        print("lines, KB over the run:")
        for _, r in ipairs(c:lineReport(15)) do
            print(("  %-46s %8.1f"):format(r.at, r.kb))
        end
    end
    print(("the model's own time, not counted: %.0f ms"):format(c.modelMs))
    report()
elseif mode == "play" then
    load()
    local PER_ROUND = tonumber(os.getenv("PLAY_QUESTS") or "") or 6
    local function round()
        local opened = 0
        for i = 1, PER_ROUND do
            local row = rows()[i]
            if row == nil then
                break
            end
            click(row.x, row.y)
            logic(60)
            opened = opened + 1
            local b = back()
            if b ~= nil then
                click(c:centre(b))
                logic(30)
            end
        end
        return opened
    end
    print(("%-6s %7s %12s %16s"):format("round", "opened", "Lua heap KB", "kept callbacks"))
    for r = 1, count do
        local opened = round()
        collectgarbage()
        collectgarbage()
        print(("%-6d %7d %12.0f %16s"):format(r, opened, collectgarbage("count"), keptText()))
        print("  slowest calls so far, the plugin's own Lua:")
        slowest(5)
        io.stdout:flush()
    end
    report()
elseif mode == "click" then
    -- type into the list's search, then click the first match
    local search = arg[2] or "MOURNING"
    load()
    local field
    walkShown(function(ch)
        if field == nil and ch._kind == "InputField" then
            field = ch
        end
    end)
    click(c:centre(field))
    for ch in search:gmatch(".") do
        c.input.key(0, ch:byte())
    end
    logic(5)
    local row = rows()[1]
    print(("search %q, first row %s"):format(search, row and ("%q"):format(row.text) or "none"))
    if row ~= nil then
        c:resetProfile()
        local builtBefore = c.built
        click(row.x, row.y)
        logic(5)
        print(("  components built: %d"):format(c.built - builtBefore))
        print("  the click's calls, the plugin's own Lua:")
        slowest(4)
    end
    report()
end
