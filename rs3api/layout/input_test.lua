-- the input model against the click lab log, 2026-09-25

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local world = dofile(HERE .. "world.lua")
local input = world.input

local pass, fail = 0, 0
local function eq(got, want, label)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL " .. label .. "\n  got  " .. tostring(got) .. "\n  want " .. tostring(want))
    end
end

local HOOKS = { "ONCLICK", "ONCLICKREPEAT", "ONRELEASE", "ONHOLD", "ONMOUSEOVER", "ONMOUSEREPEAT", "ONMOUSELEAVE",
    "ONSCROLLWHEEL", "ONKEY", "ONBUTTONPRESSED", "ONCONTENTCHANGED", "ONSELECTIONCHANGED" }
local log = {}

-- two listeners a hook, as the lab had
local function listen(name, comp, stopFirst)
    for _, h in ipairs(HOOKS) do
        comp:Subscribe(ui.Hook[h], "first", function(_, ...)
            local args = {}
            for i = 1, select("#", ...) do
                args[i] = tostring((select(i, ...)))
            end
            log[#log + 1] = name .. "." .. h:sub(3):lower() .. "(" .. table.concat(args, ",") .. ")"
            return not stopFirst
        end)
        comp:Subscribe(ui.Hook[h], "second", function()
            log[#log + 1] = name .. ".second"
            return true
        end)
    end
end

local function layer(parent, x, y, w, h)
    local l = ui.Layer.new(parent)
    l:SetPos(x, y)
    l:SetSize(w, h)
    return l
end

local area = world.start({ prettyui = false })
local P = { x = 500, y = 280 }
local parent = layer(area, P.x, P.y, 380, 260)
listen("parent", parent, false)
local child = layer(parent, 20, 20, 160, 100)
listen("child", child, false)
local stops = layer(parent, 200, 20, 160, 100)
listen("stops", stops, true)
local over = layer(parent, 120, 60, 120, 100)
over.clickthrough = false
local through = layer(parent, 20, 140, 160, 100)
through.clickthrough = true
listen("through", through, false)

local function at(px, py)
    input.move(P.x + px, P.y + py)
end

-- one tick, the first listeners' events only
local function tick()
    log = {}
    input.tick()
    local out = {}
    for _, e in ipairs(log) do
        if not e:find("%.second$") then
            out[#out + 1] = e
        end
    end
    return table.concat(out, " ")
end

-- hover, t21201
at(99, 73)
eq(tick(), "parent.mouseover(99,73) parent.mouserepeat(99,73) child.mouseover(79,53) child.mouserepeat(79,53)",
    "hover: everything under the mouse, bottom first, local coords (t21201)")
eq(tick(), "parent.mouserepeat(99,73) child.mouserepeat(79,53)", "hover: repeats every tick")

-- press, hold, release, t21362
input.down()
eq(tick(), "parent.click(99,73) parent.clickrepeat(99,73) parent.hold(99,73) parent.mouserepeat(99,73) "
    .. "child.click(79,53) child.clickrepeat(79,53) child.hold(79,53) child.mouserepeat(79,53)",
    "press: click, clickrepeat and hold on the same tick")
eq(tick(), "parent.clickrepeat(99,73) parent.hold(99,73) parent.mouserepeat(99,73) "
    .. "child.clickrepeat(79,53) child.hold(79,53) child.mouserepeat(79,53)", "held: clickrepeat and hold each tick")
input.up()
eq(tick(), "parent.release(99,73) child.release(79,53) parent.mouserepeat(99,73) child.mouserepeat(79,53)",
    "release: every release first, then the repeats (t21369)")

-- a listener returning false, t21565
at(281, 76)
tick()
input.down()
local pressed = tick()
input.up()
tick()
eq(pressed:find("parent.click(281,76)", 1, true) ~= nil and pressed:find("stops.click(81,56)", 1, true) ~= nil, true,
    "stop: the parent under still gets the click")
local seconds = 0
for _, e in ipairs(log) do
    if e == "stops.second" then seconds = seconds + 1 end
end
eq(seconds, 0, "stop: the second listener never runs")

-- a hookless blocker, t21808
at(150, 100)
eq(tick(), "parent.mouseleave(150,100) stops.mouseleave(-50,80)", "blocker: moving onto it is leaving all below")
input.down()
eq(tick(), "", "blocker: a click reaches nothing")
input.up()
tick()

-- dragging off a pressed one, t23033
at(141, 38)
tick()
input.down()
tick()
at(141, 170)
eq(tick(), "child.mouseleave(121,150) child.release(121,150) parent.clickrepeat(141,170) parent.hold(141,170) "
    .. "parent.mouserepeat(141,170) through.hold(121,30) through.mouseover(121,30) through.mouserepeat(121,30)",
    "drag: the one left gets its release, the one entered only holds")
input.up()
eq(tick(), "parent.release(141,170) parent.mouserepeat(141,170) through.mouserepeat(121,30)",
    "drag: the release goes to the pressed one still under the mouse, not the one entered")

-- the wheel, t23701
at(88, 80)
tick()
input.wheel(1)
eq(tick(), "parent.scrollwheel(1) parent.mouserepeat(88,80) child.scrollwheel(1) child.mouserepeat(68,60)",
    "wheel: every one under the mouse, in the same order")

-- keys with nothing focused
input.key(65, 97)
local keys = tick()
eq(keys:find("parent.key(65,97)", 1, true) ~= nil and keys:find("stops.key(65,97)", 1, true) ~= nil, true,
    "keys: every ONKEY listener, focus or not")

-- text field focus, t25771
local field = ui.InputField.new(area)
field:SetPos(290, 230)
field:SetSize(160, 30)
listen("input", field, false)
input.move(290 + 21, 230 + 16)
tick()
input.down()
tick()
input.up()
tick()
eq(input.focus, field, "input: a click focuses it")
input.key(65, 97)
eq(tick():find("input.contentchanged(0,a)", 1, true) ~= nil, true, "input: a key is content reason 0")
input.key(66, 98)
local typed = tick()
eq(typed:find("input.contentchanged(0,ab)", 1, true) ~= nil and typed:find("parent.key", 1, true) == nil, true,
    "input: the text so far, and no ONKEY anywhere while focused")
at(99, 73)
tick()
input.down()
local blur = tick()
input.up()
tick()
eq(blur:find("input.contentchanged(4,ab)", 1, true) ~= nil, true, "input: clicking elsewhere is reason 4")
eq(input.focus, nil, "input: and drops the focus")

-- check and button presses
local check = ui.Check.new(area)
check:SetPos(140, 230)
check:SetSize(140, 30)
listen("check", check, false)
local button = ui.Button.new(area)
button:SetPos(10, 230)
button:SetSize(120, 30)
listen("button", button, false)
local function clickAt(x, y)
    input.move(x, y)
    tick()
    input.down()
    local t = tick()
    input.up()
    tick()
    return t
end
eq(clickAt(140 + 131, 230 + 21):find("check.buttonpressed(1,0)", 1, true) ~= nil, true, "check: ticked is 1 from 0")
eq(clickAt(140 + 131, 230 + 21):find("check.buttonpressed(0,1)", 1, true) ~= nil, true, "check: and back")
eq(clickAt(10 + 79, 230 + 17):find("button.buttonpressed(0,1)", 1, true) ~= nil, true, "button: 0 and 1, as measured")

-- native selections, labs 2 and 3
local function native(kind, name, x, y, w, h)
    local c = ui[kind].new(area)
    c:SetPos(x, y)
    c:SetSize(w, h)
    listen(name, c, false)
    return c
end
local function pressAt(x, y)
    input.move(x, y)
    tick()
    input.down()
    local pressTick = tick()
    input.up()
    local releaseTick = tick()
    return pressTick, releaseTick
end
local list = native("List", "list", 1000, 100, 200, 140)
list:SetEntries({ "Cow", "Goblin", "Ice strykewyrm", "Tormented demon", "Barrows chest" }, 0)
local _, rel = pressAt(1000 + 38, 100 + 41)
eq(rel:match("list%.release.-$"), "list.release(38,41) list.selectionchanged(0,0) list.selectionchanged(1,1)"
    .. " list.mouserepeat(38,41)", "list: the release selects, old then new (t12465)")
_, rel = pressAt(1000 + 48, 100 + 80)
eq(rel:find("list.selectionchanged(1,0) list.selectionchanged(3,1)", 1, true) ~= nil, true,
    "list: Tormented demon, id 3 (t12680)")

local slider = native("Slider", "slider", 1000, 300, 400, 40)
slider:Setup(20, 10)
input.move(1000 + 201, 300 + 21)
tick()
input.down()
tick()
input.move(1000 + 396, 300 + 26)
tick()
input.up()
eq(tick():find("slider.release(396,26) slider.selectionchanged(20,1)", 1, true) ~= nil, true,
    "slider: released on it, the new value (t11857)")
input.move(1000 + 201, 300 + 21)
tick()
input.down()
tick()
input.move(1000 + 405, 300 + 35)
tick()
input.up()
eq(tick():find("selectionchanged", 1, true), nil, "slider: released off it, nothing (t11751)")

local carousel = native("Carousel", "carousel", 1000, 400, 220, 40)
carousel:Add(0, "One")
carousel:Add(1, "Two")
carousel:Add(2, "Three")
local press = pressAt(1000 + 203, 400 + 21)
eq(press:find("carousel.selectionchanged(0,0) carousel.selectionchanged(1,1)", 1, true) ~= nil, true,
    "carousel: the right arrow selects on the press (t13085)")
press = pressAt(1000 + 23, 400 + 24)
eq(press:find("carousel.selectionchanged(1,0) carousel.selectionchanged(0,1)", 1, true) ~= nil, true,
    "carousel: the left arrow goes back")

local radio = native("RadioGroup", "radio", 1300, 20, 200, 90)
radio:Add(0, "Cow")
radio:Add(1, "Goblin")
radio:Add(2, "Demon")
press = pressAt(1300 + 10, 20 + 69)
eq(press:find("radio.selectionchanged(0,0) radio.selectionchanged(2,1)", 1, true) ~= nil, true,
    "radio: Demon on the press (t3388)")

-- native drag config, lab 3
local dragged = layer(area, 1300, 600, 100, 60)
dragged.dragConfig.draggedComponent = dragged
listen("dragA", dragged, false)
press = pressAt(1300 + 50, 600 + 30)
eq(press, "dragA.mouserepeat(50,30)", "drag config: no press, hold or click (lab 3, A and C)")
local plain = layer(area, 1450, 600, 100, 60)
plain.dragConfig.dragDelayTicks = 0
listen("dragB", plain, false)
press = pressAt(1450 + 50, 600 + 30)
eq(press:find("dragB.click(50,30)", 1, true) ~= nil, true, "drag config without a dragged component: normal (B)")

-- clipped overhang, lab 3
local box = layer(area, 1000, 600, 100, 50)
local overhang = layer(box, 80, 10, 60, 20)
listen("overhang", overhang, false)
input.move(1500, 880)
tick()
input.move(1000 + 120, 600 + 20)
eq(tick(), "", "clip: the part of a child past its parent takes no events (lab 3)")
input.move(1000 + 90, 600 + 20)
eq(tick(), "overhang.mouseover(10,10) overhang.mouserepeat(10,10)", "clip: the part inside does")

-- layout from the lab readback
local pct = layer(area, 570, 10, 301, 101)
local centre = ui.Layer.new(pct)
centre:SetPos(0, 0, 0.5, 0.5, -0.5, -0.5)
centre:SetSize(-51, 0, 0.5, 0.5)
local Comp = world.fake.Comp
eq(("%d,%d %dx%d"):format(Comp.x(centre), Comp.y(centre), Comp.width(centre), Comp.height(centre)), "201,76 100x51",
    "layout: half up rounding, and the self part subtracted")
local right = ui.Layer.new(pct)
right:SetPos(0, 0, 1.0, 1.0, -1.0, -1.0)
right:SetSize(33, 33)
eq(("%d,%d"):format(Comp.x(right), Comp.y(right)), "334,134", "layout: -1 self puts it past the parent")

print(pass .. " passed, " .. fail .. " failed")
if fail > 0 then
    os.exit(1)
end
