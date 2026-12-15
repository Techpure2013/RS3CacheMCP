-- the clientscript machine on handmade scripts: maths, branches, switch, calls, components, hooks
local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local csvm = dofile(HERE .. "csvm.lua")

local pass, fail = 0, 0
local function eq(got, want, label)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL " .. label .. "\n  got  " .. tostring(got) .. "\n  want " .. tostring(want))
    end
end

local function s(id, code, extra)
    local t = { id = id, argInts = 0, argStrings = 0, argLongs = 0, localInts = 0, localStrings = 0, localLongs = 0,
        code = code, switches = {} }
    for k, v in pairs(extra or {}) do
        t[k] = v
    end
    return t
end

local comps = {}
local function comp(id)
    comps[id] = comps[id] or { SetPos = function(c, x, y) c.x, c.y = x, y end, SetSize = function(c, w, h) c.w, c.h = w, h end }
    return comps[id]
end
local varbits, hooks = { [25771] = 1 }, {}
local scripts = {
    -- 7 * 6 - 5, then / -4 towards zero, kept in int0
    [1] = s(1, { { "PUSH_CONSTANT", 7, "i" }, { "PUSH_CONSTANT", 6, "i" }, { "MULTIPLY", 0 }, { "PUSH_CONSTANT", 5, "i" },
        { "SUB", 0 }, { "PUSH_CONSTANT", -4, "i" }, { "DIVIDE", 0 }, { "POP_INT_LOCAL", 0 }, { "RETURN", 0 } }),
    -- 10711: hide comp 0 when the varbit is set
    [10711] = s(10711, { { "PUSH_VARBIT", 25771 << 8 }, { "PUSH_CONSTANT", 0, "i" }, { "BRANCH_EQUALS", 1 },
        { "BRANCH", 4 }, { "PUSH_CONSTANT", 0, "i" }, { "PUSH_CONSTANT", 101449728, "i" }, { "IF_SETHIDE", 0 },
        { "BRANCH", 3 }, { "PUSH_CONSTANT", 1, "i" }, { "PUSH_CONSTANT", 101449728, "i" }, { "IF_SETHIDE", 0 },
        { "RETURN", 0 } }),
    -- switch 2 -> text "two", through a call that returns a string
    [3] = s(3, { { "PUSH_CONSTANT", 2, "i" }, { "GOSUB_WITH_PARAMS", 4 }, { "PUSH_CONSTANT", 5, "i" },
        { "IF_SETTEXT", 0 }, { "RETURN", 0 } }),
    [4] = s(4, { { "PUSH_INT_LOCAL", 0 }, { "SWITCH", 0 }, { "PUSH_CONSTANT", "other", "s" }, { "RETURN", 0 },
        { "PUSH_CONSTANT", "two", "s" }, { "RETURN", 0 } }, { argInts = 1, localInts = 1, switches = { { [2] = 2 } } }),
    -- IF_SETONVARTRANSMIT(callback(script9, 7, "x"), [4870], comp 5)
    [5] = s(5, { { "PUSH_CONSTANT", 9, "i" }, { "PUSH_CONSTANT", 7, "i" }, { "PUSH_CONSTANT", "x", "s" },
        { "PUSH_CONSTANT", 4870, "i" }, { "PUSH_CONSTANT", 1, "i" }, { "PUSH_CONSTANT", "isY", "s" },
        { "PUSH_CONSTANT", 5, "i" }, { "IF_SETONVARTRANSMIT", 0 }, { "RETURN", 0 } }),
    [6] = s(6, { { "NOT_A_REAL_OP", 0 }, { "RETURN", 0 } }),
    -- a hook's event placeholder arrives as the component
    [7] = s(7, { { "PUSH_CONSTANT", "hi", "s" }, { "PUSH_INT_LOCAL", 0 }, { "IF_SETTEXT", 0 }, { "RETURN", 0 } },
        { argInts = 1, localInts = 1 }),
}

local vm = csvm.new({
    need = function(kind, id) return kind == "script" and scripts[id] or nil end,
    comp = comp,
    var = function() return 0 end, setVar = function() end,
    varbit = function(id) return varbits[id] end, setVarbit = function(id, v) varbits[id] = v end,
    hook = function(c, name, h) hooks[#hooks + 1] = { c = c, name = name, h = h } end,
})

local ints = {}
vm:exec(scripts[1], ints)
eq(ints[0], -9, "37 / -4 rounds towards zero, as the client does")
eq(vm:run(1), nil, "arithmetic runs to its end")

eq(vm:run(10711), nil, "10711 runs")
eq(comp(101449728).hidden, true, "the set varbit hides book 0")
varbits[25771] = 0
vm:run(10711)
eq(comp(101449728).hidden, false, "and a clear one shows it")

eq(vm:run(3), nil, "a call and a switch run")
eq(comp(5).content, "two", "switch picks its case and the call returns a string")

eq(vm:run(5), nil, "a hook setter runs")
eq(#hooks, 1, "and hands the hook over")
eq(hooks[1] and hooks[1].name, "VARTRANSMIT", "named from the op")
eq(hooks[1] and hooks[1].c, comp(5), "on the component it names")
eq(hooks[1] and hooks[1].h.script, 9, "with the script")
eq(hooks[1] and table.concat({ hooks[1].h.args[1], hooks[1].h.args[2] }, ","), "7,x", "its args in order")
eq(hooks[1] and hooks[1].h.triggers[1], 4870, "and the trigger list")

local why = vm:run(6)
eq(why ~= nil and why:find("NOT_A_REAL_OP", 1, true) ~= nil, true, "a missing op stops the script by name")

eq(vm:run(7, { -2147483645 }, { com = 101449760 }), nil, "a placeholder arg runs")
eq(comp(101449760).content, "hi", "the event component stands in for the placeholder")

-- position and size modes
local set = {}
local probe = {
    SetPos = function(_, ...) set.pos = table.concat({ ... }, " ") end,
    SetSize = function(_, ...) set.size = table.concat({ ... }, " ") end,
}
csvm.place(probe, 10, 20, 1, 2)
eq(set.pos, "10 -20 0.5 1.0 0.5 1.0", "x centred, y from the far edge")
csvm.resize(probe, 8, 8192, 1, 2)
eq(set.size, "-8 0 1.0 0.5", "width the parent's less 8, height half of it in 16384ths")

print(("csvm: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
