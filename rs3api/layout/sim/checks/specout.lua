-- The sim's parts under a static, in the columns quest-dev's part dump uses.
-- RS3_SIM_SPEC=<out.json>: written after the settle phase, then the run stops.
local S = ...
local c, clientMod = S.c, S.clientMod
local Comp = clientMod.fake.Comp
local jsonout = dofile(S.HERE .. "jsonout.lua")

-- [played] the client's type numbers, 12-20 dump
local TYPE = { Line = 0, Rectangle = 1, Text = 2, Sprite = 3, Canvas = 8, Button = 9, Layer = 20 }
local COLUMNS = { "iface", "static", "category", "dynamic", "type", "depth", "x", "y", "gx", "gy", "w", "h", "visible",
    "text", "ops", "sprite", "object", "model", "anim", "alignx", "aligny", "tiling", "flipx", "flipy", "rgba", "name" }

local function align(v)
    local s = tostring(v or "")
    if s:find("CENTRE") then return "centre" end
    if s:find("BOTTOMRIGHT") then return "end" end
    return v == nil and "" or "start"
end

local function row(k, depth)
    local p = k._props
    local b = Comp.box(k)
    -- a button's label is its text
    local text = k._kind == "Button" and k.label or p.content
    text = type(text) == "string" and text or ""
    local sprite = type(p.spriteID) == "number" and p.spriteID or (type(p.sprite) == "number" and p.sprite or -1)
    local isText = k._kind == "Text"
    return {
        p.interfaceID or -1, p.staticID or -1, p.categoryID or -1, p.dynamicID or -1, TYPE[k._kind] or -1, depth,
        Comp.x(k), Comp.y(k), b.x, b.y, b.w, b.h, Comp.visible(k),
        text:sub(1, 160), "", sprite, type(p.associatedObjectID) == "number" and p.associatedObjectID or -1, -1, -1,
        isText and align(k.alignHorizontal) or "", isText and align(k.alignVertical) or "",
        p.isTiling == true, p.isFlippedHorizontally == true, p.isFlippedVertical == true,
        k.rgba, "",
    }
end

return function(path, packed)
    local top = clientMod.fake.unwrap(c.ui.Interfaces:GetComponent(packed))
    local rows = {}
    -- dynamic children first, as the client walks
    local function walk(k, depth)
        rows[#rows + 1] = row(k, depth)
        local kids = {}
        for _, ch in ipairs(k._children or {}) do
            if ch._props and not ch._destroyed and ch._props.categoryID ~= -1 then kids[#kids + 1] = ch end
        end
        for _, ch in ipairs(k._children or {}) do
            if ch._props and not ch._destroyed and ch._props.categoryID == -1 then kids[#kids + 1] = ch end
        end
        for _, ch in ipairs(kids) do walk(ch, depth + 1) end
    end
    walk(top, 0)
    local f = assert(io.open(path, "w"))
    f:write(jsonout.encode({ columns = COLUMNS, rows = rows }))
    f:close()
    io.stderr:write(("spec: %d parts under %d to %s\n"):format(#rows, packed, path))
end
