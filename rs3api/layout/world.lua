-- The rest of the client a panel touches at load.
--
-- world.start(opts) installs uifake plus id, Plugin, PersistentDB, Event, Mouse and log, loads
-- the real PrettyUI, and hands back the game area. world.tick() fires one logic tick.

local world = {}

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local check = dofile(HERE .. "check.lua")
local fake = check.fake
world.check = check
world.fake = fake
world.input = dofile(HERE .. "input.lua")

world.PRETTYUI = os.getenv("RS3_PRETTYUI") or "C:/Users/Techp/RS3Plugins/prettyui/"

-- the client's sprite names, when dumped
local okIds, spriteIds = pcall(dofile, HERE .. "spriteids.lua")
if not okIds then
    spriteIds = {}
end

-- anything, callable, numbers where numbers go
local function anything(name)
    return setmetatable({}, {
        __index = function(t, k)
            local v = anything(name .. "." .. tostring(k))
            rawset(t, k, v)
            return v
        end,
        __call = function() return nil end,
        __tostring = function() return name end,
    })
end

local handlers = {}
world.log = {}
world.db = {}

local function channel(name)
    return {
        Subscribe = function(ref, fn) handlers[name .. ":" .. ref] = fn end,
        Unsubscribe = function(ref) handlers[name .. ":" .. ref] = nil end,
    }
end

