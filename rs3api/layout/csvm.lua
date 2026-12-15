-- Clientscript stack machine on the layout fake
--
-- local vm = dofile(LAYOUT .. "csvm.lua").new(host)
-- vm:run(script, args, event)   args as a hook stores them
--
-- host.need(kind, id)            script or config from csexport
-- host.comp(id)                  component for iface << 16 | comp
-- host.var(domain, id), host.setVar(domain, id, v)
-- host.varbit(id), host.setVarbit(id, v)
-- host.model(comp, model), host.hook(comp, name, hook)   optional
--
-- A missing op stops the script and names itself.

local csvm = {}

-- hook arg placeholders, OSRS numbering
local EVENT = {
    [-2147483647] = "mouseX", [-2147483646] = "mouseY", [-2147483645] = "com", [-2147483644] = "opIndex",
    [-2147483643] = "comSubId", [-2147483642] = "dragCom", [-2147483641] = "dragSubId",
    [-2147483640] = "keyCode", [-2147483639] = "keyChar",
}
local EVENT_OPBASE = "event_opbase"
local BUDGET = 2000000

local function i32(x)
    x = x & 0xFFFFFFFF
    return x >= 0x80000000 and x - 0x100000000 or x
end

-- division towards zero
local function quot(a, b)
    if b == 0 then
        error("division by zero")
    end
    local q = a // b
    if q < 0 and q * b ~= a then
        q = q + 1
    end
    return q
end

local Machine = {}
Machine.__index = Machine

function csvm.new(host)
    return setmetatable({ host = host, scripts = {}, configs = {}, ints = {}, strings = {}, longs = {}, active = {},
        inert = {}, compParams = setmetatable({}, { __mode = "k" }), children = setmetatable({}, { __mode = "k" }),
        options = setmetatable({}, { __mode = "k" }), skipped = {}, unmodelled = {}, survey = host.survey,
        unset = {}, ran = 0, stopped = nil }, Machine)
end

function Machine:script(id)
    local s = self.scripts[id]
    if s == nil then
        s = self.host.need("script", id) or false
        self.scripts[id] = s
    end
    return s or nil
end

