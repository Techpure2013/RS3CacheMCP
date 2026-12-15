-- What a plugin's own source listens for: game messages, var names, hotkeys

local vocab = {}

local ITEM = "3 x Dragon bones"

local function lua_files(dir)
    local out = {}
    local list = io.popen('dir /b /s "' .. dir:gsub("/", "\\") .. '*.lua" 2>nul')
    for path in list:lines() do
        local low = path:lower()
        if not low:find("[\\/]tests?[\\/]") then out[#out + 1] = path end
    end
    list:close()
    return out
end

-- double-quoted strings, comments dropped first
local function literals(text)
    local out = {}
    local code = text:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", "")
    for s in code:gmatch('"([^"\n\\]+)"') do out[#out + 1] = s end
    return out
end

-- reads like something the game prints
local function messageLike(s)
    return #s >= 8 and s:find("^%u") ~= nil and s:find(" ") ~= nil and s:find("[%a][%a]") ~= nil
        and s:find("[/\\_=<>{}]") == nil
end

-- a pattern's plain prefix
local function patternText(s)
    if not s:find("[%%%(%[%^%$]") then return nil end
    local plain = s:gsub("^%^", ""):gsub("%%(%p)", "%1"):match("^([%w ,:;!'%.%-]+)")
    if plain and #plain >= 6 and plain:find(" ") then return plain end
    return nil
end

-- integer constants: NAME = 12
local function constants(text, into)
    local code = text:gsub("%-%-[^\n]*", "")
    for name, n in code:gmatch("([%a_][%w_%.]*)%s*=%s*(%-?%d+)%f[^%w%.]") do
        local last = name:match("([%w_]+)$")
        if last and last:find("^%u[%u%d_]*$") then
            into[#into + 1] = { name = last, value = math.tointeger(tonumber(n)) }
        end
    end
end

-- long words of a name
local function words(name)
    local out = {}
    for w in name:gmatch("[%u%d]+") do
        if #w >= 4 then out[w] = true end
    end
    return out
end

--- Everything the plugin's source names, by kind
function vocab.scan(dir, isVar)
    local chat, seenChat, vars, seenVar, keys, seenKey = {}, {}, {}, {}, {}, {}
    local consts = {}
    local function addChat(s)
        if not seenChat[s] then
            seenChat[s] = true
            chat[#chat + 1] = s
        end
    end
    for _, path in ipairs(lua_files(dir)) do
        local f = io.open(path, "r")
        local text = f and f:read("a") or ""
        if f then f:close() end
        for _, s in ipairs(literals(text)) do
            local base = messageLike(s) and s or patternText(s)
            if base then
                addChat(base)
                addChat(base .. (base:find("[:%.]%s*$") and " " or ": ") .. ITEM)
                addChat("[12:34:56] " .. base)
            end
            local domain = s:find("^%u[%u%d_]+$") and #s >= 4 and isVar(s)
            if domain and not seenVar[s] then
                seenVar[s] = true
                vars[#vars + 1] = { domain = domain, name = s }
            end
        end
        for k in text:gmatch("GameKey%.([%u%d_]+)") do
            if not seenKey[k] then
                seenKey[k] = true
                keys[#keys + 1] = k
            end
        end
        constants(text, consts)
    end
    -- values from same-word constants
    for _, v in ipairs(vars) do
        local mine, seen = words(v.name), {}
        v.values = {}
        for _, k in ipairs(consts) do
            if k.value and not seen[k.value] and #v.values < 40 then
                for w in pairs(words(k.name)) do
                    if mine[w] then
                        seen[k.value] = true
                        v.values[#v.values + 1] = k.value
                        break
                    end
                end
            end
        end
    end
    return { chat = chat, vars = vars, keys = keys }
end

return vocab
