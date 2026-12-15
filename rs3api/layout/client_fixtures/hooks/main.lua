-- gc-probe's hook and unhooked trials
_G.markers = _G.markers or setmetatable({}, { __mode = "k" })
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)

local function try(name, unsubscribe)
    local marker = {}
    _G.markers[marker] = name
    local layer = ui.Layer.new(host)
    layer:Subscribe(ui.Hook.ONMOUSEOVER, function() return marker end)
    if unsubscribe then layer:Unsubscribe(ui.Hook.ONMOUSEOVER) end
    layer:Destroy()
end

try("hook")
try("unhooked", true)
