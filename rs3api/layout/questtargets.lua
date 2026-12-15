-- Every quest class's step targets, as JSON
--
-- Run from a Quest Helper checkout:
--   lua54 <this> out.json
-- Loads each class the way tests/quests_test.lua does, then walks what it built for loc and npc
-- steps (ids, text, coord) and the vars its requirements read.

package.path = "./?.lua;" .. package.path
local LAYOUT = "C:/Users/Techp/Desktop/rs3cache/rs3api/layout/"
local jsonout = dofile(LAYOUT .. "jsonout.lua")
local Context = require("tests/harness/context")
local harness = require("tests/harness")

local SETUP = { "setupZones", "setupRequirements", "setupConditions", "setupConfig", "setupSteps" }

-- grid coord as plain numbers
local function coordOf(c)
    if type(c) ~= "table" then return nil end
    local ok, x, z, level = pcall(function() return c.x, c.z, c.level end)
    if ok and math.type(x) == "integer" and math.type(z) == "integer" then
        return { x = x, z = z, level = level or 0 }
    end
end

local function sortedIds(list)
    local out = {}
    for _, v in pairs(list) do
        if math.type(v) == "integer" then out[#out + 1] = v end
    end
    table.sort(out)
    return out
end

-- step kind and its ids
local function stepOf(t)
    if type(rawget(t, "locIdMap")) == "table" then
        local ids = {}
        for k in pairs(t.locIdMap) do ids[#ids + 1] = k end
        return "loc", sortedIds(ids)
    end
    if type(rawget(t, "npcIds")) == "table" then return "npc", sortedIds(t.npcIds) end
end

local function walk(q)
    local steps, vars, seen = {}, {}, {}
    local function visit(t, depth)
        if type(t) ~= "table" or seen[t] or depth > 40 then return end
        seen[t] = true
        local kind, ids = stepOf(t)
        if kind and #ids > 0 then
            local text = type(t.text) == "table" and t.text[1] or t.text
            steps[#steps + 1] = { kind = kind, ids = ids, text = type(text) == "string" and text or nil,
                coord = coordOf(rawget(t, "coord")) }
        end
        if type(rawget(t, "configName")) == "string" and rawget(t, "wanted") ~= nil then
            vars[t.configName] = true
        end
        for k, v in pairs(t) do
            if type(v) == "table" and k ~= "helper" then visit(v, depth + 1) end
        end
    end
    visit(q, 0)
    local names = {}
    for name in pairs(vars) do names[#names + 1] = name end
    table.sort(names)
    return steps, names
end

-- config names the roster gives
local rosterConfig = {}
for _, e in ipairs(harness:roster()) do rosterConfig[e.path] = e.configName end

local out, failed = {}, {}
for _, quest in ipairs(harness:quests()) do
    local t = Context.new()
    local ok, err = pcall(function()
        local q = t:quest(quest.path)
        if type(q) ~= "table" then return end
        for _, method in ipairs(SETUP) do
            if q[method] then t:step(method, q[method], q) end
        end
        if q.loadSteps then t:step("loadSteps", q.loadSteps, q) end
        local steps, vars = walk(q)
        out[#out + 1] = { path = quest.path, config = q.questConfigName or rosterConfig[quest.path], name = q.name,
            steps = steps, vars = vars }
    end)
    if not ok then failed[#failed + 1] = { path = quest.path, error = tostring(err) } end
end

local file = assert(io.open(arg[1] or "questtargets.json", "w"))
file:write(jsonout.encode({ quests = out, failed = failed }))
file:close()
print(string.format("%d classes, %d failed to load", #out, #failed))
