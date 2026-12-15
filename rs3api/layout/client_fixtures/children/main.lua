-- a child's callback, its parent destroyed
_G.childMarkers = setmetatable({}, { __mode = "k" })
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local parent = ui.Layer.new(host)
local marker = {}
_G.childMarkers[marker] = "child"
ui.Layer.new(parent):Subscribe(ui.Hook.ONMOUSEOVER, function() return marker end)
parent:Destroy()
