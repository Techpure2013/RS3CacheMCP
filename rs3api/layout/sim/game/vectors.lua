-- vectors [docs math/vector]
local S = ...
local clientMod =
    S.clientMod

-- vectors [docs math/vector]
local vectorKinds = {}
local VECTOR_ALIAS = { u = "x", v = "y", r = "x", g = "y", b = "z", a = "w" }
-- [played] KB a vector, runs 3 and 6; Vector2 [inferred]
local VECTOR_KB = { [2] = 0.126, [3] = 0.144, [4] = 0.162 }
local function vector(fields)
    local n, kind, methods, meta = #fields, {}, {}, {}
    vectorKinds[n] = kind
    local function make(values)
        local v = {}
        for i, f in ipairs(fields) do v[f] = values[i] or 0 end
        clientMod.USERDATA[v] = true
        return setmetatable(v, meta)
    end
    local function map(a, b, op)
        local out = {}
        for i, f in ipairs(fields) do
            out[i] = op(type(a) == "number" and a or a[f], type(b) == "number" and b or b[f])
        end
        return make(out)
    end
    local function dot(a, b)
        local s = 0
        for _, f in ipairs(fields) do s = s + a[f] * b[f] end
        return s
    end
    local function build(...)
        local count, args = select("#", ...), { ... }
        if count == 1 then
            for i = 2, n do args[i] = args[1] end
        end
        return make(args)
    end
    kind.new = function(...)
        if clientMod.made == nil then return build(...) end
        return clientMod.made(VECTOR_KB[n], build, ...)
    end
    methods.Abs = function(v) return map(v, 0, function(x) return math.abs(x) end) end
    methods.Ceil = function(v) return map(v, 0, function(x) return math.ceil(x) end) end
    methods.Floor = function(v) return map(v, 0, function(x) return math.floor(x) end) end
    methods.Dot = dot
    methods.Max = function(v, o) return map(v, o, math.max) end
    methods.Min = function(v, o) return map(v, o, math.min) end
    methods.Normalise = function(v)
        local len = math.sqrt(dot(v, v))
        return map(v, len, function(x, l) return l > 0 and x / l or 0 end)
    end
    methods.NormaliseSafe = function(v, fallback)
        if dot(v, v) == 0 then return fallback end
        return methods.Normalise(v)
    end
    if n == 3 then
        methods.Cross = function(a, b)
            return make({ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x })
        end
        methods.Reflect = function(v, normal)
            local d = 2 * dot(v, normal)
            return map(v, normal, function(x, nx) return x - d * nx end)
        end
    end
    meta.__index = function(v, k)
        local alias = VECTOR_ALIAS[k]
        if alias ~= nil and rawget(v, alias) ~= nil then return rawget(v, alias) end
        if k == "lengthSq" then return dot(v, v) end
        if k == "length" then return math.sqrt(dot(v, v)) end
        if k == "invLength" then return 1 / math.sqrt(dot(v, v)) end
        if k == "isNormal" then return math.abs(dot(v, v) - 1) < 1e-6 end
        if n == 4 and (k == "rgb" or k == "xyz") then return vectorKinds[3].new(v.x, v.y, v.z) end
        if n == 4 and k == "xy" then return vectorKinds[2].new(v.x, v.y) end
        if n == 4 and k == "zw" then return vectorKinds[2].new(v.z, v.w) end
        return methods[k]
    end
    meta.__newindex = function(v, k, value)
        rawset(v, VECTOR_ALIAS[k] or k, value)
    end
    meta.__add = function(a, b) return map(a, b, function(x, y) return x + y end) end
    meta.__sub = function(a, b) return map(a, b, function(x, y) return x - y end) end
    meta.__mul = function(a, b) return map(a, b, function(x, y) return x * y end) end
    meta.__div = function(a, b) return map(a, b, function(x, y) return x / y end) end
    meta.__unm = function(a) return map(a, -1, function(x, y) return x * y end) end
    meta.__eq = function(a, b)
        for _, f in ipairs(fields) do
            if a[f] ~= b[f] then return false end
        end
        return true
    end
    clientMod.USERDATA_META[meta] = true
    return kind
end


return { vector = vector }
