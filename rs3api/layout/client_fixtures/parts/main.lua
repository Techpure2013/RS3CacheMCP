-- a row a monster, no maximum
local host = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
local page = ui.Layer.new(host)

local function row()
    local text = ui.Text.new(page)
    return text
end

return {
    draw = function(monsters)
        for _ in ipairs(monsters) do
            row()
        end
    end,
    few = function(monsters)
        for i in ipairs(monsters) do
            if i > 10 then break end
            row()
        end
    end,
    clear = function() page:DeleteAll() end,
    drop = function() page:Destroy() end,
}
