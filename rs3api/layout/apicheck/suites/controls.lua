-- Input fields, checks and buttons: labels, ticks, typed text, events

local ways = require("ways")

local controls = { name = "controls" }

local ROW = 20
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 420)
    root.clickthrough = true
    return root
end

function controls.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

-- ten a row, as a settings page
local function at(i)
    return ((i - 1) % 10) * 88, ((i - 1) // 10) * 30
end

local function button(parent, i)
    local b = ui.Button.new(parent)
    b.stylesheetID = id.StyleSheet.BUTTON_DEFAULT_LEGACY
    b:SetPos(at(i or 1))
    b:SetSize(80, 26)
    b.label = "Button"
    return b
end

local function check(parent, i)
    local c = ui.Check.new(parent)
    c.stylesheetID = id.StyleSheet.CHECKBOX_DEFAULT
    c:SetPos(at(i or 1))
    c:SetSize(80, 24)
    c.label = "Check"
    return c
end

-- as Drop Log 2.0.0 makes one
local function field(parent, i, filter, most)
    local f = ui.InputField.new(parent)
    f.stylesheetID = id.StyleSheet.INPUT_DEFAULT
    f:SetPos(at(i or 1))
    f:SetSize(80, 26)
    f:Setup(ui.TextContentVisibilityMode.VISIBLE, filter or ui.InputFieldFilterMode.NONE, most or 9999)
    return f
end

local function row(make, parent, n)
    local out = {}
    for i = 1, n or ROW do out[i] = make(parent, i) end
    return out
end

-- labels made once
local OPTION, CHOICE = {}, {}
for i = 1, 100 do
    OPTION[i], CHOICE[i] = "Option " .. i, "Choice " .. i
end

-- the one set on run n
local function wanted(n, i)
    return i == n % ROW + 1
end

local function label(n, i)
    return wanted(n, i) and CHOICE[i] or OPTION[i]
end

local JOBS = {
    { what = "20 button labels, all changed", ways = {
        { "label", "ui.Button.new", function(p)
            local bs = row(button, p)
            return function(n)
                local names = n % 2 == 0 and OPTION or CHOICE
                for i, b in ipairs(bs) do b.label = names[i] end
            end
        end },
        { "text.content", "ui.Button.new", function(p)
            local bs = row(button, p)
            return function(n)
                local names = n % 2 == 0 and OPTION or CHOICE
                for i, b in ipairs(bs) do b.text.content = names[i] end
            end
        end },
    } },
    { what = "20 button labels refreshed, one moves", ways = {
        { "every label written", "ui.Button.new", function(p)
            local bs = row(button, p)
            return function(n)
                for i, b in ipairs(bs) do b.label = label(n, i) end
            end
        end },
        { "label read, written when it differs", "ui.Button.new", function(p)
            local bs = row(button, p)
            return function(n)
                for i, b in ipairs(bs) do
                    local want = label(n, i)
                    if b.label ~= want then b.label = want end
                end
            end
        end },
        { "kept in a Lua table, written when it differs", "ui.Button.new", function(p)
            local bs, shown = row(button, p), {}
            return function(n)
                for i, b in ipairs(bs) do
                    local want = label(n, i)
                    if shown[i] ~= want then
                        b.label, shown[i] = want, want
                    end
                end
            end
        end },
    } },
    { what = "20 checks refreshed, one moves", ways = {
        { "every value written", "ui.Check.new", function(p)
            local cs = row(check, p)
            return function(n)
                for i, c in ipairs(cs) do c.value = wanted(n, i) end
            end
        end },
        { "value read, written when it differs", "ui.Check.new", function(p)
            local cs = row(check, p)
            return function(n)
                for i, c in ipairs(cs) do
                    local want = wanted(n, i)
                    if c.value ~= want then c.value = want end
                end
            end
        end },
        { "kept in a Lua table, written when it differs", "ui.Check.new", function(p)
            local cs, shown = row(check, p), {}
            return function(n)
                for i, c in ipairs(cs) do
                    local want = wanted(n, i)
                    if shown[i] ~= want then
                        c.value, shown[i] = want, want
                    end
                end
            end
        end },
    } },
    { what = "20 on and off controls, all flipped", ways = {
        { "Check value", "ui.Check.new", function(p)
            local cs = row(check, p)
            return function(n)
                for _, c in ipairs(cs) do c.value = n % 2 == 0 end
            end
        end },
        { "Button isToggled", "ui.Button.new", function(p)
            local bs = row(button, p)
            for _, b in ipairs(bs) do b.canToggle = true end
            return function(n)
                for _, b in ipairs(bs) do b.isToggled = n % 2 == 0 end
            end
        end },
    } },
    { what = "10 text boxes refreshed, one moves", ways = {
        { "every content written", "ui.InputField.new", function(p)
            local fs = row(field, p, 10)
            return function(n)
                for i, f in ipairs(fs) do f.content = label(n, i) end
            end
        end },
        { "content read, written when it differs", "ui.InputField.new", function(p)
            local fs = row(field, p, 10)
            return function(n)
                for i, f in ipairs(fs) do
                    local want = label(n, i)
                    if f.content ~= want then f.content = want end
                end
            end
        end },
        { "kept in a Lua table, written when it differs", "ui.InputField.new", function(p)
            local fs, shown = row(field, p, 10), {}
            return function(n)
                for i, f in ipairs(fs) do
                    local want = label(n, i)
                    if shown[i] ~= want then
                        f.content, shown[i] = want, want
                    end
                end
            end
        end },
    } },
    { what = "what 10 text boxes hold, read", ways = {
        { "content read", "ui.InputField.new", function(p)
            local fs = row(field, p, 10)
            for i, f in ipairs(fs) do f.content = OPTION[i] end
            return function()
                for _, f in ipairs(fs) do
                    local _ = f.content
                end
            end
        end },
        { "kept from ONCONTENTCHANGED", "ui.Component#Subscribe", function(p)
            local fs, typed = row(field, p, 10), {}
            for i, f in ipairs(fs) do
                f.content, typed[i] = OPTION[i], OPTION[i]
                f:Subscribe(ui.Hook.ONCONTENTCHANGED, "apicheck", function(_, _, text) typed[i] = text end)
            end
            return function()
                for i = 1, #fs do
                    local _ = typed[i]
                end
            end
        end },
    } },
    { what = "a text box scrolled out of view and back", ways = {
        { "five colours to 0 and back", "ui.InputField.new", function(p)
            local f = field(p)
            f.content = "typed"
            local kept = { f.text.rgba, f.emptyTextRGBA, f.caretRGBA, f.selectionHighlightRGBA }
            return function(n)
                if n % 2 == 0 then
                    f.text.rgba, f.text.isShadowed, f.emptyTextRGBA, f.caretRGBA, f.selectionHighlightRGBA = 0, false, 0, 0, 0
                else
                    f.text.rgba, f.emptyTextRGBA, f.caretRGBA, f.selectionHighlightRGBA = table.unpack(kept)
                    f.text.isShadowed = true
                end
            end
        end },
        { "hidden", "ui.InputField.new", function(p)
            local f = field(p)
            f.content = "typed"
            return function(n) f.hidden = n % 2 == 0 end
        end },
    } },
    { what = "a page of 20 buttons swapped for another", ways = {
        { "destroyed and made again", "ui.Button.new, ui.Component#Destroy", function(p)
            local page = ui.Layer.new(p)
            page:SetSize(900, 420)
            row(button, page)
            return function()
                page:Destroy()
                page = ui.Layer.new(p)
                page:SetSize(900, 420)
                row(button, page)
            end
        end, most = 16 },
        { "two pages kept, hidden and shown", "ui.Button.new", function(p)
            local a, b = ui.Layer.new(p), ui.Layer.new(p)
            a:SetSize(900, 420)
            b:SetSize(900, 420)
            row(button, a)
            row(button, b)
            return function(n)
                a.hidden, b.hidden = n % 2 == 0, n % 2 == 1
            end
        end },
        { "one page relabelled", "ui.Button.new", function(p)
            local bs = row(button, p)
            return function(n)
                local names = n % 2 == 0 and OPTION or CHOICE
                for i, b in ipairs(bs) do b.label = names[i] end
            end
        end },
    } },
    { what = "on screen, nothing changes", shown = true, ways = {
        { "20 buttons", "ui.Button.new", function(p)
            row(button, p)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
        { "100 buttons", "ui.Button.new", function(p)
            row(button, p, 100)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
        { "20 checks", "ui.Check.new", function(p)
            row(check, p)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
        { "10 text boxes", "ui.InputField.new", function(p)
            local fs = row(field, p, 10)
            for i, f in ipairs(fs) do f.content = OPTION[i] end
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
    } },
}

--
-- single calls
--

local outcome = ways.outcome

-- every hook call: (first, second) after the part
local function heard(t, subscribe, fire)
    local got = {}
    subscribe(function(_, a, b)
        got[#got + 1] = ("(%s %s)"):format(tostring(a), tostring(b))
    end)
    fire()
    local now = table.concat(got, " ")
    t.frames(3)
    return now, table.concat(got, " ")
end

local function fieldWith(filter, most)
    return field(panel(), 1, filter, most)
end

local FILTER = "ui.InputFieldFilterMode"

local ANSWERS = {
    { "ui.InputField.new", "as made: content, maxLength, filterMode, visibility, inputMode, emptyText", function()
        local f = ui.InputField.new(panel())
        return f.content, f.maxLength, f.filterMode, f.visibility, f.inputMode, f.emptyText
    end },
    { "ui.InputField#Setup", "Setup VISIBLE NONE 5, content of 8: content, maxLength", function()
        local f = fieldWith(nil, 5)
        f.content = "abcdefgh"
        return f.content, f.maxLength
    end },
    { "ui.InputField#Setup", "Setup NUMERIC, content 12a: content, contentQuantity", function()
        local f = fieldWith(ui.InputFieldFilterMode.NUMERIC)
        f.content = "12a"
        return f.content, f.contentQuantity
    end },
    { "ui.InputField#Setup", "Setup QUANTITY: contentQuantity of 1k, 1.5m, 2b", function()
        local f = fieldWith(ui.InputFieldFilterMode.QUANTITY)
        local out = {}
        for _, typed in ipairs({ "1k", "1.5m", "2b" }) do
            f.content = typed
            out[#out + 1] = ("%s=%s"):format(typed, tostring(f.contentQuantity))
        end
        return table.concat(out, " ")
    end },
    { "ui.InputField#Setup", "Setup NONE: contentQuantity of 42", function()
        local f = fieldWith()
        f.content = "42"
        return f.contentQuantity
    end },
    { "ui.InputField#Setup", "Setup HIDDEN, content abc: content", function()
        local f = ui.InputField.new(panel())
        f:Setup(ui.TextContentVisibilityMode.HIDDEN, ui.InputFieldFilterMode.NONE, 20)
        f.content = "abc"
        return f.content
    end },
    { "ui.InputField.new", "text.content set: content, text.content", function()
        local f = fieldWith()
        f.text.content = "abc"
        return f.content, f.text.content
    end },
    { "ui.InputField.new", "content set: text.content", function()
        local f = fieldWith()
        f.content = "abc"
        return f.text.content
    end },
    { "ui.InputField.new", "content set, ONCONTENTCHANGED: heard now, 3 frames later", function(t)
        local f = fieldWith()
        return heard(t, function(hear) f:Subscribe(ui.Hook.ONCONTENTCHANGED, "a", hear) end,
            function() f.content = "abc" end)
    end },
    { "ui.InputField.new", "content set to what it holds, ONCONTENTCHANGED: heard now, 3 frames later", function(t)
        local f = fieldWith()
        f.content = "abc"
        return heard(t, function(hear) f:Subscribe(ui.Hook.ONCONTENTCHANGED, "a", hear) end,
            function() f.content = "abc" end)
    end },
    { "ui.Check.new", "as made: value, label, buttonSize, alignment", function()
        local c = ui.Check.new(panel())
        return c.value, c.label, c.buttonSize, c.alignment
    end },
    { "ui.Check.new", "value set true, ONBUTTONPRESSED: heard now, 3 frames later", function(t)
        local c = check(panel())
        return heard(t, function(hear) c:Subscribe(ui.Hook.ONBUTTONPRESSED, "a", hear) end,
            function() c.value = true end)
    end },
    { "ui.Check.new", "buttonSize 300: buttonSize", function()
        local c = check(panel())
        c.buttonSize = 300
        return c.buttonSize
    end },
    { "ui.Check.new", "label set: text.content", function()
        local c = check(panel())
        c.label = "abc"
        return c.text.content
    end },
    { "ui.Button.new", "as made: canToggle, isToggled, mode, label, associatedObjectID", function()
        local b = ui.Button.new(panel())
        return b.canToggle, b.isToggled, b.mode, b.label, b.associatedObjectID
    end },
    { "ui.Button.new", "isToggled set true, canToggle as made: isToggled", function()
        local b = button(panel())
        b.isToggled = true
        return b.isToggled
    end },
    { "ui.Button.new", "canToggle true, isToggled set true: isToggled", function()
        local b = button(panel())
        b.canToggle = true
        b.isToggled = true
        return b.isToggled
    end },
    { "ui.Button.new", "isToggled set true, ONBUTTONPRESSED: heard now, 3 frames later", function(t)
        local b = button(panel())
        b.canToggle = true
        return heard(t, function(hear) b:Subscribe(ui.Hook.ONBUTTONPRESSED, "a", hear) end,
            function() b.isToggled = true end)
    end },
    { "ui.Button.new", "text.content set: label", function()
        local b = button(panel())
        b.text.content = "abc"
        return b.label
    end },
    { "ui.Button.new", "label set, then a stylesheet: label", function()
        local b = ui.Button.new(panel())
        b.label = "abc"
        b.stylesheetID = id.StyleSheet.BUTTON_DEFAULT_LEGACY
        return b.label
    end },
    { "ui.Button.new", "text read twice: the same table, equal", function()
        local b = button(panel())
        local x, y = b.text, b.text
        return rawequal(x, y), x == y
    end },
}

local REFUSALS = {
    { "ui.InputField#Setup", "no arguments", function() return ui.InputField.new(panel()):Setup() end },
    { "ui.InputField#Setup", "maxLength 0, content abc: content", function()
        local f = fieldWith(nil, 0)
        f.content = "abc"
        return f.content, f.maxLength
    end },
    { "ui.InputField#Setup", "maxLength -1, content abc: content", function()
        local f = fieldWith(nil, -1)
        f.content = "abc"
        return f.content, f.maxLength
    end },
    { "ui.InputField.new", "content set before Setup: content, maxLength", function()
        local f = ui.InputField.new(panel())
        f.content = "abc"
        return f.content, f.maxLength
    end },
    { "ui.InputField.new", "content set to 5: content, its type", function()
        local f = fieldWith()
        f.content = 5
        return f.content, type(f.content)
    end },
    { "ui.InputField.new", "content set to nil", function()
        local f = fieldWith()
        f.content = nil
        return f.content
    end },
    { "ui.InputField.new", "content with a line break: content", function()
        local f = fieldWith()
        f.content = "a\nb"
        return #f.content
    end },
    { "ui.InputField.new", "NUMERIC, content set to abc: content", function()
        local f = fieldWith(ui.InputFieldFilterMode.NUMERIC)
        f.content = "abc"
        return f.content, f.contentQuantity
    end },
    { "ui.Check.new", "value set to yes", function()
        local c = check(panel())
        c.value = "yes"
        return c.value
    end },
    { "ui.Check.new", "value set to nil", function()
        local c = check(panel())
        c.value = nil
        return c.value
    end },
    { "ui.Button.new", "label set to nil", function()
        local b = button(panel())
        b.label = nil
        return b.label
    end },
    { "ui.Button.new", "isToggled set to x", function()
        local b = button(panel())
        b.isToggled = "x"
        return b.isToggled
    end },
}

-- out of range enums, run last
local ENUMS = {
    { "ui.InputField.new", "filterMode 99", function()
        local f = fieldWith()
        f.filterMode = 99
        return f.filterMode
    end },
    { "ui.Check.new", "alignment 99", function()
        local c = check(panel())
        c.alignment = 99
        return c.alignment
    end },
    { "ui.Button.new", "mode 99", function()
        local b = button(panel())
        b.mode = 99
        return b.mode
    end },
}

-- how much one screen holds
local function load(t, apis, what, make)
    local p = panel()
    local got
    local kb = t.garbage(function() got = make(p) end)
    t.frames(10)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", apis, what, ("fine at %s: %s a frame, %s under load, %.0f KB to make"):format(got, ms, busy, kb))
end

local function buttons(n)
    return function(p)
        for i = 1, n do
            local b = ui.Button.new(p)
            b.stylesheetID = id.StyleSheet.BUTTON_DEFAULT_LEGACY
            b:SetPos(((i - 1) % 25) * 36, ((i - 1) // 25) * 13)
            b:SetSize(34, 12)
            b.label = OPTION[i % 100 + 1]
        end
        return n
    end
end

local function typed(n)
    return function(p)
        local f = field(p, 1, nil, n)
        f:SetSize(880, 400)
        f.content = ("x"):rep(n)
        return #f.content
    end
end

local function probes(t, list, box, prefix, into)
    for _, probe in ipairs(list) do
        into[#into + 1] = { name = prefix .. probe[1] .. ": " .. probe[2], run = function()
            t.say(box, probe[1], probe[2], outcome(function() return probe[3](t) end))
        end }
    end
end

function controls.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    probes(t, ANSWERS, "answer", "controls, ", safe)
    for _, n in ipairs({ 200, 800 }) do
        risky[#risky + 1] = { name = n .. " buttons", run = function()
            load(t, "ui.Button.new", "buttons on screen", buttons(n))
        end }
    end
    for _, n in ipairs({ 1000, 10000, 100000 }) do
        risky[#risky + 1] = { name = n .. " characters in a text box", run = function()
            load(t, "ui.InputField#Setup", "characters in one text box", typed(n))
        end }
    end
    probes(t, REFUSALS, "refuse", "refused, ", risky)
    probes(t, ENUMS, "refuse", "refused, ", risky)
    return safe, risky
end

return controls
