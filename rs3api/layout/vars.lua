-- Player vars the way the client serves them
--
-- A varbit is bits of a base varp; only the base moves on the wire. The server side sets values,
-- the client side reads var.VarPlayer[name].value, already masked for a varbit, and a changed
-- base is announced with VarTransmit {var = {id, configName}, oldValue, newValue}. Transmits go
-- after ServerLogic: 11 of 11 in qd tickprobe, 2026-09-25.

local vars = {}

local bits, bases = {}, {}
local values, sent = {}, {}
local changed, order = {}, {}
local extra = {}

-- names by cache id, varbits and base varps
local bitByRaw, baseByRaw = {}, {}

--- Layouts from rs3api.layout.vardefs
function vars.load(defs)
    for _, d in ipairs(defs) do
        bits[d.name] = d
        bases[d.baseName] = bases[d.baseName] or { id = d.base, name = d.baseName }
        values[d.base] = values[d.base] or 0
        sent[d.base] = sent[d.base] or 0
        -- the api's id is -(cache id + 1)
        bitByRaw[-d.id - 1] = d.name
        baseByRaw[d.base] = d.baseName
    end
end

--- A varbit's name by its cache id
function vars.varbitName(raw)
    return bitByRaw[raw]
end

--- A base varp's name by its cache id
function vars.varpName(raw)
    return baseByRaw[raw]
end

--- A var the scenario answers itself, like the clock
function vars.fixed(name, get)
    extra[name] = get
end

local function baseOf(name)
    local b = bits[name]
    if b then
        return b.base, b
    end
    local base = bases[name]
    if base then
        return base.id, nil
    end
    return nil
end

--- The server's value, set now and sent on the next transmit
function vars.set(name, v)
    local base, b = baseOf(name)
    assert(base, "no layout for " .. tostring(name))
    local now = values[base]
    if b then
        now = (now & ~b.mask) | ((v << b.shift) & b.mask)
    else
        now = v
    end
    if now ~= values[base] then
        values[base] = now
        if not changed[base] then
            changed[base] = true
            order[#order + 1] = base
        end
    end
end

--- The server's value
function vars.get(name)
    local base, b = baseOf(name)
    if not base then
        return nil
    end
    local now = values[base]
    return b and ((now & b.mask) >> b.shift) or now
end

-- what the client holds, which lags the server until a transmit
local function seen(name)
    local base, b = baseOf(name)
    if not base then
        return nil
    end
    local now = sent[base]
    return b and ((now & b.mask) >> b.shift) or now
end

--- What the client holds now
function vars.client(name)
    if extra[name] then
        return extra[name]()
    end
    return seen(name)
end

--- Every var name it knows
function vars.names()
    local out = {}
    for name in pairs(bits) do
        out[#out + 1] = name
    end
    for name in pairs(bases) do
        out[#out + 1] = name
    end
    for name in pairs(extra) do
        out[#out + 1] = name
    end
    table.sort(out)
    return out
end

local function nameOfBase(id)
    for name, base in pairs(bases) do
        if base.id == id then
            return name
        end
    end
end

--- Send every changed base, in the order it first changed
function vars.transmit(fire)
    local due = order
    order, changed = {}, {}
    for _, base in ipairs(due) do
        local old = sent[base]
        sent[base] = values[base]
        fire({ var = { id = base, configName = nameOfBase(base) }, oldValue = old, newValue = values[base] })
    end
    return #due
end

--- The client's var.VarPlayer
function vars.install()
    local VarPlayer = setmetatable({}, { __index = function(_, name)
        if extra[name] then
            return { configName = name, value = extra[name]() }
        end
        local base, b = baseOf(name)
        if not base then
            return nil
        end
        return { id = b and b.id or base, configName = name, value = seen(name), isVarBit = b ~= nil,
            baseVar = b and { id = base, configName = b.baseName } or nil,
            varBitMask = b and b.mask or nil }
    end })
    _G.var = { VarPlayer = VarPlayer }
end

return vars
