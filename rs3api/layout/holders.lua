-- What keeps a Lua object alive: a breadth-first walk from the roots,
-- skipping weak references, the way the collector marks.

local holders = {}

local function weakness(t)
    local mt = getmetatable(t)
    local mode = type(mt) == "table" and rawget(mt, "__mode") or ""
    return mode:find("k") ~= nil, mode:find("v") ~= nil
end

-- caller-set extra edge
holders.through = nil

-- strong references out, into reused arrays: value, kind, key; returns the count
local V, KIND, KEY = {}, {}, {}
local function edges(obj)
    local n, kind = 0, type(obj)
    if holders.through then
        local to, how = holders.through(obj)
        if to ~= nil then n = 1; V[1], KIND[1], KEY[1] = to, "through", how end
    end
    if kind == "table" then
        local weakK, weakV = weakness(obj)
        for k, v in next, obj do
            local plainKey = type(k) == "string" or type(k) == "number" or type(k) == "boolean"
            if not weakK and not plainKey then
                n = n + 1; V[n], KIND[n], KEY[n] = k, "key", k
            end
            -- ephemeron: value lives with its key
            if not weakV and not (weakK and not plainKey) then
                n = n + 1; V[n], KIND[n], KEY[n] = v, "value", k
            end
        end
        local mt = getmetatable(obj)
        if mt then n = n + 1; V[n], KIND[n], KEY[n] = mt, "metatable", false end
    elseif kind == "function" then
        for i = 1, 255 do
            local name, v = debug.getupvalue(obj, i)
            if name == nil then break end
            n = n + 1; V[n], KIND[n], KEY[n] = v, "upvalue", name
        end
    elseif kind == "userdata" then
        local mt = getmetatable(obj)
        if mt then n = n + 1; V[n], KIND[n], KEY[n] = mt, "metatable", false end
    end
    return n
end

-- an edge's label, built only when shown
local function label(kind, key)
    if kind == "value" then return "[" .. tostring(key) .. "]" end
    if kind == "upvalue" then return "upvalue " .. key end
    if kind == "through" or kind == "root" then return key end
    return kind
end

-- the walks run with the collector on; the client keeps it stopped between calls
local function collecting(fn)
    return function(...)
        local was = collectgarbage("isrunning")
        collectgarbage("restart")
        local r = table.pack(fn(...))
        if not was then collectgarbage("stop") end
        return table.unpack(r, 1, r.n)
    end
end

local function collectable(v)
    local kind = type(v)
    return kind == "table" or kind == "function" or kind == "userdata"
end

--- Shortest path from any root to any target
---@param roots table list of { obj, label }
---@param targets table set of objects
---@param blocked table set of "from->to" edges to skip, keyed by tostring pair
---@return table? path list of { obj, how }
holders.path = collecting(function(roots, targets, blocked)
    local from, kindOf, keyOf, queue, head = {}, {}, {}, {}, 1
    for _, r in ipairs(roots) do
        if collectable(r[1]) and kindOf[r[1]] == nil then
            kindOf[r[1]], keyOf[r[1]] = "root", r[2]
            queue[#queue + 1] = r[1]
        end
    end
    while head <= #queue do
        local obj = queue[head]
        head = head + 1
        if targets[obj] then
            local path = {}
            while obj do
                table.insert(path, 1, { obj = obj, how = label(kindOf[obj], keyOf[obj]) })
                obj = from[obj]
            end
            return path
        end
        local cut = blocked[obj]
        for i = 1, edges(obj) do
            local v = V[i]
            if collectable(v) and kindOf[v] == nil and not (cut and cut[v]) then
                from[v], kindOf[v], keyOf[v] = obj, KIND[i], KEY[i]
                queue[#queue + 1] = v
            end
        end
    end
    return nil
end)

--- Distinct holder paths, one per crossing into `owned`
---@param roots table
---@param targets table
---@param owned fun(obj: any): boolean true for objects that belong to the held plugin
---@param limit integer?
---@return table paths
function holders.all(roots, targets, owned, limit)
    local blocked, found = {}, {}
    for _ = 1, limit or 20 do
        local path = holders.path(roots, targets, blocked)
        if path == nil then break end
        found[#found + 1] = path
        local cut = #path
        for i = 2, #path do
            if owned(path[i].obj) then
                cut = i
                break
            end
        end
        local from, to = path[cut - 1] and path[cut - 1].obj, path[cut].obj
        if from == nil then break end
        blocked[from] = blocked[from] or {}
        blocked[from][to] = true
    end
    return found
end

-- rough Lua 5.4 sizes
local function bytes(v)
    local kind = type(v)
    if kind == "string" then return 24 + #v end
    if kind == "table" then
        local n = 0
        for _ in next, v do n = n + 1 end
        return 56 + 32 * n
    end
    if kind == "function" then return 40 + 16 * (debug.getinfo(v, "u").nups or 0) end
    return 40
end

--- Bytes held under each path
---@param roots table list of { obj, label }
---@param depth integer
---@return table byPath path -> { n, bytes }
holders.census = collecting(function(roots, depth)
    local prefix, queue, head, out = {}, {}, 1, {}
    local function reach(v, path)
        if prefix[v] ~= nil or (type(v) ~= "string" and not collectable(v)) then return end
        prefix[v] = path
        local s = out[path] or { n = 0, bytes = 0 }
        out[path] = s
        s.n, s.bytes = s.n + 1, s.bytes + bytes(v)
        queue[#queue + 1] = v
    end
    local hops = {}
    for _, r in ipairs(roots) do
        reach(r[1], r[2])
        hops[r[1]] = 0
    end
    while head <= #queue do
        local obj = queue[head]
        head = head + 1
        if type(obj) ~= "string" then
            local n = edges(obj)
            if type(obj) == "table" then
                for k in next, obj do
                    if type(k) == "string" then n = n + 1; V[n], KIND[n], KEY[n] = k, "key", k end
                end
            end
            local here = hops[obj] or depth
            local deeper = here < depth
            for i = 1, n do
                local v = V[i]
                if v ~= nil and prefix[v] == nil and (type(v) == "string" or collectable(v)) then
                    reach(v, deeper and (prefix[obj] .. " " .. label(KIND[i], KEY[i])) or prefix[obj])
                    hops[v] = deeper and here + 1 or depth
                end
            end
        end
    end
    return out
end)

--- Paths that grew between two censuses, largest first
function holders.grew(before, after, top)
    local rows = {}
    for path, s in pairs(after) do
        local b = before[path] or { n = 0, bytes = 0 }
        if s.bytes - b.bytes > 0 then
            rows[#rows + 1] = { path = path, bytes = s.bytes - b.bytes, n = s.n - b.n }
        end
    end
    table.sort(rows, function(a, b) return a.bytes > b.bytes end)
    for i = #rows, (top or 10) + 1, -1 do rows[i] = nil end
    return rows
end

return holders
