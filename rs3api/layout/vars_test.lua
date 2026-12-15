-- the var world: packing, lag until transmit, one transmit per base
local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local vars = dofile(HERE .. "vars.lua")

local pass, fail = 0, 0
local function eq(got, want, label)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL " .. label .. "\n  got  " .. tostring(got) .. "\n  want " .. tostring(want))
    end
end

-- two slices of one base, one of another, as vardefs writes them
vars.load({
    { id = -1, name = "A_LOW", base = 10, baseName = "BASE_A", mask = 7, shift = 0 },
    { id = -2, name = "A_HIGH", base = 10, baseName = "BASE_A", mask = 56, shift = 3 },
    { id = -3, name = "B_FLAG", base = 11, baseName = "BASE_B", mask = 4, shift = 2 },
})
vars.install()

vars.set("A_LOW", 5)
vars.set("A_HIGH", 3)
eq(vars.get("A_LOW"), 5, "server reads its own value")
eq(vars.get("BASE_A"), 5 + 3 * 8, "slices pack into the base")
eq(var.VarPlayer.A_LOW.value, 0, "the client sees nothing before a transmit")

vars.set("B_FLAG", 1)
vars.set("A_LOW", 6)
local fired = {}
eq(vars.transmit(function(e) fired[#fired + 1] = e end), 2, "one transmit per changed base")
eq(fired[1].var.configName, "BASE_A", "in the order a base first changed")
eq(fired[1].newValue, 6 + 3 * 8, "the base's whole value")
eq(fired[1].oldValue, 0, "and what it was")
eq(fired[2].var.configName, "BASE_B", "then the next base")
eq(var.VarPlayer.A_LOW.value, 6, "the client sees it after")
eq(var.VarPlayer.A_HIGH.value, 3, "a slice is masked for the client")
eq(var.VarPlayer.A_LOW.isVarBit, true, "a slice says it is a varbit")
eq(var.VarPlayer.BASE_A.value, 30, "a base reads whole")
eq(var.VarPlayer.NOPE, nil, "an unknown name is nil")

vars.set("A_LOW", 6)
eq(vars.transmit(function() end), 0, "an unchanged set sends nothing")

vars.fixed("CLOCK", function() return 42 end)
eq(var.VarPlayer.CLOCK.value, 42, "a fixed var answers itself")

print(pass .. " passed, " .. fail .. " failed")
if fail > 0 then os.exit(1) end
