-- a destroyed layer's hooks: one closure over a big table, one stand-in let go
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local layer = ui.Layer.new(host)

local big = {}
for i = 1, 1000 do big[i] = { id = i, name = "row " .. i } end
layer:Subscribe(ui.Hook.ONMOUSEOVER, function() return #big end)

local ref = { fn = function() return #big end }
layer:Subscribe(ui.Hook.ONCLICK, function(...)
    local call = ref.fn
    if call ~= nil then return call(...) end
end)
ref.fn = nil

layer:Destroy()