-- stacks
function Machine:pushI(v) self.ints[#self.ints + 1] = v end
function Machine:pushS(v) self.strings[#self.strings + 1] = v end
function Machine:pushL(v) self.longs[#self.longs + 1] = v end

function Machine:popI()
    local n = #self.ints
    if n == 0 then error("int stack empty") end
    local v = self.ints[n]
    self.ints[n] = nil
    return v
end

function Machine:popS()
    local n = #self.strings
    if n == 0 then error("string stack empty") end
    local v = self.strings[n]
    self.strings[n] = nil
    return v
end

function Machine:popL()
    local n = #self.longs
    if n == 0 then error("long stack empty") end
    local v = self.longs[n]
    self.longs[n] = nil
    return v
end

function Machine:comp(id)
    local c = self.host.comp(id)
    if c == nil then
        error(("component %d:%d is not built"):format(id >> 16, id & 0xFFFF))
    end
    return c
end

-- active component, first or second by imm
function Machine:cc(imm)
    local c = self.active[imm == 1 and 2 or 1]
    if c == nil then
        error("no active component")
    end
    return c
end

local OPS = {}
csvm.OPS = OPS

-- control and locals
OPS.PUSH_CONSTANT = function(m, f, imm, kind)
    if kind == "s" then m:pushS(imm) elseif kind == "l" then m:pushL(imm) else m:pushI(imm) end
end
OPS.PUSH_INT_LOCAL = function(m, f, imm) m:pushI(f.ints[imm] or 0) end
OPS.POP_INT_LOCAL = function(m, f, imm) f.ints[imm] = m:popI() end
OPS.PUSH_STRING_LOCAL = function(m, f, imm) m:pushS(f.strings[imm] or "") end
OPS.POP_STRING_LOCAL = function(m, f, imm) f.strings[imm] = m:popS() end
OPS.PUSH_LONG_LOCAL = function(m, f, imm) m:pushL(f.longs[imm] or 0) end
OPS.POP_LONG_LOCAL = function(m, f, imm) f.longs[imm] = m:popL() end
OPS.POP_INT_DISCARD = function(m) m:popI() end
OPS.POP_STRING_DISCARD = function(m) m:popS() end
OPS.POP_LONG_DISCARD = function(m) m:popL() end
OPS.BRANCH = function(m, f, imm) return f.pc + 1 + imm end

local function branch(test)
    return function(m, f, imm)
        local b, a = m:popI(), m:popI()
        if test(a, b) then
            return f.pc + 1 + imm
        end
    end
end
OPS.BRANCH_EQUALS = branch(function(a, b) return a == b end)
OPS.BRANCH_NOT = branch(function(a, b) return a ~= b end)
OPS.BRANCH_LESS_THAN = branch(function(a, b) return a < b end)
OPS.BRANCH_GREATER_THAN = branch(function(a, b) return a > b end)
OPS.BRANCH_LESS_THAN_OR_EQUALS = branch(function(a, b) return a <= b end)
OPS.BRANCH_GREATER_THAN_OR_EQUALS = branch(function(a, b) return a >= b end)

OPS.SWITCH = function(m, f, imm)
    local v = m:popI()
    local to = f.script.switches[imm + 1][v]
    if to ~= nil then
        return f.pc + 1 + to
    end
end

OPS.GOSUB_WITH_PARAMS = function(m, f, imm)
    local s = m:script(imm)
    if s == nil then
        error("call to script " .. imm .. ", which does not exist")
    end
    local ints, strings, longs = {}, {}, {}
    for i = s.argInts - 1, 0, -1 do ints[i] = m:popI() end
    for i = s.argStrings - 1, 0, -1 do strings[i] = m:popS() end
    for i = s.argLongs - 1, 0, -1 do longs[i] = m:popL() end
    m:exec(s, ints, strings, longs)
end

-- ints
local function binary(fn)
    return function(m)
        local b, a = m:popI(), m:popI()
        m:pushI(fn(a, b))
    end
end
OPS.ADD = binary(function(a, b) return i32(a + b) end)
OPS.SUB = binary(function(a, b) return i32(a - b) end)
OPS.MULTIPLY = binary(function(a, b) return i32(a * b) end)
OPS.DIVIDE = binary(quot)
OPS.MODULO = binary(function(a, b) return a - quot(a, b) * b end)
OPS.MIN = binary(math.min)
OPS.MAX = binary(math.max)
OPS.SETBIT = binary(function(a, b) return i32(a | (1 << b)) end)
OPS.CLEARBIT = binary(function(a, b) return i32(a & ~(1 << b)) end)
OPS.TESTBIT = binary(function(a, b) return (a & (1 << b)) ~= 0 and 1 or 0 end)
OPS.AND = binary(function(a, b) return i32(a & b) end)
OPS.OR = binary(function(a, b) return i32(a | b) end)
OPS.SCALE = function(m)
    local c, b, a = m:popI(), m:popI(), m:popI()
    m:pushI(i32(quot(a * b, c)))
end
OPS.ABS = function(m) m:pushI(math.abs(m:popI())) end

-- strings
OPS.JOIN_STRING = function(m, f, imm)
    local parts = {}
    for i = imm, 1, -1 do parts[i] = m:popS() end
    m:pushS(table.concat(parts))
end
OPS.APPEND = function(m)
    local b, a = m:popS(), m:popS()
    m:pushS(a .. b)
end
OPS.TOSTRING = function(m) m:pushS(tostring(m:popI())) end
OPS.STRING_LENGTH = function(m) m:pushI(#m:popS()) end

-- var imm: domain << 24 | id << 8
-- unset vars read 0, and are recorded
OPS.PUSH_VAR = function(m, f, imm)
    local domain, vid = imm >> 24, (imm >> 8) & 0xFFFF
    local v = m.host.var(domain, vid)
    if v == nil then
        m.unset["var " .. domain .. ":" .. vid] = true
    end
    m:pushI(v or 0)
end
OPS.POP_VAR = function(m, f, imm) m.host.setVar(imm >> 24, (imm >> 8) & 0xFFFF, m:popI()) end
OPS.PUSH_VARBIT = function(m, f, imm)
    local v = m.host.varbit(imm >> 8)
    if v == nil then
        m.unset["varbit " .. (imm >> 8)] = true
    end
    m:pushI(v or 0)
end
OPS.POP_VARBIT = function(m, f, imm) m.host.setVarbit(imm >> 8, m:popI()) end

-- if ops take the component last
local function ifSet(apply, pops)
    return function(m, f, imm)
        local id = m:popI()
        local args = pops(m)
        apply(m, m:comp(id), args)
    end
end
local function ccSet(apply, pops)
    return function(m, f, imm)
        apply(m, m:cc(imm), pops(m))
    end
end
local function oneI(m) return { m:popI() } end
local function oneS(m) return { m:popS() } end
local function fourI(m)
    local d, c, b, a = m:popI(), m:popI(), m:popI(), m:popI()
    return { a, b, c, d }
end

local function hide(m, c, a) c.hidden = a[1] == 1 end
local function text(m, c, a) c.content = a[1] end
local function colour(m, c, a) c.rgb = a[1] end
local function graphic(m, c, a) c.spriteID = a[1] end
local function model(m, c, a)
    if m.host.model then m.host.model(c, a[1]) end
end
-- position modes 0 to 5
local function axis(v, mode)
    if mode == 0 then return v, 0, 0 end
    if mode == 1 then return v, 0.5, 0.5 end
    if mode == 2 then return -v, 1.0, 1.0 end
    if mode == 3 then return 0, v / 16384, 0 end
    if mode == 4 then return 0, 0.5 + v / 16384, 0.5 end
    if mode == 5 then return 0, 1.0 - v / 16384, 1.0 end
    error("position mode " .. tostring(mode))
end

-- size modes 0 to 2
local function extent(v, mode)
    if mode == 0 then return v, 0 end
    if mode == 1 then return -v, 1.0 end
    if mode == 2 then return 0, v / 16384 end
    error("size mode " .. tostring(mode))
end

function csvm.place(c, x, y, xm, ym)
    local px, xp, xs = axis(x, xm or 0)
    local py, yp, ys = axis(y, ym or 0)
    c:SetPos(px, py, xp, yp, xs, ys)
end

function csvm.resize(c, w, h, wm, hm)
    local pw, wp = extent(w, wm or 0)
    local ph, hp = extent(h, hm or 0)
    c:SetSize(pw, ph, wp, hp)
end

local function position(m, c, a) csvm.place(c, a[1], a[2], a[3], a[4]) end
local function size(m, c, a) csvm.resize(c, a[1], a[2], a[3], a[4]) end
for prefix, make in pairs({ IF_ = ifSet, CC_ = ccSet }) do
    OPS[prefix .. "SETHIDE"] = make(hide, oneI)
    OPS[prefix .. "SETTEXT"] = make(text, oneS)
    OPS[prefix .. "SETCOLOUR"] = make(colour, oneI)
    OPS[prefix .. "SETGRAPHIC"] = make(graphic, oneI)
    OPS[prefix .. "SETMODEL"] = make(model, oneI)
    OPS[prefix .. "SETPOSITION"] = make(position, fourI)
    OPS[prefix .. "SETSIZE"] = make(size, fourI)
end

OPS.IF_GETHIDE = function(m) m:pushI(m:comp(m:popI()).hidden and 1 or 0) end
OPS.IF_FIND = function(m, f, imm)
    local c = m.host.comp(m:popI())
    if c then
        m.active[imm == 1 and 2 or 1] = c
    end
    m:pushI(c and 1 or 0)
end

-- configs, fetched once
function Machine:config(kind, cid)
    local key = kind .. ":" .. cid
    local v = self.configs[key]
    if v == nil then
        v = self.host.need(kind, cid) or false
        self.configs[key] = v
    end
    return v or nil
end

-- param types on the long stack
local LONG_TYPES = { [35] = true, [49] = true, [56] = true, [71] = true, [110] = true, [115] = true, [116] = true }

function Machine:pushParam(fields, pid)
    local t = (self:config("params", pid) or {}).type or {}
    local vt = t.varType or 0
    local v = fields and fields.params and fields.params[tostring(pid)]
    if vt == 36 or vt == 50 then
        self:pushS(v == nil and (t.defaultString or "") or v)
    elseif LONG_TYPES[vt] then
        self:pushL(v == nil and (t.defaultLong or t.defaultInt or 0) or v)
    else
        self:pushI(v == nil and (t.defaultInt or 0) or v)
    end
end

-- the thing, then the param id on top
OPS.STRUCT_PARAM = function(m)
    local pid, sid = m:popI(), m:popI()
    m:pushParam(m:config("structs", sid), pid)
end
OPS.OC_PARAM = function(m)
    local pid, obj = m:popI(), m:popI()
    m:pushParam(m:config("items", obj), pid)
end

-- component params, per component
local function params(m, c)
    local p = m.compParams[c]
    if p == nil then
        p = {}
        m.compParams[c] = p
    end
    return p
end
OPS.CC_SETPARAM = function(m, f, imm)
    local v, pid = m:popI(), m:popI()
    params(m, m:cc(imm))[tostring(pid)] = v
end
OPS.CC_SETPARAM_INT = OPS.CC_SETPARAM
OPS.CC_SETPARAM_STRING = function(m, f, imm)
    local v, pid = m:popS(), m:popI()
    params(m, m:cc(imm))[tostring(pid)] = v
end
OPS.CC_PARAM = function(m, f, imm)
    m:pushParam({ params = params(m, m:cc(imm)) }, m:popI())
end

-- cache component type to fake kind
local KIND = { [0] = "Layer", [3] = "Rectangle", [4] = "Text", [5] = "Sprite", [6] = "Layer", [9] = "Line" }

OPS.CC_CREATE = function(m, f, imm)
    local sub, kind, pid = m:popI(), m:popI(), m:popI()
    local parent = m:comp(pid)
    local make = KIND[kind]
    if make == nil then
        error("cc_create of component type " .. kind)
    end
    local c = ui[make].new(parent)
    m.children[parent] = m.children[parent] or {}
    m.children[parent][sub] = c
    m.active[imm == 1 and 2 or 1] = c
end
OPS.CC_FIND = function(m, f, imm)
    local sub, pid = m:popI(), m:popI()
    local c = (m.children[m:comp(pid)] or {})[sub]
    if c then
        m.active[imm == 1 and 2 or 1] = c
    end
    m:pushI(c and 1 or 0)
end
OPS.CC_DELETEALL = function(m)
    local parent = m:comp(m:popI())
    for _, c in pairs(m.children[parent] or {}) do
        c:Destroy()
    end
    m.children[parent] = {}
end
OPS.IF_GETNEXTSUBID = function(m)
    local n = -1
    for sub in pairs(m.children[m:comp(m:popI())] or {}) do
        n = math.max(n, sub)
    end
    m:pushI(n + 1)
end

-- sizes, as the fake places them
OPS.IF_GETWIDTH = function(m) m:pushI(m.host.fake.Comp.width(m:comp(m:popI()))) end
OPS.IF_GETHEIGHT = function(m) m:pushI(m.host.fake.Comp.height(m:comp(m:popI()))) end
OPS.CC_GETWIDTH = function(m, f, imm) m:pushI(m.host.fake.Comp.width(m:cc(imm))) end
OPS.CC_GETHEIGHT = function(m, f, imm) m:pushI(m.host.fake.Comp.height(m:cc(imm))) end

local ALIGN = { [0] = "LEFT", [1] = "CENTRE", [2] = "RIGHT" }
local VALIGN = { [0] = "TOP", [1] = "CENTRE", [2] = "BOTTOM" }
function csvm.textAlign(c, h, v)
    c.alignHorizontal = ui.AlignMode[ALIGN[h] or "LEFT"]
    c.alignVertical = ui.AlignMode[VALIGN[v] or "TOP"]
end
OPS.CC_SETTEXTALIGN = function(m, f, imm)
    local _, v, h = m:popI(), m:popI(), m:popI()
    csvm.textAlign(m:cc(imm), h, v)
end
OPS.CC_SETTEXTFONT = function(m, f, imm) m:cc(imm).font = m:popI() end
OPS.CLIENTCLOCK = function(m) m:pushI(m.host.clock and m.host.clock() or 0) end

-- enum stack: key type, value type, id, key
OPS.ENUM = function(m)
    local key, eid, vt = m:popI(), m:popI(), m:popI()
    m:popI()
    local e = m:config("enums", eid) or {}
    local isString = vt == 36 or vt == 50
    local list = isString and e.stringArray or e.intArray
    local found = nil
    for _, row in ipairs(list and list.values or {}) do
        if row.index == key then
            found = row.value
            break
        end
    end
    if isString then
        m:pushS(found or e.defaultString or "")
    else
        m:pushI(found or e.defaultInt or -1)
    end
end

-- setters: int arg count, how the fake shows it
local SETTERS = {
    SETTILING = { 1, function(m, c, a) c.isTiling = a[1] == 1 end },
    SETNOCLICKTHROUGH = { 1, function(m, c, a) c.clickthrough = a[1] ~= 1 end },
    SETTEXTFONT = { 1, function(m, c, a) c.font = a[1] end },
    SETTEXTSHADOW = { 1, function(m, c, a) c.isShadowed = a[1] == 1 end },
    SETTRANS = { 1, function(m, c, a) c.alpha = 1 - a[1] / 255 end },
    SETFILL = { 1, function(m, c, a) c.fill = a[1] == 1 end },
    SETOUTLINE = { 1, function(m, c, a) c.outlineThickness = a[1] end },
    SETHFLIP = { 1, function(m, c, a) c.isFlippedHorizontally = a[1] == 1 end },
    SETVFLIP = { 1, function(m, c, a) c.isFlippedVertical = a[1] == 1 end },
    SETMAXLINES = { 1, function(m, c, a) c.maxLines = a[1] end },
    SETSCROLLPOS = { 2, function(m, c, a) c:SetScrollPos(a[1], a[2]) end },
    SETSCROLLSIZE = { 2, function(m, c, a) c:SetScrollSize(a[1], a[2]) end },
}
local function ints(n)
    return function(m)
        local a = {}
        for i = n, 1, -1 do a[i] = m:popI() end
        return a
    end
end
for suffix, s in pairs(SETTERS) do
    OPS["IF_" .. suffix] = ifSet(s[2], ints(s[1]))
    OPS["CC_" .. suffix] = ccSet(s[2], ints(s[1]))
end
OPS.IF_SETTEXTALIGN = function(m)
    local c = m:comp(m:popI())
    local _, v, h = m:popI(), m:popI(), m:popI()
    csvm.textAlign(c, h, v)
end

-- right-click ops, kept for look
local function setOp(m, c, index, text)
    m.options[c] = m.options[c] or {}
    m.options[c][index] = text
end
OPS.IF_SETOP = function(m)
    local c = m:comp(m:popI())
    local text, index = m:popS(), m:popI()
    setOp(m, c, index, text)
end
OPS.CC_SETOP = function(m, f, imm)
    local text, index = m:popS(), m:popI()
    setOp(m, m:cc(imm), index, text)
end

-- getters
OPS.IF_GETX = function(m) m:pushI(m.host.fake.Comp.x(m:comp(m:popI()))) end
OPS.IF_GETY = function(m) m:pushI(m.host.fake.Comp.y(m:comp(m:popI()))) end
OPS.CC_GETX = function(m, f, imm) m:pushI(m.host.fake.Comp.x(m:cc(imm))) end
OPS.CC_GETY = function(m, f, imm) m:pushI(m.host.fake.Comp.y(m:cc(imm))) end
OPS.IF_GETTEXT = function(m) m:pushS(m:comp(m:popI()).content or "") end
local function trans(c)
    local a = c.alpha
    return type(a) == "number" and math.floor((1 - a) * 255 + 0.5) or 0
end
OPS.IF_GETTRANS = function(m) m:pushI(trans(m:comp(m:popI()))) end
OPS.IF_GETFONTMETRICS = function(m) m:pushI(m:comp(m:popI()).font or -1) end
OPS.CC_GETFONTMETRICS = function(m, f, imm) m:pushI(m:cc(imm).font or -1) end
OPS.IF_GETGRAPHIC = function(m) m:pushI(m:comp(m:popI()).spriteID or -1) end
OPS.CC_GETGRAPHIC = function(m, f, imm) m:pushI(m:cc(imm).spriteID or -1) end
OPS.CC_GETTRANS = function(m, f, imm) m:pushI(trans(m:cc(imm))) end
OPS.IF_GETLAYER = function(m)
    local id = m:popI()
    m:comp(id)
    if m.host.layer == nil then
        error("the world gives no layers")
    end
    m:pushI(m.host.layer(id) or -1)
end
OPS.CC_GETTEXT = function(m, f, imm) m:pushS(m:cc(imm).content or "") end

-- widths from the host's client-calibrated font model
OPS.STRINGWIDTH = function(m)
    local font, text = m:popI(), m:popS()
    local w = m.host.need("textwidth", font, text)
    if w == nil then
        error("no metrics for font " .. font)
    end
    m:pushI(w)
end

-- Java's compareTo
OPS.COMPARE = function(m)
    local b, a = m:popS(), m:popS()
    for i = 1, math.min(#a, #b) do
        local x, y = a:byte(i), b:byte(i)
        if x ~= y then
            return m:pushI(x - y)
        end
    end
    m:pushI(#a - #b)
end

-- cursor and op key setters, unmodelled
local INERT = {}
for _, suffix in ipairs({ "SETOPCURSOR", "SETMOUSEOVERCURSOR", "SETTARGETCURSOR", "SETOPKEY", "SETOPKEYIGNOREHELD",
    "SETMODELANGLE", "SETMODELANIM",
    "SETMODELORTHOG", "SETASPECT", "SETCLICKMASK", "SETGRAPHICSHADOW", "SETLINEDIRECTION" }) do
    INERT["IF_" .. suffix], INERT["CC_" .. suffix] = true, true
end
csvm.INERT = INERT

-- behaviour the sandbox does not simulate yet: popped, counted, reported
local UNMODELLED = {}
for _, suffix in ipairs({ "SETDRAGGABLE", "SETDRAGDEADZONE", "SETDRAGDEADTIME", "SETDRAGRENDERBEHAVIOUR" }) do
    UNMODELLED["IF_" .. suffix], UNMODELLED["CC_" .. suffix] = true, true
end
csvm.UNMODELLED = UNMODELLED

function Machine:effects()
    if self.opEffects == nil then
        self.opEffects = self.host.need("ops", 0) or {}
    end
    return self.opEffects
end

local function inert(name)
    return function(m)
        local e = m:effects()[name]
        if e == nil or #e.out > 0 then
            error("no stack effect for " .. name)
        end
        for i = #e["in"], 1, -1 do
            local k = e["in"][i]
            if k == "string" then m:popS() elseif k == "long" then m:popL() else m:popI() end
        end
        m.inert[name] = (m.inert[name] or 0) + 1
    end
end

-- hook setter stack: script, args, triggers, sig, comp
local function setHook(name, isIf)
    return function(m, f, imm)
        local c = isIf and m:comp(m:popI()) or m:cc(imm)
        local sig = m:popS()
        local triggers = nil
        local kinds = sig
        if sig:sub(-1) == "Y" then
            kinds = sig:sub(1, -2)
            local n = m:popI()
            triggers = {}
            for i = n, 1, -1 do triggers[i] = m:popI() end
        end
        local args = {}
        for i = #kinds, 1, -1 do
            args[i] = kinds:sub(i, i) == "s" and m:popS() or m:popI()
        end
        local script = m:popI()
        if m.host.hook then
            m.host.hook(c, name, { script = script, args = args, triggers = triggers })
        end
    end
end
csvm.setHook = setHook

function Machine:exec(s, ints, strings, longs)
    local f = { script = s, ints = ints or {}, strings = strings or {}, longs = longs or {}, pc = 1 }
    local code = s.code
    while true do
        local ins = code[f.pc]
        if ins == nil then
            error(("ran off the end of script %d"):format(s.id))
        end
        local name = ins[1]
        if name == "RETURN" then
            return
        end
        self.ran = self.ran + 1
        if self.ran > BUDGET then
            error("over " .. BUDGET .. " instructions")
        end
        local op = OPS[name]
        if op == nil then
            local hookName = name:match("^IF_SETON(.+)$") or name:match("^CC_SETON(.+)$")
            if hookName then
                op = setHook(hookName, name:sub(1, 3) == "IF_")
                OPS[name] = op
            elseif INERT[name] then
                op = inert(name)
                OPS[name] = op
            elseif UNMODELLED[name] then
                self.unmodelled[name] = (self.unmodelled[name] or 0) + 1
                op = inert(name)
            elseif self.survey and (self:effects()[name] or { out = { 1 } }).out[1] == nil then
                -- survey: a missing setter is skipped and counted
                self.skipped[name] = (self.skipped[name] or 0) + 1
                op = inert(name)
            else
                error(("op %s is not implemented (script %d, instruction %d)"):format(name, s.id, f.pc - 1), 0)
            end
        end
        local ok, to = pcall(op, self, f, ins[2], ins[3])
        if not ok then
            error(("%s (script %d, instruction %d, %s)"):format(tostring(to):gsub("^.-:%d+: ", ""), s.id, f.pc - 1, name), 0)
        end
        f.pc = to or f.pc + 1
    end
end

--- Run a script as a hook would
---@return string? why it stopped early
function Machine:run(id, args, event)
    local s = self:script(id)
    if s == nil then
        return "no script " .. id
    end
    -- locals count from 0
    local ints, strings, ni, ns = {}, {}, 0, 0
    event = event or {}
    for _, a in ipairs(args or {}) do
        if type(a) == "string" then
            strings[ns] = a == EVENT_OPBASE and (event.opBase or "") or a
            ns = ns + 1
        else
            local ev = EVENT[a]
            ints[ni] = ev and (event[ev] or -1) or a
            ni = ni + 1
        end
    end
    self.ints, self.strings, self.longs, self.ran = {}, {}, {}, 0
    local ok, why = pcall(self.exec, self, s, ints, strings, {})
    if not ok then
        self.stopped = why
        return why
    end
    return nil
end

return csvm