--- Fire one event tick
function world.tick(t, name)
    name = name or "Logic"
    local due = {}
    for key, fn in pairs(handlers) do
        if key:sub(1, #name + 1) == name .. ":" then
            due[#due + 1] = fn
        end
    end
    for _, fn in ipairs(due) do
        fn({ logicTick = t or 0, tick = t or 0 })
    end
end

--- Fire any event with its own payload
function world.fire(name, payload)
    local due = {}
    for key, fn in pairs(handlers) do
        if key:sub(1, #name + 1) == name .. ":" then
            due[#due + 1] = fn
        end
    end
    for _, fn in ipairs(due) do
        fn(payload)
    end
end

--- Fire Event.ServerLogic, which carries nothing
function world.serverTick()
    local due = {}
    for key, fn in pairs(handlers) do
        if key:sub(1, 12) == "ServerLogic:" then
            due[#due + 1] = fn
        end
    end
    for _, fn in ipairs(due) do
        fn()
    end
end

-- props the page draws with
local DRAWN = { "content", "font", "rgba", "rgb", "alpha", "alignHorizontal", "alignVertical", "maxLines",
    "isShadowed", "sprite", "spriteID", "isTiling", "isFlippedHorizontally", "isFlippedVertical", "fill",
    "associatedObjectID", "associatedObjectQuantity", "associatedObjectQuantityMode", "lineSpacing",
    "emptyText", "emptyTextRGBA", "label", "stylesheetID", "outlineThickness" }

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function jsonString(s)
    return '"' .. s:gsub('[%c"\\]', function(ch)
        return ESCAPES[ch] or string.format("\\u%04x", ch:byte())
    end) .. '"'
end

local function json(v)
    local t = type(v)
    if t == "table" then
        if #v > 0 or next(v) == nil then
            local parts = {}
            for i, x in ipairs(v) do
                parts[i] = json(x)
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local parts = {}
        for k, x in pairs(v) do
            parts[#parts + 1] = jsonString(tostring(k)) .. ":" .. json(x)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    elseif t == "string" then
        return jsonString(v)
    elseif t == "number" then
        return v == math.floor(v) and string.format("%d", v) or tostring(v)
    elseif t == "boolean" then
        return tostring(v)
    end
    return "null"
end

-- hook names by id
local hookNames = nil

local function hooksOf(c)
    if hookNames == nil then
        hookNames = {}
        for name, id in pairs(ui.Hook or {}) do
            hookNames[id] = name
        end
    end
    local out = {}
    for id, list in pairs(c._hooks) do
        if type(list) ~= "table" or next(list) ~= nil then
            out[#out + 1] = hookNames[id] or tostring(id)
        end
    end
    table.sort(out)
    return out
end

-- one component and its visible children
local function node(c, pw, ph)
    local Comp = fake.Comp
    local x, y, w, h = Comp.placed(c, pw or 0, ph or 0)
    local n = { kind = c._kind, x = x, y = y, w = w, h = h,
        sx = c._scrollX, sy = c._scrollY, props = {}, kids = {}, ops = c._ops, hooks = hooksOf(c) }
    for _, k in ipairs(DRAWN) do
        local v = c._props[k]
        if type(v) == "number" or type(v) == "string" or type(v) == "boolean" then
            n.props[k] = v
        end
    end
    -- an input's text settings live on .text
    local sub = rawget(c._props, "text")
    if type(sub) == "table" then
        n.props.textFont = rawget(sub, "font")
        n.props.textRgba = rawget(sub, "rgba")
    end
    local colour = rawget(c._props, "colour")
    if type(colour) == "table" then
        n.props.colour = { colour.x, colour.y, colour.z, colour.w }
    end
    -- list or combo rows
    local entries = rawget(c._props, "entries")
    if type(entries) == "table" then
        n.entries = {}
        for i, e in ipairs(entries) do
            n.entries[i] = { id = e.id, label = e.label }
        end
        n.props.selectedID = rawget(c._props, "selectedID")
    end
    -- the walk only reaches visible parents
    for _, k in ipairs(c._children) do
        if not (k._props.hidden or k._destroyed) then
            n.kids[#n.kids + 1] = node(k, w, h)
        end
    end
    return n
end

--- The recorded screen as json
function world.tree()
    return json(node(fake.area))
end

--- Write the recorded screen as json
function world.dump(path)
    local f = assert(io.open(path, "w"))
    f:write(world.tree())
    f:close()
end

--- Put the mouse somewhere on screen
function world.mouseAt(x, y)
    world.mouse = { x = x, y = y }
end

---@param opts table? {width, height, prettyui = false to skip it}
---@return table area the game area
function world.start(opts)
    opts = opts or {}
    handlers = {}
    world.log = {}
    world.db = {}
    _G.config = setmetatable({}, { __index = function(t, k)
        local v = anything("config." .. k)
        rawset(t, k, v)
        return v
    end })
    local area = fake.install(opts.width, opts.height)
    world.input.attach(fake)

    local ids = anything("id")
    rawset(ids, "Font", setmetatable({}, { __index = function(_, k) return fake.fontNames[k] end }))
    rawset(ids, "Sprite", setmetatable({}, { __index = function(_, k) return spriteIds[k] end }))
    _G.id = ids
    _G.Event = setmetatable({}, { __index = function(t, k)
        local c = channel(k)
        rawset(t, k, c)
        return c
    end })
    _G.PersistentDB = {
        GetStructuredData = function(_, k) return world.db[k] end,
        SetStructuredData = function(_, k, v) world.db[k] = v return true end,
        GetString = function(_, k) return world.db[k] end,
        SetString = function(_, k, v) world.db[k] = v return true end,
        GetBool = function(_, k) return world.db[k] end,
        SetBool = function(_, k, v) world.db[k] = v return true end,
        GetInt = function(_, k) return world.db[k] end,
        SetInt = function(_, k, v) world.db[k] = v return true end,
        Get = function(_, k) return world.db[k] end,
        Set = function(_, k, v) world.db[k] = v return true end,
    }
    _G.Plugin = setmetatable({
        resources = setmetatable({}, { __index = function(_, k) return "resource:" .. k end }),
        HasPermission = function() return true end,
        urls = {},
    }, { __index = function(_, k) return anything("Plugin." .. k) end })
    _G.PluginPermissions = anything("PluginPermissions")
    world.mouse = { x = 0, y = 0 }
    _G.Mouse = { GetPosition = function() return { x = world.mouse.x, y = world.mouse.y } end }
    -- no keys held
    local up = function() return false end
    _G.Keyboard = { IsAvailable = function() return true end, IsBlocked = up, IsShiftDown = up,
        IsControlDown = up, IsAltDown = up, IsMetaDown = up, IsGameKeyDown = up,
        GetGameKeysDown = function() return {} end }
    _G.Vector4 = { new = function(a, b, c, d) return { x = a, y = b, z = c, w = d } end }
    _G.audio = anything("audio")
    _G.log = function(line) world.log[#world.log + 1] = tostring(line) end

    if opts.prettyui ~= false then
        local path = world.PRETTYUI .. "?.lua;"
        if not package.path:find(path, 1, true) then
            package.path = path .. package.path
        end
        _G.prettyui = dofile(world.PRETTYUI .. "main.lua")
    end
    return area
end

return world
