-- a list of 30 rows, 5 in view, scrolled by the wheel
_G.rowClicks = {}
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local list = ui.Layer.new(host)
list:SetPos(100, 100)
list:SetSize(200, 100)
list:SetScrollSize(200, 600)
local top = 0
list:Subscribe(ui.Hook.ONSCROLLWHEEL, function(_, delta)
    top = math.max(0, math.min(500, top + delta * 20))
    list:SetScrollPos(0, top)
end)
for i = 1, 30 do
    local row = ui.Text.new(list)
    row:SetPos(0, (i - 1) * 20)
    row:SetSize(200, 20)
    row.content = "row " .. i
    row:Subscribe(ui.Hook.ONCLICK, function() _G.rowClicks[i] = true end)
end
