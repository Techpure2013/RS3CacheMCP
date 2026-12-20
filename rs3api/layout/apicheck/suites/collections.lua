-- Lists, combo fields, carousels and radio groups: entries, selection, events

local ways = require("ways")

local collections = { name = "collections" }

local COUNT = 100
local root

local function panel()
    root = ui.Layer.new(ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA))
    root:SetPos(20, 120)
    root:SetSize(900, 300)
    root.clickthrough = true
    return root
end

function collections.clear()
    if root ~= nil then
        root:Destroy()
        root = nil
    end
end

local function list(parent, count)
    local l = ui.List.new(parent)
    l:SetPos(0, 0)
    l:SetSize(300, 280)
    l.entryHeight = 20
    for i = 1, count or COUNT do l:Add("Entry " .. i, i) end
    return l
end

-- as Drop Log 2.0.0 makes one, 24 tall
local function combo(parent, count)
    local c = ui.ComboField.new(parent)
    c.stylesheetID = id.StyleSheet.COMBO_DEFAULT
    c:SetPos(320, 0)
    c:SetSize(240, 24)
    c.entryHeight = 24
    c.dropdownMaxVisibleEntries = 8
    for i = 1, count or COUNT do c:Add("Entry " .. i, i) end
    return c
end

-- labels, and a name to id map
local function named(n, count)
    local labels, map = {}, {}
    for i = 1, count or COUNT do
        local text = ("Entry %d %d"):format(i, n % 2)
        labels[i], map[text] = text, i
    end
    return labels, map
end

local function rebuild(target)
    return function(n)
        target:Clear()
        for i = 1, COUNT do target:Add(("Entry %d %d"):format(i, n % 2), i) end
    end
end

local function swapSelection(select)
    return function(n)
        local from, to = n % COUNT + 1, (n + 1) % COUNT + 1
        select(from, to)
    end
end

