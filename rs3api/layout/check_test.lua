-- known answers for the layout checker

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local check = dofile(HERE .. "check.lua")
local fake = check.fake

local pass, fail = 0, 0
local function eq(got, want, label)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print("FAIL " .. label .. "\n  got  " .. tostring(got) .. "\n  want " .. tostring(want))
    end
end

local function rules(findings)
    local r = {}
    for _, f in ipairs(findings) do
        r[#r + 1] = f.rule
    end
    table.sort(r)
    return table.concat(r, ",")
end

local MUSEO13 = 28
local P11 = 66

-- widths off the real font
-- the client's own numbers, qd fontwidths
eq(fake.lineWidth(MUSEO13, "New session"), 83, "width: New session in Museo 13")
eq(fake.lineWidth(MUSEO13, "<col=ff0000>New session</col>"), 83, "width: tags take no room")
eq(fake.font(MUSEO13):GetStringWidth("ab<br>New session"), 99, "width: the client sums across a br")
fake.install()
eq(config.Font.MUSEO_SANS_13PT_REGULAR:GetStringWidth("New session"), 83, "width: a font by its config name")
eq(config.Font.NO_SUCH_FONT, nil, "width: an unknown name is nil")
eq(fake.lineCount(MUSEO13, "New session", 50), 2, "wrap: a space breaks the line")
eq(fake.lineCount(MUSEO13, "New session", 200), 1, "wrap: one line when it fits")
eq(fake.lineCount(MUSEO13, "a<br>b", 200), 2, "wrap: br breaks")

local function panel()
    local area = fake.install(800, 600)
    local win = ui.Layer.new(area)
    win:SetPos(100, 100)
    win:SetSize(200, 150)
    return win
end

local function text(parent, s, x, y, w, h, maxLines)
    local t = ui.Text.new(parent)
    t:SetPos(x, y)
    t:SetSize(w, h)
    t.content = s
    t.font = MUSEO13
    t.maxLines = maxLines or 1
    return t
end

-- clipped
local win = panel()
text(win, "New session", 0, 0, 60, 24)
eq(rules(check.run()), "clipped", "clipped: 84 wide text in a 60 box")
win = panel()
text(win, "New session", 0, 0, 90, 24)
eq(rules(check.run()), "", "clipped: fits in 90")

-- a parent width percentage counts
win = panel()
local t = text(win, "New session", 0, 0, 0, 24)
t:SetSize(0, 24, 0.3, 0)
eq(rules(check.run()), "clipped", "clipped: 30 percent of 200 is 60")
t:SetSize(0, 24, 0.5, 0)
eq(rules(check.run()), "", "clipped: 50 percent of 200 is 100, room enough")

-- cut
win = panel()
text(win, "The quick brown fox jumps over the lazy dog", 0, 0, 100, 24, 0)
eq(rules(check.run()), "cut", "cut: three lines in 24 tall")
win = panel()
text(win, "The quick brown fox jumps over the lazy dog", 0, 0, 100, 80, 0)
eq(rules(check.run()), "", "cut: room for them")
win = panel()
text(win, "Unbreakablewordthatislonger", 0, 0, 100, 80, 0)
eq(rules(check.run()), "clipped", "clipped: one word wider than a wrapping box")

-- outside
win = panel()
text(win, "Kept", 180, 0, 40, 24)
eq(rules(check.run()), "outside", "outside: past the right edge")
win = panel()
win:SetPos(700, 100)
eq(rules(check.run()), "outside", "outside: a window off the screen")
win = panel()
win:SetScrollSize(200, 400)
text(win, "Kept", 0, 300, 40, 24)
eq(rules(check.run()), "", "outside: inside a scroll area is fine")
win = panel()
text(win, "Kept", 180, 0, 40, 24).hidden = true
eq(rules(check.run()), "", "outside: hidden things are skipped")

-- overlap
win = panel()
text(win, "Kept", 0, 0, 60, 24)
text(win, "Total", 20, 10, 60, 24)
eq(rules(check.run()), "overlap", "overlap: text over text")
win = panel()
local s = ui.Sprite.new(win)
s:SetSize(100, 40)
s.sprite = 123
text(win, "Kept", 10, 8, 60, 24)
eq(rules(check.run()), "", "overlap: text on a button sprite is fine")
win = panel()
text(win, "Kept 1,234", 0, 4, 100, 24)
s = ui.Sprite.new(win)
s:SetPos(50, 0)
s:SetSize(32, 32)
s.sprite = 123
eq(rules(check.run()), "overlap", "overlap: an icon drawn over text")
win = panel()
s = ui.Sprite.new(win)
s:SetPos(50, 0)
s:SetSize(32, 32)
s.sprite = 123
text(win, "Kept 1,234", 0, 4, 100, 24)
eq(rules(check.run()), "", "overlap: text drawn over an icon is a label")
win = panel()
text(win, "Kept 1,234", 0, 4, 100, 24)
s = ui.Sprite.new(win)
s:SetPos(50, 0)
s:SetSize(32, 32)
s.sprite = 123
s:MoveToBack()
eq(rules(check.run()), "", "overlap: an icon sent to the back is under the text")
win = panel()
local field = ui.ComboField.new(win)
field:SetPos(60, 0)
field:SetSize(120, 26)
text(win, "Reward casket (medium)", 0, 4, 180, 24)
eq(rules(check.run()), "overlap", "overlap: text over a dropdown")
win = panel()
text(win, "Reward casket (medium)", 0, 4, 180, 24)
field = ui.InputField.new(win)
field:SetPos(60, 0)
field:SetSize(120, 26)
eq(rules(check.run()), "overlap", "overlap: a text box over text")
win = panel()
text(win, "Kept", 0, 4, 50, 24)
field = ui.ComboField.new(win)
field:SetPos(60, 0)
field:SetSize(120, 26)
eq(rules(check.run()), "", "overlap: a field beside text is fine")

-- listeners, per the component docs
win = panel()
local heard = {}
win:Subscribe(ui.Hook.ONCLICK, "a", function() heard[#heard + 1] = "a" return true end)
win:Subscribe(ui.Hook.ONCLICK, "b", function() heard[#heard + 1] = "b" end)
fake.fire(win, ui.Hook.ONCLICK, 1, 1)
eq(table.concat(heard, ","), "a,b", "listeners: both run, in order")
heard = {}
win:Subscribe(ui.Hook.ONCLICK, "a", function() heard[#heard + 1] = "A" return false end)
fake.fire(win, ui.Hook.ONCLICK, 1, 1)
eq(table.concat(heard, ","), "A", "listeners: same id replaces, and false stops the rest")
heard = {}
win:Unsubscribe(ui.Hook.ONCLICK, "a")
fake.fire(win, ui.Hook.ONCLICK, 1, 1)
eq(table.concat(heard, ","), "b", "listeners: unsubscribe by id")
heard = {}
win:Subscribe(ui.Hook.ONCLICK, function() heard[#heard + 1] = "d1" end)
win:Subscribe(ui.Hook.ONCLICK, function() heard[#heard + 1] = "d2" end)
fake.fire(win, ui.Hook.ONCLICK, 1, 1)
eq(table.concat(heard, ","), "b,d2", "listeners: no id is one default listener")

-- clash
local function clickable(parent, x, w)
    local b = ui.Layer.new(parent)
    b:SetPos(x, 0)
    b:SetSize(w, 24)
    b:Subscribe(ui.Hook.ONCLICK, function() end)
    return b
end
win = panel()
clickable(win, 0, 100)
clickable(win, 90, 50)
eq(rules(check.run()), "clash", "clash: two buttons overlapping")
win = panel()
clickable(win, 0, 100)
clickable(win, 104, 50)
eq(rules(check.run()), "", "clash: side by side is fine")
win = panel()
local outer = clickable(win, 0, 150)
clickable(outer, 10, 50)
eq(rules(check.run()), "", "clash: a button inside a clickable parent is fine")
win = panel()
clickable(win, 0, 100)
clickable(win, 90, 50).clickthrough = true
eq(rules(check.run()), "", "clash: a clickthrough layer takes no clicks")

-- covered
win = panel()
clickable(win, 10, 50)
clickable(win, 0, 150)
eq(rules(check.run()), "covered", "covered: a button under a later strip over it")
win = panel()
clickable(win, 0, 150)
clickable(win, 10, 50)
eq(rules(check.run()), "", "covered: a button on top of a clickable strip is fine")

-- canvas text
win = panel()
local cv = ui.Canvas.new(win)
cv:SetSize(60, 30)
cv:AddText(0, 0, "New session", MUSEO13, 0xffffffff)
eq(rules(check.run()), "clipped", "canvas: text past the canvas edge")
cv:Clear()
cv:AddText(0, 0, "Kept", MUSEO13, 0xffffffff)
eq(rules(check.run()), "", "canvas: fits")

-- unseen and unstyled
win = panel()
local bare = ui.Text.new(win)
bare:SetSize(100, 20)
bare.content = "Hidden"
eq(rules(check.run()), "unseen", "unseen: a text with no font")
bare.font = MUSEO13
eq(rules(check.run()), "", "unseen: a font draws it")
win = panel()
local tinted = ui.Rectangle.new(win)
tinted:SetSize(40, 20)
tinted.stylesheetID = 12
eq(rules(check.run()), "unstyled", "unstyled: a style on a rectangle")
win = panel()
local styledButton = ui.Button.new(win)
styledButton:SetSize(40, 20)
styledButton.stylesheetID = 12
eq(rules(check.run()), "", "unstyled: a button takes its style")

-- covers
win = panel()
-- ItemSlot's icon, inset 2 in a 40 slot
local icon = ui.Sprite.new(win)
icon:SetPos(2, 2)
icon:SetSize(36, 36)
icon:SetAssociatedObject(995, 8857)
local tag = ui.Canvas.new(win)
tag:SetSize(40, 26)
tag:AddText(2, 0, "4745", P11, 0xffff00ff)
eq(rules(check.run()), "", "covers: a count in the corner is fine")
tag:AddText(2, 11, "/8857", P11, 0xffff00ff)
eq(rules(check.run()), "covers", "covers: a second line across the item")

-- the report names where
win = panel()
text(win, "New session", 0, 0, 60, 24)
local report = check.report(check.run())
eq(report:find('Layer "New session" > Text "New session"', 1, true) ~= nil, true, "report: the path to the text")
eq(report:find("needs 83 wide, has 60", 1, true) ~= nil, true, "report: the numbers")

-- documented, absent in the client
local rg = ui.RadioGroup.new(win)
eq(rg.SetEntries, nil, "a RadioGroup has no SetEntries, as in the client")

print(pass .. " passed, " .. fail .. " failed")
if fail > 0 then
    os.exit(1)
end
