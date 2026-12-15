-- like Quest Helper's journal search: a prettyui text field with this plugin's callback
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local field

function PluginShutdown()
    field:Destroy()
end

field = prettyui.TextField.new(host, {
    width = 100,
    height = 20,
    onChange = function(_, _, value) return tostring(value) end,
})
