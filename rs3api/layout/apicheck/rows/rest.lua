-- Run 28 rows: what non-UI calls still lacked

local ways = require("ways")

local rest = {}

local out = ways.outcome
local KEY = "apicheck:28:"
local ROOF = "apicheck:28roof"
local LONG = "The quick brown fox jumps over the lazy dog, then naps by the river until the sun goes down"
local written, roofs, sounds = {}, {}, {}

-- keys, roofs and sounds this file made
function rest.clear()
    for k in pairs(written) do
        PersistentDB:Delete(k)
        written[k] = nil
    end
    for name in pairs(roofs) do
        World.RemoveRoof.Remove(name)
        roofs[name] = nil
    end
    for i = #sounds, 1, -1 do
        audio.Stop(sounds[i])
        sounds[i] = nil
    end
end

local function key(name)
    local k = KEY .. name
    written[k] = true
    return k
end

local function v3(x, y, z) return Vector3.new(x, y, z) end
local function here() return Player.GetEntity().coordGrid end
local function font() return config.Font.FromID(id.Font.MUSEO_SANS_13PT_REGULAR) end

--
-- step makers
--

-- n calls of one function
local function calls(fn)
    return function()
        return function(n)
            for i = 1, n do fn(i) end
        end
    end
end

-- the client each change, or once into Lua
local function cached(what, apis, setup, read)
    return { what = what, ways = {
        { "asked of the client each change", apis, function()
            local s = setup()
            return function(n) read(s, n) end
        end },
        { "asked once, kept in Lua", apis, function()
            local kept = read(setup(), 1)
            return function() local _ = kept end
        end },
    } }
end

-- a client call against plain Lua
local function versus(what, apis, client, lua)
    return { what = what, ways = {
        { "the client's call", apis, client },
        { "plain Lua", apis, lua },
    } }
end

--
-- player, keys, world, camera
--

local state = {
    { api = "Player.IsAvailable", run = 28,
        ways = {
            cached("the player's state read", "Player.IsAvailable, Player.GetCombatLevel, Player.GetRunEnergy, "
                .. "Player.GetWeight, Player.GetTrackingID", function() end, function()
                return { Player.IsAvailable(), Player.GetCombatLevel(), Player.GetRunEnergy(), Player.GetWeight(),
                    Player.GetTrackingID() }
            end),
            cached("the keys and menu read", "Keyboard.IsAvailable, Keyboard.IsBlocked, Keyboard.IsAltDown, "
                .. "Keyboard.IsControlDown, Keyboard.IsMetaDown, Mouse.IsAvailable, MiniMenu.IsOpen", function() end, function()
                return { Keyboard.IsAvailable(), Keyboard.IsBlocked(), Keyboard.IsAltDown(), Keyboard.IsControlDown(),
                    Keyboard.IsMetaDown(), Mouse.IsAvailable(), MiniMenu.IsOpen() }
            end),
            cached("the world and camera read", "World.IsAvailable, World.IsRegion, World.IsMembers, World.GetPing, "
                .. "World.GetRebootTimer, World.GetMapSquareBounds, World.GetRegionSourceForCoordGrid, Camera.IsAvailable, "
                .. "Camera.GetPosition, Camera.GetFocusPosition, Plugin.HasPermission", here, function(c)
                return { World.IsAvailable(), World.IsRegion(), World.IsMembers(), World.GetPing(), World.GetRebootTimer(),
                    World.GetMapSquareBounds(), World.GetRegionSourceForCoordGrid(c), Camera.IsAvailable(),
                    Camera.GetPosition(), Camera.GetFocusPosition(), Plugin.HasPermission(PluginPermissions.httpAccess) }
            end),
        },
    },
    { api = "MiniMenu.IsOpen", run = 28,
        refuse = { { "an extra argument", function() return out(function() return MiniMenu.IsOpen("x") end) end } },
        limit = calls(function() return MiniMenu.IsOpen() end),
    },
    { api = "World.RemoveRoof.Add", run = 28,
        ways = { { what = "my tile's roof off and back on", ways = {
            { "Add and Remove under one name", "World.RemoveRoof.Add, World.RemoveRoof.Remove", function()
                local c = here()
                roofs[ROOF] = true
                return function()
                    World.RemoveRoof.Add(ROOF, c)
                    World.RemoveRoof.Remove(ROOF)
                end
            end },
            { "a new name each change, the last removed", "World.RemoveRoof.Add, World.RemoveRoof.Remove", function()
                local c, last = here(), nil
                return function(n)
                    local name = ROOF .. n % 2
                    roofs[name] = true
                    World.RemoveRoof.Add(name, c)
                    if last then World.RemoveRoof.Remove(last) end
                    last = name
                end
            end },
        } } },
    },
}

--
-- config params, db rows, enums, fonts, achievements
--

-- config, its param, as in run 21
local PARAMS = {
    { "Loc", function() return config.Loc.FromID(138056) end, "CONSTRUCTION_HOUSE_FURNITURE_DBROW" },
    { "NPC", function() return config.NPC.BURTHORPE_MAN3 end, "COMBATV2_NPC_ARMOUR" },
    { "Quest", function() return config.Quest.ELEMENTAL_WORKSHOP_II end, "QUEST_RELEASE_YEAR" },
    { "Seq", function() return config.Seq.ARDRAGON_DRAGON_BASIC_ICE_ATTACK end, "COMBATV2_ATTACK_SPOTANIM" },
    { "Struct", function() return config.Struct.BOSS_INSTANCE_STALKER_BOSS end, "BOSS_INSTANCE_BOSS_NAME" },
    { "MapElement", function() return config.MapElement.DINO_GAME_ICON_1 end, "MEP_TOOLTIP" },
}

