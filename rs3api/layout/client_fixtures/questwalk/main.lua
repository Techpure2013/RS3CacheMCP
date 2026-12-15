-- a quest opened by a click, its steps keyed on the progress var
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local seen = {}
local function onStep(v)
    if v == 5 then
        seen.start = true
    elseif v == 20 then
        seen.middle = true
    elseif v == 60 then
        seen.late = true
    elseif v == 100 then
        seen.done = true
    end
end

local function open()
    local quest = require("quest")
    local master = config.Quest.ASH1.masterQuestVars[1].varPlayer
    local base = master.baseVar
    local mask, shift = master.varBitMask, 0
    while mask ~= 0 and mask & 1 == 0 do
        mask, shift = mask >> 1, shift + 1
    end
    onStep(master.value)
    Event.VarTransmit.Subscribe("questwalk", function(e)
        if e.var.configName ~= base.configName then return end
        local v = (e.newValue >> shift) & mask
        if quest.steps[v] then onStep(v) end
    end)
end

local button = ui.Layer.new(host)
button:SetPos(200, 200)
button:SetSize(80, 30)
button:Subscribe(ui.Hook.ONCLICK, open)
