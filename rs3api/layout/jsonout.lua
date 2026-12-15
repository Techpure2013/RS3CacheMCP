-- Plain tables to JSON, for the trace pass

local jsonout = {}

local ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function str(s)
    return '"' .. s:gsub('[%c"\\]', function(ch)
        return ESC[ch] or string.format("\\u%04x", ch:byte())
    end) .. '"'
end

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if math.type(k) ~= "integer" or k < 1 then return false end
        n = n + 1
    end
    return n == #t
end

local function encode(v, seen)
    local t = type(v)
    if t == "string" then
        return str(v)
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        return math.type(v) == "integer" and tostring(v) or string.format("%.6g", v)
    elseif t == "boolean" then
        return tostring(v)
    elseif t == "table" then
        if seen[v] then return "null" end
        seen[v] = true
        local parts = {}
        if isArray(v) then
            for i = 1, #v do parts[i] = encode(v[i], seen) end
            seen[v] = nil
            return "[" .. table.concat(parts, ",") .. "]"
        end
        for k, x in pairs(v) do
            parts[#parts + 1] = str(tostring(k)) .. ":" .. encode(x, seen)
        end
        seen[v] = nil
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "null"
end

function jsonout.encode(v)
    return encode(v, {})
end

return jsonout
