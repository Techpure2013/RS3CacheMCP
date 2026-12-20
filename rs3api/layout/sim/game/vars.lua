-- var.*, quest state, progress and db tables
local S = ...
local clientMod, playerAchievements, DATA, standIn, config, game, CONFIG, paramMethods, typeMembers, configApi, c_live =
    S.clientMod, S.playerAchievements, S.DATA, S.standIn, S.config, S.game, S.CONFIG, S.paramMethods, S.typeMembers, S.configApi, S.c_live

-- var.* with varbits off their base
local VAR_DOMAINS = { VarPlayer = true, VarClient = true }
local varValues = { VarPlayer = {}, VarClient = {} }
-- a quest's progress var, harvested off the live client (questvars.py)
function clientMod.questVarOf(cid)
    if clientMod.QUEST_VARS == nil then
        local ok, d = pcall(dofile, CONFIG .. "QuestVars.lua")
        clientMod.QUEST_VARS = ok and d or {}
    end
    return clientMod.QUEST_VARS[cid]
end
clientMod.VAR_READS = { n = 0, first = {}, last = {}, row = {} }
clientMod.LOADED = {}
-- each var's ValueType name, from the cache's names
local function varTypes(domain)
    local types = {}
    local f = io.open(DATA .. "names/Vars - " .. domain .. ".csv", "r")
        or io.open(DATA .. "names/Vars - " .. domain .. " (1).csv", "r")
    if f == nil then return types end
    for line in f:lines() do
        local n, vt = line:match("^(%-?%d+),[^,]*,([%u_]+)")
        if n then types[math.tointeger(tonumber(n))] = vt end
    end
    f:close()
    return types
end

-- value by ValueType [docs]
local CONFIG_VALUE = { OBJ = "Obj", NPC = "NPC", LOC = "Loc", STRUCT = "Struct", ENUM = "Enum",
    DBROW = "DBRow", INV = "Inv", QUEST = "Quest" }
local function typedValue(vt, raw)
    if type(raw) ~= "number" then
        return raw
    elseif CONFIG_VALUE[vt] then
        return config[CONFIG_VALUE[vt]].FromID(raw)
    elseif vt == "BOOLEAN" then
        return raw ~= 0
    elseif vt == "STRING" then
        -- [inferred] no string values in the sim
        return ""
    end
    return raw
end

-- typed config params [docs]
local paramTypes
local function paramId(param)
    return type(param) == "number" and param or param.id
end
paramMethods.HasParam = function(self, param)
    return self.params[paramId(param)] ~= nil
end
-- [inferred] nil when absent, default unknown
paramMethods.GetParamValue = function(self, param)
    local pid = paramId(param)
    local raw = self.params[pid]
    if raw == nil then return nil end
    paramTypes = paramTypes or varTypes("Param")
    return typedValue(paramTypes[pid], raw)
end

-- quest state from the player's vars [docs]
local function questValue(q)
    local v = q and game.var.VarPlayer.FromID(q.varId)
    return v and v.value or 0
end
local function method(fn) return function() return fn end end
typeMembers.Quest = {
    masterQuestVars = function(_, r)
        local q = r.questVar
        if q == nil then return {} end
        local m = { varPlayer = game.var.VarPlayer.FromID(q.varId), startState = q.startState, endState = q.endState }
        clientMod.USERDATA[m] = true
        return { m }
    end,
    hasStartedQuest = function(_, r) local q = r.questVar; return q ~= nil and questValue(q) >= q.startState end,
    hasFinishedQuest = function(_, r) local q = r.questVar; return q ~= nil and questValue(q) >= q.endState end,
    -- harvested off the live client [questvars.py]
    preReqQuests = function(_, r)
        local out = {}
        for i, qid in ipairs(r.preReqIds or {}) do out[i] = config.Quest.FromID(qid) end
        return out
    end,
    preReqSkills = function(_, r)
        local out, skills = {}, getmetatable(game.SkillType).__index
        for i, pair in ipairs(r.preReqSkillPairs or {}) do
            local skill = pair[1]
            for _, v in pairs(skills) do
                if v == pair[1] or (type(v) == "table" and v.id == pair[1]) then skill = v break end
            end
            out[i] = { skillType = skill, minimumLevel = pair[2] }
            clientMod.USERDATA[out[i]] = true
        end
        return out
    end,
}
-- progress from the profile [docs]
typeMembers.Achievement = {
    progress = function(h) return playerAchievements[h.id] or 0 end,
    tallyProgress = function() return -1 end,
}
local function sameValue(a, b)
    if type(a) == "table" and type(b) == "table" then return a.id == b.id end
    return a == b