local JOBS = {
    { what = "a list of 100, every entry renamed", ways = {
        { "Clear and Add 100", "ui.List#Clear, ui.List#Add", function(p) return rebuild(list(p)) end, most = 64 },
        { "SetEntries with labels", "ui.List#SetEntries", function(p)
            local l = list(p)
            return function(n) l:SetEntries((named(n))) end
        end, most = 64 },
        { "SetEntries with a name to id map", "ui.List#SetEntries", function(p)
            local l = list(p)
            return function(n) l:SetEntries(select(2, named(n))) end
        end, most = 64 },
        { "labels made once, SetEntries", "ui.List#SetEntries", function(p)
            local l = list(p)
            local a, b = named(0), named(1)
            return function(n) l:SetEntries(n % 2 == 0 and a or b) end
        end, most = 64 },
        { "the list destroyed and made again", "ui.List.new, ui.Component#Destroy", function(p)
            local l = list(p)
            return function()
                l:Destroy()
                l = list(p)
            end
        end, most = 16 },
    } },
    { what = "a list of 100, the selection moves", ways = {
        { "UnselectAll, then select", "ui.List#UnselectAll, ui.List#SetEntrySelected", function(p)
            local l = list(p)
            return swapSelection(function(_, to)
                l:UnselectAll()
                l:SetEntrySelected(to, true, false)
            end)
        end },
        { "the old one off, the new one on", "ui.List#SetEntrySelected", function(p)
            local l = list(p)
            return swapSelection(function(from, to)
                l:SetEntrySelected(from, false, false)
                l:SetEntrySelected(to, true, false)
            end)
        end },
        { "maxSelected 1, select the new one", "ui.List#SetEntrySelected", function(p)
            local l = list(p)
            l.maxSelected = 1
            return swapSelection(function(_, to) l:SetEntrySelected(to, true, false) end)
        end },
    } },
    { what = "a list of 100, which is selected read", ways = {
        { "entries read, each one asked", "ui.List.new", function(p)
            local l = list(p)
            return function()
                for _, entry in ipairs(l.entries) do
                    local _ = entry.selected
                end
            end
        end },
        { "selectedEntries read", "ui.List.new", function(p)
            local l = list(p)
            l:SetEntrySelected(5, true, false)
            return function()
                local _ = l.selectedEntries
            end
        end },
        { "GetEntrySelected on each id", "ui.List#GetEntrySelected", function(p)
            local l = list(p)
            return function()
                for i = 1, COUNT do
                    local _ = l:GetEntrySelected(i)
                end
            end
        end },
        { "kept in a Lua table", "ui.List#SetEntrySelected", function(p)
            list(p)
            local chosen = { [5] = true }
            return function()
                for i = 1, COUNT do
                    local _ = chosen[i]
                end
            end
        end },
    } },
    { what = "a combo of 100, every entry renamed", ways = {
        { "Clear and Add 100", "ui.ComboField#Clear, ui.ComboField#Add", function(p) return rebuild(combo(p)) end, most = 64 },
        { "SetEntries with labels", "ui.ComboField#SetEntries", function(p)
            local c = combo(p)
            return function(n) c:SetEntries((named(n))) end
        end, most = 64 },
        { "SetEntries with a name to id map", "ui.ComboField#SetEntries", function(p)
            local c = combo(p)
            return function(n) c:SetEntries(select(2, named(n))) end
        end, most = 64 },
        { "Remove and Add each", "ui.ComboField#Remove, ui.ComboField#Add", function(p)
            local c = combo(p)
            return function(n)
                for i = 1, COUNT do
                    c:Remove(i)
                    c:Add(("Entry %d %d"):format(i, n % 2), i)
                end
            end
        end, most = 64 },
    } },
    { what = "a combo of 100, the selection moves", ways = {
        { "Select", "ui.ComboField#Select", function(p)
            local c = combo(p)
            return function(n) c:Select(n % COUNT + 1) end
        end },
        { "Select, no events", "ui.ComboField#Select", function(p)
            local c = combo(p)
            return function(n) c:Select(n % COUNT + 1, false) end
        end },
        { "SetEntries with the selection", "ui.ComboField#SetEntries", function(p)
            local c = combo(p)
            local labels = named(0)
            return function(n) c:SetEntries(labels, n % COUNT + 1) end
        end, most = 64 },
    } },
    { what = "a combo of 100, the selection read", ways = {
        { "selectedID and selectedLabel", "ui.ComboField.new", function(p)
            local c = combo(p)
            c:Select(5, false)
            return function()
                local _ = c.selectedID, c.selectedLabel
            end
        end },
        { "entries read", "ui.ComboField.new", function(p)
            local c = combo(p)
            return function()
                local _ = c.entries
            end
        end },
    } },
    { what = "a carousel of 100, every entry renamed", ways = {
        { "Clear and Add 100", "ui.Carousel#Clear, ui.Carousel#Add", function(p)
            local c = ui.Carousel.new(p)
            c:SetSize(300, 40)
            return function(n)
                c:Clear()
                for i = 1, COUNT do c:Add(i, ("Entry %d %d"):format(i, n % 2)) end
            end
        end, most = 64 },
        { "made again", "ui.Carousel.new, ui.Component#Destroy", function(p)
            local c
            return function(n)
                if c then c:Destroy() end
                c = ui.Carousel.new(p)
                c:SetSize(300, 40)
                for i = 1, COUNT do c:Add(i, ("Entry %d %d"):format(i, n % 2)) end
            end
        end, most = 16 },
    } },
    { what = "a radio group of 10, the choice moves", ways = {
        { "SetOptionSelected", "ui.RadioGroup#SetOptionSelected", function(p)
            local r = ui.RadioGroup.new(p)
            r:SetSize(300, 200)
            for i = 1, 10 do r:Add(i, "Option " .. i) end
            r:SetSelectionLimits(1, 1)
            return function(n) r:SetOptionSelected(n % 10 + 1, true, false) end
        end },
        { "SetEntries again", "ui.RadioGroup#SetEntries", crashed = true, function(p)
            local r = ui.RadioGroup.new(p)
            r:SetSize(300, 200)
            local map = {}
            for i = 1, 10 do map["Option " .. i] = i end
            return function() r:SetEntries(map) end
        end },
    } },
    { what = "on screen, nothing changes", shown = true, ways = {
        { "a list of 20", "ui.List.new", function(p)
            list(p, 20)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
        { "a list of 500", "ui.List.new", function(p)
            list(p, 500)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
        { "a combo of 500, closed", "ui.ComboField.new", function(p)
            combo(p, 500)
            return ways.toggle(function(shown) p.hidden = not shown end)
        end },
    } },
}

--
-- single calls
--

local plain, outcome = ways.plain, ways.outcome

local function ids(entries)
    local out = {}
    for i, entry in ipairs(entries or {}) do out[i] = entry.id end
    return table.concat(out, " ")
end

-- the ONSELECTIONCHANGED handlers that ran, in order
local function heard(t, part, subscribe, fire)
    local order = {}
    subscribe(function(name, stop)
        return function()
            order[#order + 1] = name
            return not stop
        end
    end)
    fire()
    local now = table.concat(order, " ")
    t.frames(3)
    return now, table.concat(order, " ")
end

local function listOf(count)
    return list(panel(), count or 3)
end

local function comboOf(count)
    return combo(panel(), count or 3)
end

local SELECT = "ONSELECTIONCHANGED"

local ANSWERS = {
    { "ui.List#Add", "Add: back, then the same id again: back, entries", function()
        local l = ui.List.new(panel())
        return l:Add("a", 1), l:Add("b", 1), #l.entries
    end },
    { "ui.List#SetEntries", "SetEntries with 3 labels: back, ids", function()
        local l = listOf(0)
        return l:SetEntries({ "a", "b", "c" }), ids(l.entries)
    end },
    { "ui.List#SetEntries", "SetEntries with a map, 7 selected: ids, selected", function()
        local l = listOf(0)
        l:SetEntries({ a = 5, b = 7, c = 9 }, 7)
        return ids(l.entries), ids(l.selectedEntries)
    end },
    { "ui.List#SetEntrySelected", "two selected, maxSelected as made: count, maxSelected", function()
        local l = listOf()
        l:SetEntrySelected(1, true, false)
        l:SetEntrySelected(2, true, false)
        return l.numSelectedEntries, l.maxSelected
    end },
    { "ui.List#SetEntrySelected", "maxSelected 1, then two selected: which", function()
        local l = listOf()
        l.maxSelected = 1
        l:SetEntrySelected(1, true, false)
        l:SetEntrySelected(2, true, false)
        return ids(l.selectedEntries)
    end },
    { "ui.List#Clear", "Clear with one selected: entries, selected, HasEntry", function()
        local l = listOf()
        l:SetEntrySelected(2, true, false)
        l:Clear()
        return #l.entries, l.numSelectedEntries, l:HasEntry(2)
    end },
    { "ui.List.new", "an entry's fields: text, id, selected, enabled, visible", function()
        local e = listOf().entries[2]
        return e.text, e.id, e.selected, e.enabled, e.visible
    end },
    { "ui.List.new", "entries read twice: the same table, the same entry", function()
        local l = listOf()
        local a, b = l.entries, l.entries
        return rawequal(a, b), a[1] == b[1]
    end },
    { "ui.List.new", "as made: isDropdown, then with dropdownMaxVisibleEntries 5", function()
        local l = listOf()
        local before = l.isDropdown
        l.dropdownMaxVisibleEntries = 5
        return before, l.isDropdown
    end },
    { "ui.List#SetEntrySelected", "SetEntrySelected, events on: heard now, 3 frames later", function(t)
        local l = listOf()
        return heard(t, l, function(make) l:Subscribe(ui.Hook[SELECT], "a", make("a")) end,
            function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.List#SetEntrySelected", "SetEntrySelected, events off: heard now, 3 frames later", function(t)
        local l = listOf()
        return heard(t, l, function(make) l:Subscribe(ui.Hook[SELECT], "a", make("a")) end,
            function() l:SetEntrySelected(2, true, false) end)
    end },
    { "ui.Component#Subscribe", "ONSELECTIONCHANGED, one id subscribed twice, a then b: which ran", function(t)
        local l = listOf()
        return heard(t, l, function(make)
            l:Subscribe(ui.Hook[SELECT], "x", make("a"))
            l:Subscribe(ui.Hook[SELECT], "x", make("b"))
        end, function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.Component#Subscribe", "ONSELECTIONCHANGED, two ids, the first returns false: which ran", function(t)
        local l = listOf()
        return heard(t, l, function(make)
            l:Subscribe(ui.Hook[SELECT], "a", make("a", true))
            l:Subscribe(ui.Hook[SELECT], "b", make("b"))
        end, function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.Component#Subscribe", "ONSELECTIONCHANGED, two ids, both return true: which ran", function(t)
        local l = listOf()
        return heard(t, l, function(make)
            l:Subscribe(ui.Hook[SELECT], "a", make("a"))
            l:Subscribe(ui.Hook[SELECT], "b", make("b"))
        end, function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.Component#Subscribe", "ONSELECTIONCHANGED, no id, twice, a then b: which ran", function(t)
        local l = listOf()
        return heard(t, l, function(make)
            l:Subscribe(ui.Hook[SELECT], make("a"))
            l:Subscribe(ui.Hook[SELECT], make("b"))
        end, function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.Component#Unsubscribe", "ONSELECTIONCHANGED, id a removed of a and b: which ran", function(t)
        local l = listOf()
        return heard(t, l, function(make)
            l:Subscribe(ui.Hook[SELECT], "a", make("a"))
            l:Subscribe(ui.Hook[SELECT], "b", make("b"))
            l:Unsubscribe(ui.Hook[SELECT], "a")
        end, function() l:SetEntrySelected(2, true, true) end)
    end },
    { "ui.ComboField#Add", "Add: back, the same id again: back, numEntries", function()
        local c = comboOf(0)
        return c:Add("a", 1), c:Add("b", 1), c.numEntries
    end },
    { "ui.ComboField#Select", "as made, then Select 2: selectedID, label, hasSelection, back", function()
        local c = comboOf()
        local before = ("%d %s %s"):format(c.selectedID, c.selectedLabel, tostring(c.hasSelection))
        local back = c:Select(2, false)
        return before, c.selectedID, c.selectedLabel, c.hasSelection, back
    end },
    { "ui.ComboField#SetEntries", "SetEntries with 3 labels: back, ids, selectedID", function()
        local c = comboOf(0)
        return c:SetEntries({ "a", "b", "c" }), ids(c.entries), c.selectedID
    end },
    { "ui.ComboField#Remove", "the selected entry removed: back, selectedID, numEntries", function()
        local c = comboOf()
        c:Select(2, false)
        return c:Remove(2), c.selectedID, c.numEntries
    end },
    { "ui.ComboField#Clear", "Clear with one selected: selectedID, numEntries, hasSelection", function()
        local c = comboOf()
        c:Select(2, false)
        c:Clear()
        return c.selectedID, c.numEntries, c.hasSelection
    end },
    { "ui.ComboField#Select", "Select with events as made: heard now, 3 frames later", function(t)
        local c = comboOf()
        return heard(t, c, function(make) c:Subscribe(ui.Hook[SELECT], "a", make("a")) end,
            function() c:Select(2) end)
    end },
    { "ui.Carousel#Add", "Add 3: back, selectedID, HasEntry 2", function()
        local c = ui.Carousel.new(panel())
        c:SetSize(300, 40)
        return c:Add(1, "a"), c:Add(2, "b"), c:Add(3, "c"), c.selectedID, c:HasEntry(2)
    end },
    { "ui.Carousel#Clear", "Clear: selectedID, HasEntry 2", function()
        local c = ui.Carousel.new(panel())
        c:Add(1, "a")
        c:Add(2, "b")
        c:Clear()
        return c.selectedID, c:HasEntry(2)
    end },
    { "ui.RadioGroup#SetEntries", "SetEntries a 1 b 2, limits 1 1, 2 chosen: values, count, value 0 and 1", function()
        local r = ui.RadioGroup.new(panel())
        r:SetSize(300, 100)
        r:SetEntries({ a = 1, b = 2 })
        r:SetSelectionLimits(1, 1)
        r:SetOptionSelected(2, true, false)
        local function value(i)
            local ok, v = pcall(r.GetSelectedValue, r, i)
            return ok and tostring(v) or "error"
        end
        return plain(r.selectedValues), r.numSelected, value(0), value(1)
    end },
    { "ui.RadioGroup#SetOptionSelected", "limits 1 1, option 1 then 2 chosen: values", function()
        local r = ui.RadioGroup.new(panel())
        r:SetSize(300, 100)
        r:Add(1, "a")
        r:Add(2, "b")
        r:SetSelectionLimits(1, 1)
        r:SetOptionSelected(1, true, false)
        r:SetOptionSelected(2, true, false)
        return plain(r.selectedValues)
    end },
}

local REFUSALS = {
    { "ui.List#Add", "no label", function() return listOf(0):Add(nil, 1) end },
    { "ui.List#Add", "an id as text", function() return listOf(0):Add("a", "x") end },
    { "ui.List#Add", "a label of 10000 characters", function()
        local l = listOf(0)
        return l:Add(("x"):rep(10000), 1), #l.entries[1].text
    end },
    { "ui.List#SetEntrySelected", "an id not there", function() return listOf():SetEntrySelected(99, true, false) end },
    { "ui.List#GetEntrySelected", "an id not there", function() return listOf():GetEntrySelected(99) end },
    { "ui.List#SetEntries", "not a table", function() return listOf():SetEntries("a") end },
    { "ui.List#SetEntries", "labels and a map mixed", function()
        local l = listOf(0)
        return l:SetEntries({ "a", b = 2 }), ids(l.entries)
    end },
    { "ui.List#SetEntryIcon", "sprite 99999999", function() return listOf():SetEntryIcon(1, 99999999) end },
    { "ui.ComboField#Select", "an id not there: back, selectedID", function()
        local c = comboOf()
        return c:Select(99, false), c.selectedID
    end },
    { "ui.ComboField#Remove", "an id not there", function() return comboOf():Remove(99) end },
    { "ui.ComboField#Add", "id -5: back, ids", function()
        local c = comboOf(0)
        return c:Add("a", -5), ids(c.entries)
    end },
    { "ui.RadioGroup#GetSelectedValue", "index 99", function()
        local r = ui.RadioGroup.new(panel())
        r:Add(1, "a")
        return r:GetSelectedValue(99)
    end },
    { "ui.RadioGroup#SetSelectionLimits", "least 5, most 1", function()
        return ui.RadioGroup.new(panel()):SetSelectionLimits(5, 1)
    end },
}

-- entries one part can hold
local function many(t, n, make, apis, what)
    local p = panel()
    local labels = {}
    for i = 1, n do labels[i] = "Entry " .. i end
    local part
    local kb = t.garbage(function() part = make(p, labels) end)
    t.frames(10)
    local ms, busy = t.clock.shown(ways.toggle(function(shown) p.hidden = not shown end))
    t.say("limit", apis, what, ("fine at %d: %s a frame, %s under load, %.0f KB to fill"):format(#part.entries, ms, busy, kb))
end

function collections.steps(t)
    local safe, risky = ways.steps(t, JOBS, panel), {}
    for _, probe in ipairs(ANSWERS) do
        safe[#safe + 1] = { name = "collections, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("answer", probe[1], probe[2], outcome(function() return probe[3](t) end))
        end }
    end
    for _, n in ipairs({ 1000, 5000, 20000 }) do
        risky[#risky + 1] = { name = n .. " list entries", run = function()
            many(t, n, function(p, labels)
                local l = ui.List.new(p)
                l:SetSize(300, 280)
                l:SetEntries(labels)
                return l
            end, "ui.List#SetEntries", "entries in one list")
        end }
        risky[#risky + 1] = { name = n .. " combo entries", run = function()
            many(t, n, function(p, labels)
                local c = ui.ComboField.new(p)
                c:SetSize(240, 24)
                c:SetEntries(labels)
                return c
            end, "ui.ComboField#SetEntries", "entries in one combo")
        end }
    end
    -- run 7: no columns, divide by zero
    local function radioWith(columns)
        return function()
            local r = ui.RadioGroup.new(panel())
            r:SetSize(300, 200)
            if columns then r:SetVisualParams(columns, 4, 16, 4) end
            local map = {}
            for i = 1, 10 do map["Option " .. i] = i end
            for _ = 1, 20 do
                r:SetEntries(map)
                t.frames(1)
            end
            return r.numSelected
        end
    end
    for _, probe in ipairs(REFUSALS) do
        risky[#risky + 1] = { name = "refused, " .. probe[1] .. ": " .. probe[2], run = function()
            t.say("refuse", probe[1], probe[2], outcome(probe[3]))
        end }
    end
    risky[#risky + 1] = { name = "radio SetEntries, 2 columns set", run = function()
        t.say("refuse", "ui.RadioGroup#SetEntries", "SetEntries 20 times after SetVisualParams(2, 4, 16, 4)",
            outcome(radioWith(2)))
    end }
    return safe, risky
end

return collections
