-- gc-probe's window loads: a prettyui window, made and destroyed
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local win = prettyui.Window.new(host, { title = "fixture", x = 0, y = 0, width = 200, height = 120, resizable = true })
win.root.hidden = true
win:Destroy()
