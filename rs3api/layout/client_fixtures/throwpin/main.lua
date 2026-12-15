-- odd loads make one keyless Unsubscribe that throws, caught
_G.pinLoads = (_G.pinLoads or 0) + 1
if _G.pinLoads % 2 == 1 then
    local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
    local layer = ui.Layer.new(host)
    _G.pinThrew = not pcall(function() layer:Unsubscribe(ui.Hook.ONMOUSEOVER) end)
    layer:Destroy()
end
