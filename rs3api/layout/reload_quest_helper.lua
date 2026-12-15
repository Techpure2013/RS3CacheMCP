
-- Quest Helper reloaded on client.lua, Quests journal open.
-- From a Quest Helper checkout with no temp code: lua <this> [reloads] [client] [detail]
--   client: Destroy drops callbacks, detail: Quest Helper destroys its detail scroll

package.path = "./?.lua;" .. package.path
local LAYOUT = "C:/Users/Techp/Desktop/rs3cache/rs3api/layout/"
local PRETTYUI = "C:/ProgramData/Jagex/RuneScape-BETA/dev_plugins/prettyui/"
local clientMod = dofile(LAYOUT .. "client.lua")
local fakeGame = require("tests/fake/game")

local RELOADS = tonumber(arg[1]) or 5
local fixes = {}
for i = 2, #arg do fixes[arg[i]] = true end

local game = fakeGame.new()
local globals = {}
for _, name in ipairs(game.GLOBALS) do
  if name ~= "ui" and name ~= "utils" and name ~= "prettyui" then globals[name] = game[name] end
end
globals.log = function() end

local c = clientMod.new({ game = globals, dropOnDestroy = fixes.client })
local area = game.id.Component.TOPLEVEL_V2__GAME_AREA & 0xFFFF
local content = game.id.Component.TOPLEVEL_V2__QUESTLIST_WINDOW_CONTENT & 0xFFFF
local full = { w = 1920, h = 1057 }
c:openInterface(1477, {
  boxes = { [62] = full, [895] = full, [area] = full, [content] = { x = 700, y = 200, w = 480, h = 560 } },
  shown = { [62] = true, [895] = true, [area] = true, [content] = true },
  onScreen = { [62] = true, [895] = true, [area] = true, [content] = true },
})
c:openInterface(190, { host = c.statics[1477][content] })

c:plugin("prettyui", PRETTYUI)
c:plugin("quest-helper", "./", { prettyui = "prettyui" })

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
  if fixes.detail then detailFix() end
  game.tick(3)
end

game.setGameState("GAME")
load()
for _ = 1, RELOADS do
  c:poff("quest-helper")
  load()
end

local loads = c:copies("quest-helper")
local kept = c:keptCallbacks()
local keptText = {}
for who, n in pairs(kept) do keptText[#keptText + 1] = who .. " " .. n end
table.sort(keptText)
print(("fixes: %s"):format(next(fixes) and table.concat((function()
  local t = {}
  for k in pairs(fixes) do t[#t + 1] = k end
  table.sort(t)
  return t
end)(), "+") or "none"))
print(("old copies kept: %d of %d   Lua heap: %.0f KB   kept callbacks: %s"):format(#loads - 1, RELOADS,
  c:luaKB(), table.concat(keptText, ", ")))
for _, e in ipairs(c.errors) do print("error: " .. e) end
local unknown = {}
for what, n in pairs(c.unknowns) do unknown[#unknown + 1] = ("%s x%d"):format(what, n) end
table.sort(unknown)
for _, u in ipairs(unknown) do print("unknown: " .. u) end
