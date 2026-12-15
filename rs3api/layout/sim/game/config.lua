-- config.*, from the cache database through configdump.py
local S = ...
local clientMod, DATA, standIn, id, config, game, c_live =
    S.clientMod, S.DATA, S.standIn, S.id, S.config, S.game, S.c_live

-- config.*, from the cache database through configdump.py
--

local CONFIG = DATA .. "client/config/"
local CONFIG_TYPES = {
    Obj = true, NPC = true, Enum = true, Quest = true, Inv = true, Loc = true, Struct = true, DBRow = true,
    Param = true, Seq = true, SpotAnim = true, Achievement = true, BaseAnimSet = true, DBTable = true,
}
local missingField = {}

-- config handles over shared rows
-- HasParam, GetParamValue: filled below
local paramMethods = {}
-- per-type config members
local typeMembers = {}

local function configApi(t, data)
    -- model memory, rebuilt when dropped
    local rows = setmetatable({}, { __mode = "v" })
    local function build(cid)
        local o = load("return " .. data.rows[cid])()
        if t == "Quest" then
            local x = clientMod.questVarOf(cid)
            o.questVar = x and x.varId and x or nil
            o.preReqIds, o.preReqSkillPairs = x and x.pre, x and x.skills
        end
        for _, pair in ipairs(o.values or {}) do
            local v = pair[2]
            if type(v) == "table" and v.__ref then
                local ref = config[v.__ref].FromID(v.id)
                if ref == nil then
                    c_live():_unknown(("config.%s %d named by an enum, not in the exported data"):format(v.__ref, v.id))
                    ref = { id = v.id, typeName = v.__ref, configName = v.__ref:upper() .. "_" .. v.id,
                        name = v.__ref .. " " .. v.id }
                end
                pair[2] = ref
            end
        end
        return o
    end
    local function row(cid)
        local r = rows[cid]
        if r == nil then
            r = c_live():asModel(build, cid)
            rows[cid] = r
        end
        return r
    end
    local handleMeta = {
        __index = function(h, k)
            if paramMethods[k] then return paramMethods[k] end
            if k == "__row" then return row(rawget(h, "__id")) end
            local member = typeMembers[t] and typeMembers[t][k]
            if member then return member(h, row(rawget(h, "__id"))) end
            local v = row(rawget(h, "__id"))[k]
            if v == nil then
                local byType = missingField[t] or {}
                missingField[t] = byType
                byType[k] = (byType[k] or 0) + 1
            end
            return v
        end,
        __newindex = function() end,
        __eq = function(a, b)
            local ia = rawget(a, "__id")
            return ia ~= nil and ia == rawget(b, "__id")
        end,
        -- [played] config.Obj.COINS(995)
        __tostring = function(h)
            local id = rawget(h, "__id")
            return ("config.%s.%s(%d)"):format(t, tostring(row(id).configName), id)
        end,
    }
    clientMod.USERDATA_META[handleMeta] = true
    -- named but not exported: a stand-in
    local named
    local function object(cid)
        if cid == nil then return nil end
        if data.rows[cid] == nil then
            if named == nil then
                named = {}
                local list = id[t]
                if type(list) == "table" then
                    for i, nm in pairs(list) do named[i] = nm end
                end
            end
            local nm = named[cid]
            if nm == nil then return nil end
            -- category -1: the export's value for none [inferred]
            data.rows[cid] = ("{id=%d,configName=%q,typeName=%q,name=%q%s}"):format(cid, nm, t, nm,
                t == "Obj" and ",category=-1" or "")
            c_live():_unknown(("config.%s ids in the name lists, not in the exported data"):format(t))
        end
        return setmetatable({ __id = cid }, handleMeta)
    end
    -- [played] pairs yields id, config
    local ids
    return setmetatable({ FromID = object }, {
        __index = function(_, key)
            return object(data.byName[key])
        end,
        __pairs = function()
            if ids == nil then
                ids = {}
                for id in pairs(data.rows) do ids[#ids + 1] = id end
                table.sort(ids)
            end
            local n = 0
            return function()
                n = n + 1
                local id = ids[n]
                if id == nil then return nil end
                return id, object(id)
            end
        end,
    })
end

config = setmetatable({}, {
    __index = function(t, k)
        local ok, data = false, nil
        if CONFIG_TYPES[k] then ok, data = pcall(dofile, CONFIG .. k .. ".lua") end
        local v = ok and data and configApi(k, data) or standIn("config." .. k)
        rawset(t, k, v)
        return v
    end,
})
game.config = config


return { CONFIG = CONFIG, CONFIG_TYPES = CONFIG_TYPES, missingField = missingField, paramMethods = paramMethods, typeMembers = typeMembers, configApi = configApi, config = config }