end
typeMembers.Enum = {
    GetOutputValue = method(function(h, input)
        for _, pair in ipairs(h.__row.values or {}) do
            if sameValue(pair[1], input) then return pair[2] end
        end
        return nil
    end),
    HasOutputValue = method(function(h, out)
        for _, pair in ipairs(h.__row.values or {}) do
            if sameValue(pair[2], out) then return true end
        end
        return false
    end),
    GetInputValues = method(function(h, out)
        local found = {}
        for _, pair in ipairs(h.__row.values or {}) do
            if sameValue(pair[2], out) then found[#found + 1] = pair[1] end
        end
        return found
    end),
}
-- [docs] 1-indexed columns; [inferred] tuples flattened in order
local VALUE_TYPE_NAME = {}
local function columnOf(h, index)
    return (h.__row.columns or {})[index - 1]
end
typeMembers.DBRow = {
    ownerDBTable = function(_, r) return r.tableID and config.DBTable.FromID(r.tableID) end,
    GetColumnValues = method(function(h, index)
        local col = columnOf(h, index)
        if col == nil then return {} end
        if next(VALUE_TYPE_NAME) == nil then
            for name, v in pairs(getmetatable(game.ValueType).__index) do VALUE_TYPE_NAME[v] = name end
        end
        local out = {}
        for _, tuple in ipairs(col.values) do
            for n, raw in ipairs(tuple) do
                out[#out + 1] = typedValue(VALUE_TYPE_NAME[col.types[n]], raw)
            end
        end
        return out
    end),
    GetColumnValueCount = method(function(h, index)
        local col = columnOf(h, index)
        return col and #col.values or 0
    end),
    GetColumnValueTypes = method(function(h, index)
        local col = columnOf(h, index)
        return col and col.types or {}
    end),
}

local function varApi(domain, data)
    local rows = configApi(domain, data)
    local types = varTypes(domain)
    local meta = {}
    clientMod.USERDATA_META[meta] = true
    local function handle(cid)
        local row = rows.FromID(cid)
        if row == nil then return nil end
        return setmetatable({ __row = row }, meta)
    end
    meta.__index = function(h, k)
        local row = rawget(h, "__row")
        if k == "value" then
            local reads = clientMod.VAR_READS
            -- the plugin's own reads only
            if reads and c_live() ~= nil and c_live():_isPluginSource(debug.getinfo(2, "S").source) then
                local key = domain .. ":" .. row.id
                reads.n = reads.n + 1
                if reads.first[key] == nil then reads.first[key], reads.row[key] = reads.n, { domain = domain, row = row } end
                reads.last[key] = reads.n
            end
            if row.isVarBit then
                return ((varValues[domain][row.baseId] or 0) & row.varBitMask) >> row.shift
            end
            -- [inferred] an unset coord is -1
            local unset = types[row.id] == "COORDGRID" and -1 or 0
            return typedValue(types[row.id], varValues[domain][row.id] or unset)
        elseif k == "valueType" then
            return game.ValueType[types[row.id] or "INTEGER"]
        elseif k == "baseVar" then
            return row.isVarBit and handle(row.baseId) or nil
        end
        return row[k]
    end
    meta.__eq = function(a, b)
        local ra, rb = rawget(a, "__row"), rawget(b, "__row")
        return ra ~= nil and rb ~= nil and ra.id == rb.id
    end
    return setmetatable({ FromID = handle }, { __index = function(_, key) return handle(data.byName[key]) end })
end
game.var = setmetatable({}, {
    __index = function(t, domain)
        local ok, data = false, nil
        if VAR_DOMAINS[domain] then ok, data = pcall(dofile, CONFIG .. domain .. ".lua") end
        local v = ok and data and varApi(domain, data) or standIn("var." .. domain)
        rawset(t, domain, v)
        return v
    end,
})


return { VAR_DOMAINS = VAR_DOMAINS, varValues = varValues, method = method }