local function paramApis()
    local list = {}
    for _, p in ipairs(PARAMS) do
        list[#list + 1] = p[1] .. "#HasParam"
        list[#list + 1] = p[1] .. "#GetParamValue"
    end
    return table.concat(list, ", ")
end

local function cheevo() return config.Achievement.CHEEVO_ALL_QUESTS end
local function row() return config.DBRow.INVENT_PERK_LOOTING end
local function tbl() return config.DBTable.INVENT_PERK_TABLE end
local function enum() return config.Enum.ORDINAL_ENGLISH end

local data = {
    { api = "Loc#GetParamValue", run = 28,
        ways = { cached("six configs, HasParam then GetParamValue", paramApis(), function()
            local held = {}
            for i, p in ipairs(PARAMS) do held[i] = { p[2](), config.Param[p[3]] } end
            return held
        end, function(held)
            local got = {}
            for i, h in ipairs(held) do
                if h[1]:HasParam(h[2]) then got[i] = h[1]:GetParamValue(h[2]) end
            end
            return got
        end) },
    },
    { api = "DBRow#GetColumnValueCount", run = 28,
        answer = { { "INVENT_PERK_LOOTING columns 1, 2, 9: counts and types", function()
            local r, got = row(), {}
            for _, col in ipairs({ 1, 2, 9 }) do
                got[#got + 1] = ("%d: %s %s"):format(col, out(function() return r:GetColumnValueCount(col) end),
                    out(function() return r:GetColumnValueTypes(col) end))
            end
            return table.concat(got, "; ")
        end } },
        refuse = { { "column 0 and 99", function()
            return ("%s; %s"):format(out(function() return row():GetColumnValueCount(0) end),
                out(function() return row():GetColumnValueTypes(99) end))
        end } },
        limit = calls(function() row():GetColumnValueCount(2) end),
        ways = { cached("a db row's column 2 read", "DBRow#GetColumnValues, DBRow#GetColumnValueCount, "
            .. "DBRow#GetColumnValueTypes", row, function(r)
            return { r:GetColumnValues(2), r:GetColumnValueCount(2), r:GetColumnValueTypes(2) }
        end) },
    },
    { api = "DBRow#GetColumnValueTypes", run = 28,
        limit = calls(function() row():GetColumnValueTypes(2) end),
    },
    { api = "DBTable#GetColumnValueCount", run = 28,
        answer = { { "INVENT_PERK_TABLE columns 1, 2, 9: count, types, has defaults, defaults", function()
            local d, got = tbl(), {}
            for _, col in ipairs({ 1, 2, 9 }) do
                got[#got + 1] = ("%d: %s %s %s %s"):format(col, out(function() return d:GetColumnValueCount(col) end),
                    out(function() return d:GetColumnValueTypes(col) end), out(function() return d:GetColumnHasDefaultValues(col) end),
                    out(function() return d:GetColumnDefaultValues(col) end))
            end
            return table.concat(got, "; ")
        end } },
        refuse = { { "column 99, each call", function()
            local d = tbl()
            return ("%s; %s; %s; %s"):format(out(function() return d:GetColumnValueCount(99) end),
                out(function() return d:GetColumnValueTypes(99) end), out(function() return d:GetColumnHasDefaultValues(99) end),
                out(function() return d:GetColumnDefaultValues(99) end))
        end } },
        limit = calls(function() tbl():GetColumnValueCount(2) end),
        ways = { cached("a db table's column 2 described", "DBTable#GetColumnValueCount, DBTable#GetColumnValueTypes, "
            .. "DBTable#GetColumnHasDefaultValues, DBTable#GetColumnDefaultValues", tbl, function(d)
            return { d:GetColumnValueCount(2), d:GetColumnValueTypes(2), d:GetColumnHasDefaultValues(2), d:GetColumnDefaultValues(2) }
        end) },
    },
    { api = "DBTable#GetColumnValueTypes", run = 28, limit = calls(function() tbl():GetColumnValueTypes(2) end) },
    { api = "DBTable#GetColumnHasDefaultValues", run = 28, limit = calls(function() tbl():GetColumnHasDefaultValues(2) end) },
    { api = "DBTable#GetColumnDefaultValues", run = 28, limit = calls(function() tbl():GetColumnDefaultValues(2) end) },
    { api = "Enum#HasOutputValue", run = 28,
        answer = { { "ORDINAL_ENGLISH: st, th, zz, and the number 1", function()
            local e = enum()
            return ("%s %s %s; 1 %s"):format(tostring(e:HasOutputValue("st")), tostring(e:HasOutputValue("th")),
                tostring(e:HasOutputValue("zz")), out(function() return e:HasOutputValue(1) end))
        end } },
        refuse = { { "nil", function() return out(function() return enum():HasOutputValue(nil) end) end } },
        limit = calls(function() enum():HasOutputValue("st") end),
        ways = { cached("is st an ordinal, and which numbers give it", "Enum#HasOutputValue, Enum#GetInputValues", enum,
            function(e) return { e:HasOutputValue("st"), e:GetInputValues("st") } end) },
    },
    { api = "Enum#GetInputValues", run = 28,
        refuse = { { "an output it lacks, zz", function() return out(function() return enum():GetInputValues("zz") end) end } },
        limit = calls(function() enum():GetInputValues("st") end),
    },
    { api = "Font#GetSplitStringLine", run = 28,
        answer = { { "the long line in 100: lines 1, 2 and 99", function()
            local f = font()
            return ("%q; %q; %s"):format(tostring(f:GetSplitStringLine(LONG, 1, 100)), tostring(f:GetSplitStringLine(LONG, 2, 100)),
                out(function() return f:GetSplitStringLine(LONG, 99, 100) end))
        end } },
        refuse = { { "nil text", function() return out(function() return font():GetSplitStringLine(nil, 1, 100) end) end } },
        limit = calls(function() font():GetSplitStringLine(LONG, 1, 100) end),
        ways = { cached("a wrapped label measured", "Font#GetStringHeightAndLineCount, Font#GetStringLineCount, "
            .. "Font#GetStringWidthMultiline, Font#SplitString, Font#GetSplitStringLine", font, function(f)
            return { f:GetStringHeightAndLineCount(LONG, 100, 0), f:GetStringLineCount(LONG, 100),
                f:GetStringWidthMultiline(LONG, 100), f:SplitString(LONG, 100), f:GetSplitStringLine(LONG, 1, 100) }
        end) },
    },
    { api = "Inv#GetCategoryTotal", run = 28,
        ways = { cached("the backpack's slots and a category total", "Inv#GetCategoryTotal, Inv#GetSlots",
            function() return Inventory.Find(93) end, function(inv) return { inv:GetCategoryTotal(-1), #inv:GetSlots() } end) },
    },
    { api = "Inv#GetSlots", run = 28,
        refuse = { { "an extra argument", function() return out(function() return #Inventory.Find(93):GetSlots(5) end) end } },
    },
    { api = "Achievement#GetSubItemCompletionCountForPrereqGroup", run = 28,
        refuse = { { "group -1 and 99", function()
            local a = cheevo()
            return ("%s; %s"):format(out(function() return a:GetSubItemCompletionCountForPrereqGroup(-1) end),
                out(function() return a:GetSubItemCompletionCountForPrereqGroup(99) end))
        end } },
        limit = calls(function() cheevo():GetSubItemCompletionCountForPrereqGroup(0) end),
        ways = { cached("Quest Cape's groups read", "Achievement#GetPrereqGroupComplete, "
            .. "Achievement#GetSubItemCompletionCountForPrereqGroup, Achievement#GetSubItemCompletionCountForRequirementGroup",
            cheevo, function(a)
                return { a:GetPrereqGroupComplete(0), a:GetSubItemCompletionCountForPrereqGroup(0),
                    a:GetSubItemCompletionCountForRequirementGroup(0) }
            end) },
    },
    { api = "Achievement#GetSubItemCompletionCountForRequirementGroup", run = 28,
        limit = calls(function() cheevo():GetSubItemCompletionCountForRequirementGroup(0) end),
    },
}

--
-- saves
--

local saves = {
    { api = "PersistentDB#Get", run = 28,
        answer = { { "after SetInt, SetString, SetBool and never set: value and type", function()
            local got = {}
            PersistentDB:SetInt(key("gi"), 7)
            PersistentDB:SetString(key("gs"), "s")
            PersistentDB:SetBool(key("gb"), true)
            for _, k in ipairs({ "gi", "gs", "gb", "never" }) do
                local v = PersistentDB:Get(KEY .. k)
                got[#got + 1] = ("%s %s %s"):format(k, tostring(v), type(v))
            end
            return table.concat(got, "; ")
        end } },
        ways = {
            { what = "three saved settings read", ways = {
                { "GetString, GetBool, GetFloat", "PersistentDB#GetString, PersistentDB#GetBool, PersistentDB#GetFloat", function()
                    local s, b, f = key("rs"), key("rb"), key("rf")
                    PersistentDB:SetString(s, "x")
                    PersistentDB:SetBool(b, true)
                    PersistentDB:SetFloat(f, 0.5)
                    return function() return PersistentDB:GetString(s), PersistentDB:GetBool(b), PersistentDB:GetFloat(f) end
                end },
                { "Get for each", "PersistentDB#Get", function()
                    local s, b, f = key("rs"), key("rb"), key("rf")
                    PersistentDB:SetString(s, "x")
                    PersistentDB:SetBool(b, true)
                    PersistentDB:SetFloat(f, 0.5)
                    return function() return PersistentDB:Get(s), PersistentDB:Get(b), PersistentDB:Get(f) end
                end },
            } },
            { what = "a bool and a float saved", ways = {
                { "SetBool and SetFloat", "PersistentDB#SetBool, PersistentDB#SetFloat", function()
                    local b, f = key("wb"), key("wf")
                    return function(n)
                        PersistentDB:SetBool(b, n % 2 == 0)
                        PersistentDB:SetFloat(f, n % 2 * 0.5)
                    end
                end },
                { "Set for both", "PersistentDB#Set", function()
                    local b, f = key("wb"), key("wf")
                    return function(n)
                        PersistentDB:Set(b, n % 2 == 0)
                        PersistentDB:Set(f, n % 2 * 0.5)
                    end
                end },
            } },
            -- Delete is about 29 ms: few changes
            { what = "a saved setting cleared, then written again", ways = {
                { "Delete, then SetInt", "PersistentDB#Delete", function()
                    local k = key("del")
                    return function(n)
                        PersistentDB:Delete(k)
                        PersistentDB:SetInt(k, n)
                    end
                end, most = 4 },
                { "SetString empty instead, then SetInt", "PersistentDB#Delete", function()
                    local k = key("del")
                    return function(n)
                        PersistentDB:SetString(k, "")
                        PersistentDB:SetInt(k, n)
                    end
                end },
            } },
            { what = "how many keys this plugin saved", ways = {
                { "IterateEntries, counted", "PersistentDB#IterateEntries", function()
                    return function()
                        local count = 0
                        PersistentDB:IterateEntries(function() count = count + 1 end)
                        return count
                    end
                end, most = 32 },
                { "a Lua count kept", "PersistentDB#IterateEntries", function()
                    local count = 0
                    PersistentDB:IterateEntries(function() count = count + 1 end)
                    return function() return count end
                end },
            } },
        },
    },
    { api = "PersistentDB#CheckExistsTyped", run = 28,
        answer = { { "SetInt 7: as INT, STRING, FLOAT, BOOL", function()
            local k = key("typed")
            PersistentDB:SetInt(k, 7)
            local got = {}
            for _, t in ipairs({ "INT", "STRING", "FLOAT", "BOOL" }) do
                got[#got + 1] = t .. " " .. out(function() return PersistentDB:CheckExistsTyped(k, PersistentDBType[t]) end)
            end
            return table.concat(got, ", ")
        end } },
        refuse = { { "a type that isn't one, 99", function()
            local k = key("typed")
            PersistentDB:SetInt(k, 7)
            return out(function() return PersistentDB:CheckExistsTyped(k, 99) end)
        end } },
        limit = function()
            local k = key("typed")
            PersistentDB:SetInt(k, 7)
            return function(n)
                for _ = 1, n do PersistentDB:CheckExistsTyped(k, PersistentDBType.INT) end
            end
        end,
        ways = { { what = "is a saved key an int", ways = {
            { "CheckExistsTyped", "PersistentDB#CheckExistsTyped", function()
                local k = key("typed")
                PersistentDB:SetInt(k, 7)
                return function() return PersistentDB:CheckExistsTyped(k, PersistentDBType.INT) end
            end },
            { "GetInt, then nil test", "PersistentDB#CheckExistsTyped", function()
                local k = key("typed")
                PersistentDB:SetInt(k, 7)
                return function() return PersistentDB:GetInt(k) ~= nil end
            end },
        } } },
    },
}

--
-- entities near me: lists, stacks, ops, coords
--

-- the nearest npc, loc and stack, read now
local function near()
    local c = here()
    local npc = NPCList.ByDistance(c, 30)[1]
    local loc = LocList.ByDistance(c, 10, true)[1]
    local stack = ObjStackList.All()[1]
    return {
        c = c,
        npcUid = npc and npc.uid, npcConfig = npc and npc.config, npcID = npc and npc.configID,
        npcParent = npc and (npc.parentConfig or npc.config), npcParentID = npc and npc.parentConfigID, npcName = npc and npc.displayName,
        locConfig = loc and loc.config, locID = loc and loc.configID, locParent = loc and (loc.parentConfig or loc.config),
        locParentID = loc and loc.parentConfigID, locName = loc and loc.config and loc.config.name,
        stackID = stack and stack:GetEntry(1).configID,
    }
end

local function count(list) return list and #list or "nil" end

-- one way per search, same target
local function finder(what, list)
    local job = { what = what, ways = {} }
    for _, w in ipairs(list) do
        job.ways[#job.ways + 1] = { w[1], w[2], function()
            local n = near()
            return function() return w[3](n) end
        end, most = w.most }
    end
    return job
end

local lists = {
    { api = "NPCList.ByConfig", run = 28,
        answer = { { "the nearest npc: ByConfig, ByParentConfig, ByConfigID, ByParentConfigID, ByUID, Filter by each", function()
            local n = near()
            if not n.npcUid then return "no npc within 30" end
            return ("config %s, parent %s, id %s, parent id %s, uid %s; filter config %s, configID %s, uid %s"):format(
                out(function() return count(NPCList.ByConfig(n.npcConfig)) end),
                out(function() return count(NPCList.ByParentConfig(n.npcParent)) end),
                out(function() return count(NPCList.ByConfigID(n.npcID)) end),
                out(function() return count(NPCList.ByParentConfigID(n.npcParentID)) end),
                out(function() return count(NPCList.ByUID(n.npcUid)) end),
                out(function() return count(NPCList.Filter({ config = n.npcConfig })) end),
                out(function() return count(NPCList.Filter({ configID = n.npcID })) end),
                out(function() return count(NPCList.Filter({ uid = n.npcUid })) end))
        end } },
        limit = function()
            local n = near()
            return function(k)
                for _ = 1, k do NPCList.ByConfig(n.npcConfig) end
            end
        end,
        at = { 100 },
        ways = { finder("the nearest npc found again", {
            { "ByUID", "NPCList.ByUID", function(n) return NPCList.ByUID(n.npcUid) end },
            { "ByConfigID", "NPCList.ByConfigID", function(n) return NPCList.ByConfigID(n.npcID) end },
            { "ByParentConfigID", "NPCList.ByParentConfigID", function(n) return NPCList.ByParentConfigID(n.npcParentID) end },
            { "ByConfig", "NPCList.ByConfig", function(n) return NPCList.ByConfig(n.npcConfig) end },
            { "ByParentConfig", "NPCList.ByParentConfig", function(n) return NPCList.ByParentConfig(n.npcParent) end },
            { "Filter by uid", "NPCList.Filter", function(n) return NPCList.Filter({ uid = n.npcUid }) end },
            { "Filter with a func on uid", "NPCList.Filter", function(n)
                return NPCList.Filter({ func = function(e) return e.uid == n.npcUid end })
            end },
        }) },
    },
    { api = "NPCList.ByParentConfig", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do NPCList.ByParentConfig(n.npcParent) end end
    end, at = { 100 } },
    { api = "NPCList.ByUID", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do NPCList.ByUID(n.npcUid) end end
    end, at = { 100 } },
    { api = "NPCList.ByConfigID", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do NPCList.ByConfigID(n.npcID) end end
    end, at = { 100 } },
    { api = "NPCList.ByParentConfigID", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do NPCList.ByParentConfigID(n.npcParentID) end end
    end, at = { 100 } },
    { api = "NPCList.Filter", run = 28, limit = function()
        local n = near()
        local filter = { uid = n.npcUid }
        return function(k) for _ = 1, k do NPCList.Filter(filter) end end
    end, at = { 100 } },
    { api = "NPCList.ByDistance", run = 28,
        answer = { { "within 0, 5, 30, 100: how many", function()
            local c = here()
            return ("%d %d %d %d"):format(#NPCList.ByDistance(c, 0), #NPCList.ByDistance(c, 5), #NPCList.ByDistance(c, 30),
                #NPCList.ByDistance(c, 100))
        end } },
    },
    { api = "NPCList.All", run = 28,
        refuse = { { "an extra argument", function() return out(function() return #NPCList.All(5) end) end } },
    },
    { api = "LocList.ByConfig", run = 28,
        answer = { { "the nearest loc: ByConfig, ByParentConfig, ByConfigID, ByParentConfigID, ByName, Filter by config", function()
            local n = near()
            if not n.locID then return "no loc within 10" end
            return ("config %s, parent %s, id %s, parent id %s, name %s; filter %s"):format(
                out(function() return count(LocList.ByConfig(n.locConfig)) end),
                out(function() return count(LocList.ByParentConfig(n.locParent)) end),
                out(function() return count(LocList.ByConfigID(n.locID)) end),
                out(function() return count(LocList.ByParentConfigID(n.locParentID)) end),
                out(function() return count(LocList.ByName(n.locName)) end),
                out(function() return count(LocList.Filter({ configID = n.locID })) end))
        end } },
        limit = function()
            local n = near()
            return function(k) for _ = 1, k do LocList.ByConfig(n.locConfig) end end
        end,
        at = { 10 },
        ways = { finder("the nearest loc found again", {
            { "ByConfigID", "LocList.ByConfigID", function(n) return LocList.ByConfigID(n.locID) end },
            { "ByParentConfigID", "LocList.ByParentConfigID", function(n) return LocList.ByParentConfigID(n.locParentID) end },
            { "ByConfig", "LocList.ByConfig", function(n) return LocList.ByConfig(n.locConfig) end },
            { "ByParentConfig", "LocList.ByParentConfig", function(n) return LocList.ByParentConfig(n.locParent) end },
            { "Filter by configID", "LocList.Filter", function(n) return LocList.Filter({ configID = n.locID }) end },
            { "ByDistance 10, then compared", "LocList.ByDistance", function(n)
                for _, e in ipairs(LocList.ByDistance(n.c, 10, true)) do
                    if e.configID == n.locID then return e end
                end
            end },
            { "ByName", "LocList.ByName", function(n) return LocList.ByName(n.locName) end, most = 64 },
            { "All, then compared", "LocList.All", function(n)
                for _, e in ipairs(LocList.All()) do
                    if e.configID == n.locID then return e end
                end
            end, most = 64 },
        }) },
    },
    { api = "LocList.ByParentConfig", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do LocList.ByParentConfig(n.locParent) end end
    end, at = { 10 } },
    { api = "LocList.ByConfigID", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do LocList.ByConfigID(n.locID) end end
    end, at = { 10 } },
    { api = "LocList.ByParentConfigID", run = 28, limit = function()
        local n = near()
        return function(k) for _ = 1, k do LocList.ByParentConfigID(n.locParentID) end end
    end, at = { 10 } },
    { api = "LocList.Filter", run = 28, limit = function()
        local n = near()
        local filter = { configID = n.locID }
        return function(k) for _ = 1, k do LocList.Filter(filter) end end
    end, at = { 10 } },
    { api = "LocList.All", run = 28,
        refuse = { { "an extra argument", function() return out(function() return #LocList.All(5) end) end } },
    },
    { api = "ObjStackList.ByConfig", run = 28,
        answer = { { "the first stack's item: ByConfig, ByConfigID, ByName, ByDistance 0 and 30, Filter", function()
            local n = near()
            if not n.stackID then return "no stack loaded" end
            local cfg = config.Obj.FromID(n.stackID)
            return ("config %s, id %s, name %s, near %s %s, filter %s"):format(
                out(function() return count(ObjStackList.ByConfig(cfg)) end),
                out(function() return count(ObjStackList.ByConfigID(n.stackID)) end),
                out(function() return count(ObjStackList.ByName(cfg.name)) end),
                out(function() return count(ObjStackList.ByDistance(n.c, 0)) end),
                out(function() return count(ObjStackList.ByDistance(n.c, 30)) end),
                out(function() return count(ObjStackList.Filter({ configID = n.stackID })) end))
        end } },
        limit = function()
            local cfg = config.Obj.FromID(near().stackID or 995)
            return function(k) for _ = 1, k do ObjStackList.ByConfig(cfg) end end
        end,
        at = { 100 },
        ways = { finder("the first stack found again", {
            { "ByConfigID", "ObjStackList.ByConfigID", function(n) return ObjStackList.ByConfigID(n.stackID) end },
            { "ByConfig", "ObjStackList.ByConfig", function(n) return ObjStackList.ByConfig(config.Obj.FromID(n.stackID)) end },
            { "ByName", "ObjStackList.ByName", function(n) return ObjStackList.ByName(config.Obj.FromID(n.stackID).name) end },
            { "Filter by configID", "ObjStackList.Filter", function(n) return ObjStackList.Filter({ configID = n.stackID }) end },
            { "ByDistance 30", "ObjStackList.ByDistance", function(n) return ObjStackList.ByDistance(n.c, 30) end },
            { "All", "ObjStackList.All", function() return ObjStackList.All() end },
        }) },
    },
    { api = "ObjStackList.ByName", run = 28, limit = function()
        local name = config.Obj.FromID(near().stackID or 995).name
        return function(k) for _ = 1, k do ObjStackList.ByName(name) end end
    end, at = { 100 } },
    { api = "ObjStackList.ByConfigID", run = 28, limit = function()
        local idOf = near().stackID or 995
        return function(k) for _ = 1, k do ObjStackList.ByConfigID(idOf) end end
    end, at = { 100 } },
    { api = "ObjStackList.Filter", run = 28, limit = function()
        local filter = { configID = near().stackID or 995 }
        return function(k) for _ = 1, k do ObjStackList.Filter(filter) end end
    end, at = { 100 } },
    { api = "ObjStackList.All", run = 28,
        refuse = { { "an extra argument", function() return out(function() return #ObjStackList.All(5) end) end } },
    },
    { api = "ObjStackEntity#HasObj", run = 28,
        answer = { { "the first stack: its item's config, and coins", function()
            local s = ObjStackList.All()[1]
            if not s then return "no stack loaded" end
            local mine = config.Obj.FromID(s:GetEntry(1).configID)
            return ("%s %s"):format(out(function() return s:HasObj(mine) end), out(function() return s:HasObj(config.Obj.FromID(995)) end))
        end } },
        refuse = { { "an id, not a config", function()
            local s = ObjStackList.All()[1]
            if not s then return "no stack loaded" end
            return out(function() return s:HasObj(995) end)
        end } },
        limit = function()
            local s, cfg = ObjStackList.All()[1], config.Obj.FromID(995)
            return function(k)
                if not s then return end
                for _ = 1, k do s:HasObj(cfg) end
            end
        end,
        ways = { cached("the first stack's item read", "ObjStackEntity#GetEntry, ObjStackEntity#HasObjID, ObjStackEntity#HasObj",
            function() return ObjStackList.All()[1] end, function(s)
                local e = s:GetEntry(1)
                return { e.configID, s:HasObjID(e.configID), s:HasObj(config.Obj.FromID(e.configID)) }
            end) },
    },
    { api = "PlayerList.Filter", run = 28,
        limit = function()
            local filter = { uid = Player.GetEntity().uid }
            return function(k) for _ = 1, k do PlayerList.Filter(filter) end end
        end,
        at = { 100 },
        ways = { { what = "me found in the player list", ways = {
            { "ByUID", "PlayerList.ByUID", function()
                local uid = Player.GetEntity().uid
                return function() return PlayerList.ByUID(uid) end
            end },
            { "ByName", "PlayerList.ByName", function()
                local name = Player.GetEntity().displayName
                return function() return PlayerList.ByName(name) end
            end },
            { "Filter by uid", "PlayerList.Filter", function()
                local filter = { uid = Player.GetEntity().uid }
                return function() return PlayerList.Filter(filter) end
            end },
            { "ByDistance 0", "PlayerList.ByDistance", function()
                return function() return PlayerList.ByDistance(here(), 0) end
            end },
            { "All, then compared", "PlayerList.All", function()
                local uid = Player.GetEntity().uid
                return function()
                    for _, p in ipairs(PlayerList.All()) do
                        if p.uid == uid then return p end
                    end
                end
            end },
        } } },
    },
    { api = "Obj#GetInterfaceOpCursor", run = 28,
        answer = { { "AIDE_SHORTSWORD interface ops 0 to 5", function()
            local o, got = config.Obj.AIDE_SHORTSWORD, {}
            for i = 0, 5 do got[#got + 1] = ways.plain(o:GetInterfaceOpCursor(i)) end
            return table.concat(got, " ")
        end } },
        limit = calls(function(i) config.Obj.AIDE_SHORTSWORD:GetInterfaceOpCursor(i % 5) end),
        ways = { cached("op cursors read: an item, an npc, a loc", "Obj#GetInterfaceOpCursor, Obj#GetGroundOpCursor, "
            .. "NPC#GetOpCursor, Loc#GetOpCursor", function()
                return { config.Obj.AIDE_SHORTSWORD, config.NPC.BURTHORPE_MAN3, config.Loc.FromID(138056) }
            end, function(c)
                return { c[1]:GetInterfaceOpCursor(1), c[1]:GetGroundOpCursor(1), c[2]:GetOpCursor(1), c[3]:GetOpCursor(1) }
            end) },
    },
    { api = "Obj#GetGroundOpCursor", run = 28, limit = calls(function(i) config.Obj.AIDE_SHORTSWORD:GetGroundOpCursor(i % 5) end) },
    { api = "NPC#GetOpCursor", run = 28, limit = calls(function(i) config.NPC.BURTHORPE_MAN3:GetOpCursor(i % 5) end) },
    { api = "Loc#GetOpCursor", run = 28, limit = calls(function(i) config.Loc.FromID(138056):GetOpCursor(i % 5) end) },
    { api = "Loc#GetModelIDs", run = 28,
        ways = { cached("a loc's models read", "Loc#GetModelIDs", function() return config.Loc.FromID(4615) end,
            function(l) return l:GetModelIDs(LocShapeType.CENTREPIECE_STRAIGHT) end) },
    },
    { api = "CoordGrid#ToPacked", run = 28,
        ways = {
            versus("my tile as a table key", "CoordGrid#ToPacked", function()
                local c = here()
                return function() return c:ToPacked() end
            end, function()
                local c = here()
                local x, z, level = c.x, c.z, c.level
                return function() return (level << 28) | (x << 14) | z end
            end),
            versus("a fine point's tile", "CoordFine#ToCoordGrid, CoordGrid.FromCoordFine", function()
                local f = CoordFine.FromCoordGrid(here(), true)
                return function(n)
                    if n % 2 == 0 then return f:ToCoordGrid() end
                    return CoordGrid.FromCoordFine(f)
                end
            end, function()
                local f = CoordFine.FromCoordGrid(here(), true)
                local x, z = f.x, f.z
                return function() return x // 512, z // 512 end
            end),
            versus("the tile under the mouse", "ScreenConvert.ScreenToCoordGrid, ScreenConvert.ScreenToCoordFine", function()
                return function(n)
                    if n % 2 == 0 then return ScreenConvert.ScreenToCoordGrid(400, 300) end
                    return ScreenConvert.ScreenToCoordFine(400, 300)
                end
            end, function()
                local kept = ScreenConvert.ScreenToCoordGrid(400, 300)
                return function() return kept end
            end),
        },
    },
}

--
-- maths: client calls against Lua
--

local maths = {
    { api = "Vector#Dot", run = 28,
        ways = {
            versus("100 points: abs, floor, ceil, normalised, dot, min, max, cross, turned",
                "Vector#Abs, Vector#Floor, Vector#Ceil, Vector#Normalise, Vector#Dot, Vector#Min, Vector#Max, "
                .. "Vector3#Cross, Vector3#Rotate", function()
                    local a, b, q = v3(-1.5, 2.2, -3.7), v3(4, 5, 6), Quaternion.fromYawPitchRoll(math.pi / 2, 0, 0)
                    return function()
                        for _ = 1, 100 do
                            local _ = { a:Abs(), a:Floor(), a:Ceil(), a:Normalise(), a:Dot(b), a:Min(b), a:Max(b), a:Cross(b),
                                a:Rotate(q) }
                        end
                    end
                end, function()
                    local ax, ay, az, bx, by, bz = -1.5, 2.2, -3.7, 4, 5, 6
                    local abs, floor, ceil, min, max, sqrt = math.abs, math.floor, math.ceil, math.min, math.max, math.sqrt
                    return function()
                        for _ = 1, 100 do
                            local len = sqrt(ax * ax + ay * ay + az * az)
                            local _ = { abs(ax), abs(ay), abs(az), floor(ax), floor(ay), floor(az), ceil(ax), ceil(ay), ceil(az),
                                ax / len, ay / len, az / len, ax * bx + ay * by + az * bz, min(ax, bx), min(ay, by), min(az, bz),
                                max(ax, bx), max(ay, by), max(az, bz), ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx,
                                az, ay, -ax }
                        end
                    end
                end),
            versus("100 boxes made, measured and moved", "AABB.new, AABB#AddPosition, AABB#AddAABB, "
                .. "AABB#GetClosestPosition, AABB#GetFurthestPosition, AABB#GetDistanceToPosition, AABB#GetCorner, "
                .. "AABB#Intersects, AABB#IsInside, AABB#Scale, AABB#ScaleFromCentre, AABB#Translate", function()
                    local p, other, two = v3(20, 5, 5), AABB.new(v3(5, 5, 5), v3(15, 15, 15)), v3(2, 2, 2)
                    return function()
                        for _ = 1, 100 do
                            local b = AABB.new(v3(0, 0, 0), v3(10, 10, 10))
                            local _ = { b:GetClosestPosition(p), b:GetFurthestPosition(p), b:GetDistanceToPosition(p),
                                b:GetCorner(0), b:Intersects(other), b:IsInside(p) }
                            b:AddPosition(p)
                            b:AddAABB(other)
                            b:Scale(two)
                            b:ScaleFromCentre(two)
                            b:Translate(two)
                        end
                    end
                end, function()
                    local min, max, sqrt = math.min, math.max, math.sqrt
                    return function()
                        for _ = 1, 100 do
                            local x0, y0, z0, x1, y1, z1 = 0, 0, 0, 10, 10, 10
                            local cx, cy, cz = min(max(20, x0), x1), min(max(5, y0), y1), min(max(5, z0), z1)
                            local d = sqrt((20 - cx) ^ 2 + (5 - cy) ^ 2 + (5 - cz) ^ 2)
                            local hit = x0 <= 15 and 5 <= x1 and y0 <= 15 and 5 <= y1 and z0 <= 15 and 5 <= z1
                            local inside = 20 >= x0 and 20 <= x1
                            x1, y1, z1 = max(x1, 20, 15), max(y1, 15), max(z1, 15)
                            x0, y0, z0, x1, y1, z1 = x0 * 2 + 2, y0 * 2 + 2, z0 * 2 + 2, x1 * 2 + 2, y1 * 2 + 2, z1 * 2 + 2
                            local _ = { cx, cy, cz, d, hit, inside, x0, y0, z0, x1, y1, z1 }
                        end
                    end
                end),
            versus("a quarter turn built and applied", "Quaternion.fromYawPitchRoll, Quaternion.fromMatrix, "
                .. "Quaternion#rotateBy, Matrix33.rotationY, Matrix33.fromQuaternion", function()
                    return function()
                        local q = Quaternion.fromYawPitchRoll(math.pi / 2, 0, 0)
                        local m = Matrix33.rotationY(math.pi / 2)
                        local _ = { Quaternion.fromMatrix(m), q:rotateBy(q), Matrix33.fromQuaternion(q) }
                    end
                end, function()
                    local cos, sin = math.cos, math.sin
                    return function()
                        local h = math.pi / 4
                        local q = { 0, sin(h), 0, cos(h) }
                        local m = { cos(2 * h), 0, sin(2 * h), 0, 1, 0, -sin(2 * h), 0, cos(2 * h) }
                        local w = q[4] * q[4] - q[2] * q[2]
                        local _ = { q, m, w }
                    end
                end),
        },
    },
    { api = "AABB.new", run = 28,
        answer = { { "(0,0,0) to (10,10,10), then backwards: minimum and maximum", function()
            local function show(b)
                local lo, hi = b.minimum, b.maximum
                return ("%g,%g,%g to %g,%g,%g"):format(lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
            end
            return ("%s; %s"):format(show(AABB.new(v3(0, 0, 0), v3(10, 10, 10))),
                out(function() return show(AABB.new(v3(10, 10, 10), v3(0, 0, 0))) end))
        end } },
    },
    { api = "Quaternion.fromYawPitchRoll", run = 28,
        answer = { { "a quarter yaw, pitch and roll: x y z w each", function()
            local got = {}
            for _, a in ipairs({ { math.pi / 2, 0, 0 }, { 0, math.pi / 2, 0 }, { 0, 0, math.pi / 2 } }) do
                local q = Quaternion.fromYawPitchRoll(a[1], a[2], a[3])
                got[#got + 1] = ("%.3f %.3f %.3f %.3f"):format(q.x, q.y, q.z, q.w)
            end
            return table.concat(got, "; ")
        end } },
    },
}

--
-- options, files, sounds, http
--

-- walked once: run 28 walked it every Play
local lowestSound
local function lowest()
    if lowestSound then return lowestSound end
    for value in pairs(id.Sound) do
        if type(value) == "number" and (lowestSound == nil or value < lowestSound) then lowestSound = value end
    end
    lowestSound = lowestSound or 1
    return lowestSound
end

local function quiet(delay, loops, volume)
    local p = audio.SoundPlaybackParams.new()
    p.volume = volume or 0
    if delay then p.delayTick = delay end
    if loops then p.numLoops = loops end
    return p
end

local function play(delay, loops, volume)
    local s = audio.Play(lowest(), quiet(delay, loops, volume))
    if s then sounds[#sounds + 1] = s.id end
    return s
end

-- a GET, always with a callback
local function get(done)
    local r = HTTPRequest.new(Plugin.urls.harvest, "/want/apicheck")
    r:Get(done or function() end)
    return r
end

local other = {
    { api = "game.Option#Set", run = 28,
        limit = function()
            local o = game.options.VolumeLoginMusic
            return function(n)
                for _ = 1, n do o:Set(o.setting) end
            end
        end,
        at = { 100 },
        limitWhat = "Set to its own setting, so nothing changes",
        ways = {
            cached("an option's labels and ranges read", "game.Option#GetLabel, game.Option#CheckIsValidSetting",
                function() return game.options.AntialiasingMode end, function(o)
                    return { o:GetLabel(0), o:GetLabel(1), o:CheckIsValidSetting(2), o:CheckIsValidSetting(9) }
                end),
        },
    },
    { api = "PluginResource#Load", run = 28,
        refuse = { { "a name not in resources", function()
            return out(function() return Plugin.resources.nothere:Load() end)
        end } },
        ways = { { what = "an image made ready again", ways = {
            { "Load each change", "PluginResource#Load", function()
                local r = Plugin.resources.dot
                return function() return r:Load() end
            end },
            { "loaded once, the flag read", "PluginResource#Load", function()
                local r = Plugin.resources.dot
                r:Load()
                return function() return r.loaded end
            end },
            { "Unload, then Load", "PluginResource#Unload, PluginResource#Load", function()
                local r = Plugin.resources.dot
                return function()
                    r:Unload()
                    r:Load()
                end
            end },
        } } },
    },
    { api = "PluginResource#Unload", run = 28,
        refuse = { { "twice", function()
            local r = Plugin.resources.dot
            r:Load()
            return ("%s; %s"):format(out(function() return r:Unload() end), out(function() return r:Unload() end))
        end } },
        limit = function()
            local r = Plugin.resources.dot
            return function(n)
                for _ = 1, n do
                    r:Load()
                    r:Unload()
                end
            end
        end,
        at = { 10 },
        limitApis = "PluginResource#Load, PluginResource#Unload",
        limitWhat = "a Load and an Unload, pairs in one frame",
    },
    { api = "audio.SoundInstance#Start", run = 29,
        answer = { { "held with delayTick 100000, Start(0): playing 2 and 60 frames on", function(t)
            local s = play(100000)
            if not s then return "Play gave nil" end
            s:Start(0)
            t.frames(2)
            local soon = tostring(s.isPlaying)
            t.frames(58)
            return ("%s; %s"):format(soon, tostring(s.isPlaying))
        end } },
        limit = function()
            local s = play(100000)
            return function(n)
                for _ = 1, n do s:Start(0) end
            end
        end,
        at = { 10 },
    },
    { api = "audio.SoundInstance#Pause", run = 29,
        answer = { { "a sound looped 100 times: playing, then Pause, then Resume, 2 frames each", function(t)
            local s = play(nil, 100)
            if not s then return "Play gave nil" end
            t.frames(2)
            local got = { ("playing %s"):format(tostring(s.isPlaying)) }
            local paused = out(function() return s:Pause() end)
            t.frames(2)
            got[#got + 1] = ("Pause %s, paused %s %s"):format(paused, tostring(s.isPaused), tostring(s.isPlaying))
            local resumed = out(function() return s:Resume() end)
            t.frames(2)
            got[#got + 1] = ("Resume %s, paused %s %s"):format(resumed, tostring(s.isPaused), tostring(s.isPlaying))
            return table.concat(got, "; ")
        end } },
        limit = function()
            local s = play(nil, 100)
            return function(n)
                for _ = 1, n do
                    s:Pause()
                    s:Resume()
                end
            end
        end,
        at = { 100 },
        limitApis = "audio.SoundInstance#Pause, audio.SoundInstance#Resume",
        limitWhat = "a Pause and a Resume, pairs in one frame",
        ways = { { what = "a sound silenced and back", ways = {
            { "Pause, then Resume", "audio.SoundInstance#Pause, audio.SoundInstance#Resume", function()
                local s = play(nil, 100)
                return function(n)
                    if n % 2 == 0 then s:Pause() else s:Resume() end
                end
            end },
            { "Stop, then a new Play", "audio.SoundInstance#Stop, audio.Play", function()
                local s = play()
                return function(n)
                    if n % 2 == 0 then s:Stop() else s = play() end
                end
            end, most = 32 },
            { "held, then Start", "audio.SoundInstance#Start, audio.Play", function()
                local s = play(100000)
                return function(n)
                    if n % 2 == 0 then s:Stop() else
                        s = play(100000)
                        s:Start(0)
                    end
                end
            end, most = 32 },
        } } },
    },
    { api = "audio.SoundInstance#Stop", run = 29,
        limit = function()
            return function(n)
                for _ = 1, n do
                    local s = play()
                    if s then s:Stop() end
                end
            end
        end,
        at = { 10 },
        limitApis = "audio.Play, audio.SoundInstance#Stop",
        limitWhat = "a Play and a Stop, pairs in one frame",
        ways = { { what = "a playing sound ended", ways = {
            { "the instance's Stop", "audio.SoundInstance#Stop", function()
                return function()
                    local s = play()
                    if s then s:Stop() end
                end
            end, most = 32 },
            { "audio.Stop by its id", "audio.Stop", function()
                return function()
                    local s = play()
                    if s then audio.Stop(s.id) end
                end
            end, most = 32 },
            { "StopSoundsUsingResource by the sound's id", "audio.StopSoundsUsingResource", function()
                local sound = lowest()
                return function()
                    play()
                    audio.StopSoundsUsingResource(sound)
                end
            end, most = 32 },
        } } },
    },
    { api = "audio.Stop", run = 29,
        limit = function()
            return function(n)
                for _ = 1, n do
                    local s = play()
                    if s then audio.Stop(s.id) end
                end
            end
        end,
        at = { 10 },
        limitApis = "audio.Play, audio.Stop",
        limitWhat = "a Play and an audio.Stop, pairs in one frame",
    },
    { api = "audio.StopSoundsUsingResource", run = 29,
        limit = function()
            local sound = lowest()
            return function(n)
                for _ = 1, n do
                    play()
                    audio.StopSoundsUsingResource(sound)
                end
            end
        end,
        at = { 10 },
        limitApis = "audio.Play, audio.StopSoundsUsingResource",
        limitWhat = "a Play and a StopSoundsUsingResource, pairs in one frame",
    },
    { api = "HTTPRequest#Get", run = 28,
        limit = function()
            return function(n)
                for _ = 1, n do get() end
            end
        end,
        at = { 10 },
        limitApis = "HTTPRequest.new, HTTPRequest#Get",
        limitWhat = "requests started in one frame, harvest server on 127.0.0.1",
        ways = {
            { what = "a small request each change", ways = {
                { "a GET", "HTTPRequest.new, HTTPRequest#Get", function()
                    return function() get() end
                end, most = 8 },
                { "a POST of 2 bytes", "HTTPRequest.new, HTTPRequest#Post", function()
                    return function()
                        local r = HTTPRequest.new(Plugin.urls.harvest, "/rec/apicheck")
                        r:Post("{}", function() end)
                    end
                end, most = 8 },
                { "a GET with a header", "HTTPRequest#AddHeader", function()
                    return function()
                        local r = HTTPRequest.new(Plugin.urls.harvest, "/want/apicheck")
                        r:AddHeader("X-Probe", "1")
                        r:Get(function() end)
                    end
                end, most = 8 },
                { "a GET cancelled at once", "HTTPRequest#Cancel", function()
                    return function() get():Cancel() end
                end, most = 8 },
            } },
        },
    },
    { api = "HTTPRequest#Post", run = 28,
        limit = function()
            return function(n)
                for _ = 1, n do
                    local r = HTTPRequest.new(Plugin.urls.harvest, "/rec/apicheck")
                    r:Post("{}", function() end)
                end
            end
        end,
        at = { 5 },
        limitApis = "HTTPRequest.new, HTTPRequest#Post",
        limitWhat = "posts started in one frame, harvest server on 127.0.0.1",
    },
    { api = "HTTPRequest#AddHeader", run = 28,
        limit = function()
            local r = HTTPRequest.new(Plugin.urls.harvest, "/want/apicheck")
            return function(n)
                for i = 1, n do r:AddHeader("X-Probe-" .. i % 10, "1") end
            end
        end,
        at = { 100 },
        limitWhat = "headers on one request never sent",
    },
    { api = "HTTPRequest#Cancel", run = 28,
        refuse = { { "Cancel twice in the frame it started", function()
            local r = get()
            return ("%s; %s"):format(out(function() return r:Cancel() end), out(function() return r:Cancel() end))
        end } },
        limit = function()
            return function(n)
                for _ = 1, n do get():Cancel() end
            end
        end,
        at = { 10 },
        limitApis = "HTTPRequest#Get, HTTPRequest#Cancel",
        limitWhat = "a Get and a Cancel, pairs in one frame",
    },
}

--
-- run 29: finders and db column reads
--

local function listed(list)
    if type(list) ~= "table" then return out(function() return list end) end
    local got = {}
    for i, t in ipairs(list) do got[i] = tostring(t) end
    return "[" .. table.concat(got, " ") .. "]"
end

-- run 28 passed Contains a Vector2
local rects = versus("100 rects made, tested and moved", "Rect.new, Rect#Contains, Rect#Intersects, "
    .. "Rect#GetIntersection, Rect#GetUnion, Rect#Grow, Rect#Shrink, Rect#Scale, Rect#Translate", function()
        local other = Rect.new(5, 5, 10, 10)
        return function()
            for i = 1, 100 do
                local r = Rect.new(0, 0, 10, 10)
                local _ = { r:Contains(i % 10, 5), r:Intersects(other), r:GetIntersection(other),
                    r:GetUnion(other) }
                r:Grow(2, 2)
                r:Shrink(2, 2)
                r:Scale(2)
                r:Translate(5, 5)
            end
        end
    end, function()
        local ox, oy, ow, oh = 5, 5, 10, 10
        local max, min = math.max, math.min
        return function()
            for i = 1, 100 do
                local x, y, w, h = 0, 0, 10, 10
                local px = i % 10
                local inside = px >= x and px < x + w and 5 >= y and 5 < y + h
                local hit = x < ox + ow and ox < x + w and y < oy + oh and oy < y + h
                local ix, iy = max(x, ox), max(y, oy)
                local cut = { ix, iy, min(x + w, ox + ow) - ix, min(y + h, oy + oh) - iy }
                local ux, uy = min(x, ox), min(y, oy)
                local join = { ux, uy, max(x + w, ox + ow) - ux, max(y + h, oy + oh) - uy }
                x, y, w, h = (x - 2 + 2) * 2 + 5, (y - 2 + 2) * 2 + 5, w * 2, h * 2
                local _ = { inside, hit, cut, join, x, y, w, h }
            end
        end
    end)

local named = {
    { api = "LocList.ByDistance", run = 29,
        answer = { { "within 0, 5, 10 on this level, and 10 on any level: how many", function()
            local c = here()
            return ("%s %s %s; any level %s"):format(count(LocList.ByDistance(c, 0, true)), count(LocList.ByDistance(c, 5, true)),
                count(LocList.ByDistance(c, 10, true)), count(LocList.ByDistance(c, 10, false)))
        end } },
    },
    { api = "ObjStackList.ByDistance", run = 29,
        answer = { { "within 0, 5, 30: how many", function()
            local c = here()
            return ("%s %s %s"):format(count(ObjStackList.ByDistance(c, 0)), count(ObjStackList.ByDistance(c, 5)),
                count(ObjStackList.ByDistance(c, 30)))
        end } },
    },
    { api = "NPCList.ByParentConfig", run = 29,
        answer = { { "the nearest npc's parent, then its own config: how many", function()
            local n = near()
            if not n.npcUid then return "no npc within 30" end
            return ("parent %s, own %s"):format(out(function() return count(NPCList.ByParentConfig(n.npcParent)) end),
                out(function() return count(NPCList.ByParentConfig(n.npcConfig)) end))
        end } },
    },
    { api = "LocList.ByParentConfig", run = 29,
        answer = { { "the nearest loc's parent, then its own config: how many", function()
            local n = near()
            if not n.locID then return "no loc within 10" end
            return ("parent %s, own %s"):format(out(function() return count(LocList.ByParentConfig(n.locParent)) end),
                out(function() return count(LocList.ByParentConfig(n.locConfig)) end))
        end } },
    },
    { api = "DBRow#GetColumnValueTypes", run = 29,
        answer = { { "INVENT_PERK_LOOTING columns 2 and 8, counted from 1: the types", function()
            local r = row()
            return ("2 %s; 8 %s"):format(listed(r:GetColumnValueTypes(2)), listed(r:GetColumnValueTypes(8)))
        end } },
        refuse = { { "a string column", function() return out(function() return row():GetColumnValueTypes("2") end) end } },
    },
    { api = "DBTable#GetColumnValueTypes", run = 29,
        answer = { { "INVENT_PERK_TABLE columns 2 and 8, four values in the cache", function()
            local d = tbl()
            return ("2 %s; 8 %s"):format(listed(d:GetColumnValueTypes(2)), listed(d:GetColumnValueTypes(8)))
        end } },
        refuse = { { "a string column", function() return out(function() return tbl():GetColumnValueTypes("2") end) end } },
    },
    { api = "DBTable#GetColumnHasDefaultValues", run = 29,
        answer = { { "INVENT_PERK_TABLE columns 2, 8, 9, only 9 with a default in the cache", function()
            local d, got = tbl(), {}
            for _, col in ipairs({ 2, 8, 9 }) do got[#got + 1] = out(function() return d:GetColumnHasDefaultValues(col) end) end
            return table.concat(got, " ")
        end } },
        refuse = { { "a string column", function() return out(function() return tbl():GetColumnHasDefaultValues("2") end) end } },
    },
    { api = "DBTable#GetColumnDefaultValues", run = 29,
        answer = { { "INVENT_PERK_TABLE columns 2 and 9: the defaults", function()
            local d, got = tbl(), {}
            for _, col in ipairs({ 2, 9 }) do got[#got + 1] = listed(d:GetColumnDefaultValues(col)) end
            return table.concat(got, " ")
        end } },
        refuse = { { "a string column", function() return out(function() return tbl():GetColumnDefaultValues("2") end) end } },
    },
    { api = "Quaternion.fromYawPitchRoll", run = 29,
        answer = { { "a quarter yaw, pitch, roll: (1,0,0) and (0,0,1) turned by each", function()
            local got = {}
            for _, a in ipairs({ { math.pi / 2, 0, 0 }, { 0, math.pi / 2, 0 }, { 0, 0, math.pi / 2 } }) do
                local q = Quaternion.fromYawPitchRoll(a[1], a[2], a[3])
                got[#got + 1] = out(function()
                    local x, z = v3(1, 0, 0), v3(0, 0, 1)
                    x, z = x:Rotate(q) or x, z:Rotate(q) or z
                    return ("%.2f,%.2f,%.2f %.2f,%.2f,%.2f"):format(x.x, x.y, x.z, z.x, z.y, z.z)
                end)
            end
            return table.concat(got, "; ")
        end } },
    },
    { api = "PersistentDB#SetInt", run = 29,
        ways = { { what = "one saved int written each change", ways = {
            { "the same value again", "PersistentDB#SetInt", function()
                local k = key("same")
                PersistentDB:SetInt(k, 7)
                return function() PersistentDB:SetInt(k, 7) end
            end },
            { "a new value each change", "PersistentDB#SetInt", function()
                local k = key("changed")
                return function(n) PersistentDB:SetInt(k, n) end
            end, most = 4 },
        } } },
    },
    { api = "Rect.new", run = 29, ways = { rects } },
    { api = "audio.SoundInstance#Pause", run = 30,
        answer = { { "looped 1000 times at volume 0 and 0.01: playing 2 and 30 frames on", function(t)
            local mute, low = play(nil, 1000), play(nil, 1000, 0.01)
            if not mute or not low then return "Play gave nil" end
            t.frames(2)
            local soon = ("%s %s"):format(tostring(mute.isPlaying), tostring(low.isPlaying))
            t.frames(28)
            return ("0 and 0.01: %s; 30 frames on %s %s"):format(soon, tostring(mute.isPlaying), tostring(low.isPlaying))
        end } },
    },
    -- run 30: dead by the next frames
    { api = "audio.SoundInstance#Pause", run = 31,
        limit = function()
            return function(n)
                local s = play(nil, nil, 0.01)
                if not s then return end
                for _ = 1, n do
                    s:Pause()
                    s:Resume()
                end
                audio.Stop(s.id)
            end
        end,
        at = { 100 },
        limitApis = "audio.SoundInstance#Pause, audio.SoundInstance#Resume",
        limitWhat = "one Play, that many Pause and Resume pairs, one audio.Stop, in one frame",
        ways = { { what = "a fresh sound silenced and back in its own frame", ways = {
            { "Play, Pause, Resume, audio.Stop", "audio.SoundInstance#Pause, audio.SoundInstance#Resume", function()
                return function()
                    local s = play(nil, nil, 0.01)
                    if not s then return end
                    s:Pause()
                    s:Resume()
                    audio.Stop(s.id)
                end
            end, most = 32 },
            { "Play, audio.Stop, Play again, audio.Stop", "audio.Stop, audio.Play", function()
                return function()
                    local s = play(nil, nil, 0.01)
                    if s then audio.Stop(s.id) end
                    s = play(nil, nil, 0.01)
                    if s then audio.Stop(s.id) end
                end
            end, most = 32 },
        } } },
    },
    { api = "Vector2.new", run = 29,
        ways = { versus("100 screen points made and read", "Vector2.new", function()
            return function()
                for i = 1, 100 do
                    local p = Vector2.new(i, 5)
                    local _ = p.x + p.y
                end
            end
        end, function()
            return function()
                for i = 1, 100 do
                    local x, y = i, 5
                    local _ = x + y
                end
            end
        end) },
    },
}

rest.rows = {}
for _, group in ipairs({ state, data, saves, lists, maths, other, named }) do
    table.move(group, 1, #group, #rest.rows + 1, rest.rows)
end

return rest
