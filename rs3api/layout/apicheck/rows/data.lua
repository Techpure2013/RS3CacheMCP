-- Run 20 rows: saves, config params, enums, db rows, the backpack, fonts
-- Every save key starts "probe:" and is deleted before the step ends.
-- PersistentDB:Clear runs in reach.lua, on another plugin's save.

local kit = require("kit")
local ways = require("ways")

local data = {}

local KEY = "probe:"
local written = {}

local function key(name)
    written[KEY .. name] = true
    return KEY .. name
end

function data.clear()
    for k in pairs(written) do
        PersistentDB:Delete(k)
        written[k] = nil
    end
end

local out = ways.outcome
local plain = ways.plain

-- a table as text, keys sorted
local function show(v, depth)
    if type(v) ~= "table" then return plain(v) end
    if (depth or 0) > 2 then return "{...}" end
    local keys, parts = {}, {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. show(v[k], (depth or 0) + 1) end
    return "{" .. table.concat(parts, " ") .. "}"
end

local FIELDS = { a = 1, b = 2.5, c = "three", d = true, e = { 4, 5, 6 }, f = { g = "deep" } }

--
-- PersistentDB
--

local function roundTrip(set, get, value)
    return function()
        local k = key("trip")
        local ok = PersistentDB[set](PersistentDB, k, value)
        local back = PersistentDB[get](PersistentDB, k)
        PersistentDB:Delete(k)
        return ("set %s; back %s (%s)"):format(tostring(ok), show(back), type(back))
    end
end

local function stored(value)
    return function()
        local k = key("refuse")
        local got = out(function() return PersistentDB:Set(k, value) end)
        local back = out(function() return show(PersistentDB:Get(k)) end)
        PersistentDB:Delete(k)
        return got .. "; reads " .. back
    end
end

-- n sets of one key, then it goes
local function setter(set, value)
    return function()
        local k = key("limit")
        return function(n)
            for _ = 1, n do PersistentDB[set](PersistentDB, k, value) end
        end
    end
end

local function getter(set, get, value)
    return function()
        local k = key("limit")
        PersistentDB[set](PersistentDB, k, value)
        return function(n)
            for _ = 1, n do PersistentDB[get](PersistentDB, k) end
        end
    end
end

local function long(size)
    return function()
        local k = key("long")
        local text = ("x"):rep(size)
        local ok = PersistentDB:SetString(k, text)
        local back = PersistentDB:GetString(k)
        PersistentDB:Delete(k)
        return ("set %s, back %s chars, same %s"):format(tostring(ok), back and #back or "nil", tostring(back == text))
    end
end

local SETTINGS = {}
for i = 1, 20 do SETTINGS["setting" .. i] = i end

local saves = {
    { api = "PersistentDB#SetString", run = 20,
        answer = { { "SetString then GetString", roundTrip("SetString", "GetString", "hello") } },
        refuse = {
            { "a number, 5", function() return out(function() return PersistentDB:SetString(key("r"), 5) end) end },
            { "an empty key", function()
                local got = out(function() return PersistentDB:SetString("", "x") end)
                local back = out(function() return PersistentDB:GetString("") end)
                PersistentDB:Delete("")
                return got .. "; reads " .. back
            end },
            { "1 KB", long(1024) }, { "16 KB", long(16384) }, { "64 KB", long(65536) }, { "256 KB", long(262144) },
        },
        limit = setter("SetString", "hello"), at = { 100, 1000 },
        ways = { { what = "20 settings saved", ways = {
            { "SetStructuredData once", "PersistentDB#SetStructuredData", function()
                local k = key("ways")
                return function() PersistentDB:SetStructuredData(k, SETTINGS) end
            end },
            { "SetInt for each", "PersistentDB#SetInt", function()
                return function()
                    for name, v in pairs(SETTINGS) do PersistentDB:SetInt(key(name), v) end
                end
            end },
            { "one joined SetString", "PersistentDB#SetString", function()
                local k = key("ways")
                return function()
                    local parts = {}
                    for name, v in pairs(SETTINGS) do parts[#parts + 1] = name .. "=" .. v end
                    PersistentDB:SetString(k, table.concat(parts, ";"))
                end
            end },
        } } },
    },
    { api = "PersistentDB#GetString", run = 20,
        answer = { { "a key never set", function() return out(function() return PersistentDB:GetString(KEY .. "never") end) end },
            { "an int key read as a string", function()
                local k = key("int")
                PersistentDB:SetInt(k, 7)
                local back = out(function() return PersistentDB:GetString(k) end)
                PersistentDB:Delete(k)
                return back
            end } },
        refuse = { { "a number key, 5", function() return out(function() return PersistentDB:GetString(5) end) end } },
        ways = { { what = "20 settings read", ways = {
            { "GetStructuredData once", "PersistentDB#GetStructuredData", function()
                local k = key("read")
                PersistentDB:SetStructuredData(k, SETTINGS)
                return function() return PersistentDB:GetStructuredData(k) end
            end },
            { "GetInt for each", "PersistentDB#GetInt", function()
                for name, v in pairs(SETTINGS) do PersistentDB:SetInt(key(name), v) end
                return function()
                    for name in pairs(SETTINGS) do PersistentDB:GetInt(KEY .. name) end
                end
            end },
        } } },
    },
    { api = "PersistentDB#SetInt", run = 20,
        answer = { { "SetInt then GetInt", roundTrip("SetInt", "GetInt", 42) },
            { "2^53 + 1", roundTrip("SetInt", "GetInt", 9007199254740993) } },
        refuse = { { "a fraction, 1.5", function() return out(function() return PersistentDB:SetInt(key("r"), 1.5) end) end } },
        limit = setter("SetInt", 42), at = { 100, 1000 },
    },
    { api = "PersistentDB#GetInt", run = 20,
        answer = { { "a string key read as an int", function()
            local k = key("s")
            PersistentDB:SetString(k, "12")
            local back = out(function() return PersistentDB:GetInt(k) end)
            PersistentDB:Delete(k)
            return back
        end } },
        refuse = { { "a key never set", function() return out(function() return PersistentDB:GetInt(KEY .. "never") end) end } },
        limit = getter("SetInt", "GetInt", 42),
    },
    { api = "PersistentDB#SetFloat", run = 20,
        answer = { { "SetFloat then GetFloat, 0.1", roundTrip("SetFloat", "GetFloat", 0.1) } },
        refuse = { { "a string", function() return out(function() return PersistentDB:SetFloat(key("r"), "x") end) end } },
        limit = setter("SetFloat", 0.5), at = { 100, 1000 },
    },
    { api = "PersistentDB#GetFloat", run = 20,
        answer = { { "an int key read as a float", function()
            local k = key("i")
            PersistentDB:SetInt(k, 3)
            local back = out(function() return PersistentDB:GetFloat(k) end)
            PersistentDB:Delete(k)
            return back
        end } },
        refuse = { { "a key never set", function() return out(function() return PersistentDB:GetFloat(KEY .. "never") end) end } },
        limit = getter("SetFloat", "GetFloat", 0.5),
    },
    { api = "PersistentDB#SetBool", run = 20,
        answer = { { "SetBool then GetBool, false", roundTrip("SetBool", "GetBool", false) } },
        refuse = { { "a string, \"yes\"", function() return out(function() return PersistentDB:SetBool(key("r"), "yes") end) end } },
        limit = setter("SetBool", true), at = { 100, 1000 },
    },
    { api = "PersistentDB#GetBool", run = 20,
        answer = { { "an int 1 read as a bool", function()
            local k = key("i")
            PersistentDB:SetInt(k, 1)
            local back = out(function() return PersistentDB:GetBool(k) end)
            PersistentDB:Delete(k)
            return back
        end } },
        refuse = { { "a key never set", function() return out(function() return PersistentDB:GetBool(KEY .. "never") end) end } },
        limit = getter("SetBool", "GetBool", true),
    },
    { api = "PersistentDB#Set", run = 20,
        answer = {
            { "Set then Get: string, int, float, bool, table", function()
                local got = {}
                for i, v in ipairs({ "s", 7, 0.5, true, { 1, 2 } }) do
                    local k = key("any" .. i)
                    PersistentDB:Set(k, v)
                    got[i] = show(PersistentDB:Get(k)) .. " " .. type(PersistentDB:Get(k))
                    PersistentDB:Delete(k)
                end
                return table.concat(got, "; ")
            end },
            { "Set 7, then CheckExistsTyped as int and as string", function()
                local k = key("typed")
                PersistentDB:Set(k, 7)
                local got = ("%s %s"):format(out(function() return PersistentDB:CheckExistsTyped(k, PersistentDBType.INT) end),
                    out(function() return PersistentDB:CheckExistsTyped(k, PersistentDBType.STRING) end))
                PersistentDB:Delete(k)
                return got
            end },
        },
        refuse = { { "nil", stored(nil) }, { "a function", stored(print) }, { "a userdata, a Vector3", stored(Vector3.new(1, 2, 3)) } },
        limit = setter("Set", 7), at = { 100, 1000 },
    },
    { api = "PersistentDB#Get", run = 20,
        refuse = { { "a key never set", function() return out(function() return PersistentDB:Get(KEY .. "never") end) end } },
        limit = getter("SetString", "Get", "hello"),
        ways = { { what = "one saved int read", ways = {
            { "Get", "PersistentDB#Get", function()
                local k = key("one")
                PersistentDB:SetInt(k, 7)
                return function() return PersistentDB:Get(k) end
            end },
            { "GetInt", "PersistentDB#GetInt", function()
                local k = key("one")
                PersistentDB:SetInt(k, 7)
                return function() return PersistentDB:GetInt(k) end
            end },
            { "kept in Lua after one read", "PersistentDB#Get", function()
                local k = key("one")
                PersistentDB:SetInt(k, 7)
                local kept = PersistentDB:Get(k)
                return function() return kept end
            end },
        } } },
    },
    { api = "PersistentDB#SetStructuredData", run = 20,
        answer = { { "a nested table, back through GetStructuredData", roundTrip("SetStructuredData", "GetStructuredData", FIELDS) },
            { "a list with a hole, {1, nil, 3}", roundTrip("SetStructuredData", "GetStructuredData", { 1, nil, 3 }) },
            { "mixed keys, {1, 2, x = 3}", roundTrip("SetStructuredData", "GetStructuredData", { 1, 2, x = 3 }) } },
        refuse = {
            { "a string, not a table", function()
                return out(function() return PersistentDB:SetStructuredData(key("r"), "x") end)
            end },
            { "a table holding a function", function()
                return out(function() return PersistentDB:SetStructuredData(key("r"), { f = print }) end)
            end },
            { "a table with 1000 entries", function()
                local big = {}
                for i = 1, 1000 do big[i] = { id = i, name = "item " .. i } end
                local k = key("big")
                local ok = PersistentDB:SetStructuredData(k, big)
                local back = PersistentDB:GetStructuredData(k)
                PersistentDB:Delete(k)
                return ("set %s, back %s entries"):format(tostring(ok), back and #back or "nil")
            end },
        },
        limit = setter("SetStructuredData", FIELDS), at = { 10, 100 },
    },
    { api = "PersistentDB#GetStructuredData", run = 20,
        answer = { { "a string key read as a table", function()
            local k = key("s")
            PersistentDB:SetString(k, "x")
            local back = out(function() return PersistentDB:GetStructuredData(k) end)
            PersistentDB:Delete(k)
            return back
        end } },
        refuse = { { "a key never set", function()
            return out(function() return PersistentDB:GetStructuredData(KEY .. "never") end)
        end } },
        limit = getter("SetStructuredData", "GetStructuredData", FIELDS), at = { 10, 100 },
    },
    { api = "PersistentDB#Delete", run = 20,
        answer = { { "Delete a set key, then CheckExists; Delete it again", function()
            local k = key("del")
            PersistentDB:SetInt(k, 1)
            local first = PersistentDB:Delete(k)
            return ("%s; exists %s; again %s"):format(tostring(first), tostring(PersistentDB:CheckExists(k)),
                tostring(PersistentDB:Delete(k)))
        end } },
        refuse = { { "a number key", function() return out(function() return PersistentDB:Delete(5) end) end } },
        limit = function()
            local k = key("del")
            return function(n)
                for _ = 1, n do
                    PersistentDB:SetInt(k, 1)
                    PersistentDB:Delete(k)
                end
            end
        end,
        at = { 1, 10 },
        limitApis = "PersistentDB#SetInt, PersistentDB#Delete",
        limitWhat = "a set and a delete, pairs in one frame",
    },
    { api = "PersistentDB#CheckExists", run = 20,
        answer = { { "a set key, a never set key", function()
            local k = key("ex")
            PersistentDB:SetInt(k, 1)
            local got = ("%s %s"):format(tostring(PersistentDB:CheckExists(k)), tostring(PersistentDB:CheckExists(KEY .. "never")))
            PersistentDB:Delete(k)
            return got
        end } },
        refuse = { { "a number key", function() return out(function() return PersistentDB:CheckExists(5) end) end } },
        limit = getter("SetInt", "CheckExists", 1),
        ways = { { what = "is a setting saved", ways = {
            { "CheckExists", "PersistentDB#CheckExists", function()
                local k = key("ex")
                PersistentDB:SetInt(k, 1)
                return function() return PersistentDB:CheckExists(k) end
            end },
            { "Get, then nil test", "PersistentDB#Get", function()
                local k = key("ex")
                PersistentDB:SetInt(k, 1)
                return function() return PersistentDB:Get(k) ~= nil end
            end },
        } } },
    },
    { api = "PersistentDB#IterateEntries", run = 20,
        answer = {
            { "every entry: what it returns, count, types seen", function()
                local n, kinds = 0, {}
                local got = PersistentDB:IterateEntries(function(_, v)
                    n = n + 1
                    kinds[type(v)] = true
                end)
                local list = {}
                for k in pairs(kinds) do list[#list + 1] = k end
                table.sort(list)
                return ("returns %s; visited %d; %s"):format(plain(got), n, table.concat(list, " "))
            end },
            { "true at the 3rd: visited", function()
                local n = 0
                local got = PersistentDB:IterateEntries(function()
                    n = n + 1
                    return n == 3
                end)
                return ("returns %s; visited %d"):format(plain(got), n)
            end },
        },
        refuse = { { "a number, not a function", function() return out(function() return PersistentDB:IterateEntries(5) end) end } },
        limit = function()
            local function visit() end
            return function(n)
                for _ = 1, n do PersistentDB:IterateEntries(visit) end
            end
        end,
        at = { 1, 10 },
        limitWhat = "walks over every entry in one frame",
    },
}

--
-- config params
--

-- config, param, what the docs say, and a later run
local PARAMS = {
    { "Loc", "FromID", 138056, "CONSTRUCTION_HOUSE_FURNITURE_DBROW", "18480 in the cache", 21 },
    { "NPC", "BURTHORPE_MAN3", nil, "COMBATV2_NPC_ARMOUR", "130 in the docs" },
    { "Obj", "AIDE_SHORTSWORD", nil, "ATTACKRATE", "4 in the docs" },
    { "Quest", "ELEMENTAL_WORKSHOP_II", nil, "QUEST_RELEASE_YEAR", "2006 in the docs" },
    { "Seq", "ARDRAGON_DRAGON_BASIC_ICE_ATTACK", nil, "COMBATV2_ATTACK_SPOTANIM", "2318 in the cache", 21 },
    { "Struct", "BOSS_INSTANCE_STALKER_BOSS", nil, "BOSS_INSTANCE_BOSS_NAME", "a name in the docs" },
    { "MapElement", "DINO_GAME_ICON_1", nil, "MEP_TOOLTIP", "Arcane apoterrasaur in the docs" },
}

local function configOf(p)
    if p[2] == "FromID" then return config[p[1]].FromID(p[3]) end
    return config[p[1]][p[2]]
end

local function paramRows(p)
    local get, has, run = p[1] .. "#GetParamValue", p[1] .. "#HasParam", p[6] or 20
    local param = function() return config.Param[p[4]] end
    local other = function() return config.Param.ATTACKRATE == param() and config.Param.QUEST_RELEASE_YEAR or config.Param.ATTACKRATE end
    return {
        { api = get, run = run,
            answer = {
                { p[4] .. ", " .. p[5], function() return configOf(p):GetParamValue(param()) end },
                { "a param it doesn't have", function() return configOf(p):GetParamValue(other()) end },
            },
            refuse = {
                { "nil", function() return configOf(p):GetParamValue(nil) end },
                { "the param's id, a number", function() return configOf(p):GetParamValue(param().id) end },
            },
            limit = function()
                local c, pr = configOf(p), param()
                return function(n)
                    for _ = 1, n do c:GetParamValue(pr) end
                end
            end,
        },
        { api = has, run = run,
            answer = { { p[4] .. ", then one it doesn't have", function()
                local c = configOf(p)
                return ("%s %s"):format(tostring(c:HasParam(param())), tostring(c:HasParam(other())))
            end } },
            refuse = { { "nil", function() return configOf(p):HasParam(nil) end } },
            limit = function()
                local c, pr = configOf(p), param()
                return function(n)
                    for _ = 1, n do c:HasParam(pr) end
                end
            end,
        },
    }
end

local params = {}
for _, p in ipairs(PARAMS) do
    for _, row in ipairs(paramRows(p)) do params[#params + 1] = row end
end
-- one ways job for them all
params[#params + 1] = { api = "Obj#GetParamValue", run = 20, ways = { { what = "an item's attack rate read 100 times", ways = {
    { "config and param held", "Obj#GetParamValue", function()
        local c, pr = config.Obj.AIDE_SHORTSWORD, config.Param.ATTACKRATE
        return function()
            for _ = 1, 100 do c:GetParamValue(pr) end
        end
    end },
    { "config.Obj.X and config.Param.Y each time", "Obj#GetParamValue", function()
        return function()
            for _ = 1, 100 do config.Obj.AIDE_SHORTSWORD:GetParamValue(config.Param.ATTACKRATE) end
        end
    end },
    { "HasParam, then GetParamValue", "Obj#HasParam, Obj#GetParamValue", function()
        local c, pr = config.Obj.AIDE_SHORTSWORD, config.Param.ATTACKRATE
        return function()
            for _ = 1, 100 do
                if c:HasParam(pr) then c:GetParamValue(pr) end
            end
        end
    end },
    { "read once, kept in Lua", "Obj#GetParamValue", function()
        local kept = config.Obj.AIDE_SHORTSWORD:GetParamValue(config.Param.ATTACKRATE)
        return function()
            for _ = 1, 100 do local _ = kept end
        end
    end },
} } } }

--
-- enums and db rows
--

local tables = {
    { api = "Enum#GetOutputValue", run = 20,
        answer = { { "ORDINAL_ENGLISH for 1, 2, 3, 11, 22", function()
            local e, got = config.Enum.ORDINAL_ENGLISH, {}
            for _, n in ipairs({ 1, 2, 3, 11, 22 }) do got[#got + 1] = n .. "=" .. plain(e:GetOutputValue(n)) end
            return table.concat(got, " ")
        end } },
        refuse = {
            { "an input it lacks, 99999", function() return config.Enum.ORDINAL_ENGLISH:GetOutputValue(99999) end },
            { "a string input", function() return config.Enum.ORDINAL_ENGLISH:GetOutputValue("x") end },
        },
        limit = function()
            local e = config.Enum.ORDINAL_ENGLISH
            return function(n)
                for i = 1, n do e:GetOutputValue(i % 30 + 1) end
            end
        end,
        ways = { { what = "30 ordinals looked up", ways = {
            { "GetOutputValue each", "Enum#GetOutputValue", function()
                local e = config.Enum.ORDINAL_ENGLISH
                return function()
                    for i = 1, 30 do e:GetOutputValue(i) end
                end
            end },
            { "copied to a Lua table once", "Enum#GetOutputValue", function()
                local e, copy = config.Enum.ORDINAL_ENGLISH, {}
                for i = 1, 30 do copy[i] = e:GetOutputValue(i) end
                return function()
                    for i = 1, 30 do local _ = copy[i] end
                end
            end },
        } } },
    },
    { api = "Enum#GetInputValues", run = 20,
        answer = { { "ORDINAL_ENGLISH for \"st\"; HasOutputValue \"st\" and \"zz\"", function()
            local e = config.Enum.ORDINAL_ENGLISH
            return ("%s; %s %s"):format(show(e:GetInputValues("st")), tostring(e:HasOutputValue("st")),
                tostring(e:HasOutputValue("zz")))
        end } },
    },
    { api = "DBRow#GetColumnValues", run = 20,
        answer = { { "INVENT_PERK_LOOTING columns 2 and 9: values, counts, types", function()
            local r = config.DBRow.INVENT_PERK_LOOTING
            return ("%s %s %s; %s %s %s"):format(show(r:GetColumnValues(2)), r:GetColumnValueCount(2),
                show(r:GetColumnValueTypes(2)), show(r:GetColumnValues(9)), r:GetColumnValueCount(9),
                show(r:GetColumnValueTypes(9)))
        end },
            { "INVENT_PERK_TABLE column 2: defaults, has defaults, count, types", function()
                local d = config.DBTable.INVENT_PERK_TABLE
                return ("%s %s %s %s"):format(show(d:GetColumnDefaultValues(2)), tostring(d:GetColumnHasDefaultValues(2)),
                    d:GetColumnValueCount(2), show(d:GetColumnValueTypes(2)))
            end } },
        refuse = { { "column 99", function() return config.DBRow.INVENT_PERK_LOOTING:GetColumnValues(99) end } },
        limit = function()
            local r = config.DBRow.INVENT_PERK_LOOTING
            return function(n)
                for _ = 1, n do r:GetColumnValues(2) end
            end
        end,
    },
}

--
-- the backpack
--

local function pack() return Inventory.Find(config.Inv.INV) end

local function firstItem(inv)
    for _, slot in ipairs(inv:GetSlots()) do
        if slot.obj and slot.count > 0 then return slot.obj end
    end
end

local backpack = {
    { api = "Inv#GetSlot", run = 20,
        answer = {
            { "the backpack: id, slots, used, free; slot 0", function()
                local inv = pack()
                local s = inv:GetSlot(0)
                return ("%d %d %d %d; slot 0 %s x%s"):format(inv.id, inv.slotCount, inv.usedSlotCount, inv.freeSlotCount,
                    out(function() return s.obj and s.obj.id end), out(function() return s.count end))
            end },
        },
        refuse = {
            { "slot -1", function() return out(function() return pack():GetSlot(-1).count end) end },
            { "slot 28", function() return out(function() return pack():GetSlot(28).count end) end },
        },
        limit = function()
            local inv = pack()
            return function(n)
                for i = 1, n do inv:GetSlot(i % 28) end
            end
        end,
    },
    { api = "Inv#GetSlots", run = 20,
        answer = { { "the backpack: how many, the empty ones' obj and count", function()
            local slots, empty = pack():GetSlots(), "none empty"
            for _, s in ipairs(slots) do
                if s.count == 0 then
                    empty = ("obj %s count %s"):format(out(function() return s.obj and s.obj.id end), s.count)
                    break
                end
            end
            return ("%d; %s"):format(#slots, empty)
        end } },
        limit = function()
            local inv = pack()
            return function(n)
                for _ = 1, n do inv:GetSlots() end
            end
        end,
        at = { 100, 1000 },
        ways = { { what = "one item counted in the backpack", ways = {
            { "GetTotal(id)", "Inv#GetTotal", function()
                local inv = pack()
                local obj = firstItem(inv)
                local idOf = obj and obj.id or 995
                return function() return inv:GetTotal(idOf) end
            end },
            { "GetSlots, then added up", "Inv#GetSlots", function()
                local inv = pack()
                local obj = firstItem(inv)
                local idOf = obj and obj.id or 995
                return function()
                    local n = 0
                    for _, s in ipairs(inv:GetSlots()) do
                        if s.obj and s.obj.id == idOf then n = n + s.count end
                    end
                    return n
                end
            end },
            { "GetSlot 28 times, then added up", "Inv#GetSlot", function()
                local inv = pack()
                local obj = firstItem(inv)
                local idOf = obj and obj.id or 995
                return function()
                    local n = 0
                    for i = 0, 27 do
                        local s = inv:GetSlot(i)
                        if s.obj and s.obj.id == idOf then n = n + s.count end
                    end
                    return n
                end
            end },
            { "Inventory.Find each time, then GetTotal", "Inventory.Find, Inv#GetTotal", function()
                local obj = firstItem(pack())
                local idOf = obj and obj.id or 995
                return function() return Inventory.Find(config.Inv.INV):GetTotal(idOf) end
            end },
        } } },
    },
    { api = "Inv#GetTotal", run = 20,
        answer = { { "the first item by id and by config, coins 995", function()
            local inv = pack()
            local obj = firstItem(inv)
            if not obj then return "empty backpack" end
            return ("%s: %d %d; coins %d"):format(obj.name, inv:GetTotal(obj.id), inv:GetTotal(obj), inv:GetTotal(995))
        end } },
        refuse = { { "id -1", function() return pack():GetTotal(-1) end }, { "a string", function() return pack():GetTotal("x") end } },
        limit = function()
            local inv = pack()
            return function(n)
                for _ = 1, n do inv:GetTotal(995) end
            end
        end,
    },
    { api = "Inv#GetCategoryTotal", run = 20,
        answer = { { "the first item's category", function()
            local inv = pack()
            local obj = firstItem(inv)
            if not obj then return "empty backpack" end
            return ("category %d: %d"):format(obj.category, inv:GetCategoryTotal(obj.category))
        end } },
        refuse = { { "category -1", function() return pack():GetCategoryTotal(-1) end } },
        limit = function()
            local inv = pack()
            return function(n)
                for _ = 1, n do inv:GetCategoryTotal(1) end
            end
        end,
    },
    { api = "Inventory.Find", run = 20,
        refuse = { { "an id that isn't an inventory, 99999", function() return out(function() return Inventory.Find(99999) end) end } },
        limit = function()
            local inv = config.Inv.INV
            return function(n)
                for _ = 1, n do Inventory.Find(inv) end
            end
        end,
    },
}

--
-- fonts
--

local LONG = "The quick brown fox jumps over the lazy dog, then naps by the river until the sun goes down"
local TAGGED = "<col=ff0000>Red</col> and plain"

local function font() return config.Font.MUSEO_SANS_15PT_REGULAR end

local fonts = {
    { api = "Font#GetStringWidth", run = 20,
        answer = { { "\"Hello world\", \"\", a tagged string with and without ignoreTags", function()
            local f = font()
            return ("%d %d; %d %d"):format(f:GetStringWidth("Hello world"), f:GetStringWidth(""), f:GetStringWidth(TAGGED, true),
                f:GetStringWidth(TAGGED, false))
        end } },
        refuse = { { "nil", function() return font():GetStringWidth(nil) end }, { "a number, 12345", function() return font():GetStringWidth(12345) end } },
        limit = function()
            local f = font()
            return function(n)
                for _ = 1, n do f:GetStringWidth("Hello world") end
            end
        end,
        ways = { { what = "100 label widths each frame", ways = {
            { "GetStringWidth each", "Font#GetStringWidth", function()
                local f = font()
                return function()
                    for i = 1, 100 do f:GetStringWidth("Item " .. i) end
                end
            end },
            { "kept in a Lua table by text", "Font#GetStringWidth", function()
                local f, cache = font(), {}
                return function()
                    for i = 1, 100 do
                        local text = "Item " .. i
                        cache[text] = cache[text] or f:GetStringWidth(text)
                    end
                end
            end },
            { "config.Font read each time", "Font#GetStringWidth", function()
                return function()
                    for i = 1, 100 do config.Font.MUSEO_SANS_15PT_REGULAR:GetStringWidth("Item " .. i) end
                end
            end },
        } } },
    },
    { api = "Font#GetStringLineCount", run = 20,
        answer = { { "the long line in 100 and 300, no wrapping", function()
            local f = font()
            return ("%d %d %d"):format(f:GetStringLineCount(LONG, 100), f:GetStringLineCount(LONG, 300),
                f:GetStringLineCount(LONG, 100, false, true))
        end } },
        refuse = { { "wrap width 1", function() return font():GetStringLineCount(LONG, 1) end } },
        limit = function()
            local f = font()
            return function(n)
                for _ = 1, n do f:GetStringLineCount(LONG, 100) end
            end
        end,
    },
    { api = "Font#GetStringHeightAndLineCount", run = 20,
        answer = { { "the long line in 100, spacing 0 and 4", function()
            local f = font()
            local h1, n1 = f:GetStringHeightAndLineCount(LONG, 100, 0)
            local h2, n2 = f:GetStringHeightAndLineCount(LONG, 100, 4)
            return ("%d,%d %d,%d"):format(h1, n1, h2, n2)
        end } },
        refuse = { { "negative spacing, -4", function() return font():GetStringHeightAndLineCount(LONG, 100, -4) end } },
        limit = function()
            local f = font()
            return function(n)
                for _ = 1, n do f:GetStringHeightAndLineCount(LONG, 100, 0) end
            end
        end,
    },
    { api = "Font#SplitString", run = 20,
        answer = { { "the long line in 100: lines; line 1 by GetSplitStringLine", function()
            local f = font()
            return ("%s; %q"):format(show(f:SplitString(LONG, 100)), f:GetSplitStringLine(LONG, 1, 100))
        end } },
        refuse = { { "wrap width 1", function() return #font():SplitString("abc def", 1) end } },
        limit = function()
            local f = font()
            return function(n)
                for _ = 1, n do f:SplitString(LONG, 100) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "Font#GetStringWidthMultiline", run = 20,
        answer = { { "the long line in 100 and 300", function()
            local f = font()
            return ("%d %d"):format(f:GetStringWidthMultiline(LONG, 100), f:GetStringWidthMultiline(LONG, 300))
        end } },
        refuse = { { "nil text", function() return font():GetStringWidthMultiline(nil, 100) end } },
        limit = function()
            local f = font()
            return function(n)
                for _ = 1, n do f:GetStringWidthMultiline(LONG, 100) end
            end
        end,
    },
}

data.rows = {}
for _, list in ipairs({ saves, params, tables, backpack, fonts }) do
    table.move(list, 1, #list, #data.rows + 1, data.rows)
end

return data
