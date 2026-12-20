-- a shape drawn from the wrong event, and bad data
local tile = ShapeData.new()
tile.positions = { Vector3.new(0, 0, 0), Vector3.new(512, 0, 0), Vector3.new(512, 0, 512), Vector3.new(0, 0, 512) }
tile.lines = { 0, 1, 1, 2, 2, 3, 3, 0 }

local marker = ShapeList.CreateInstance("marker")
marker:SetShapeData(tile)
local broken = ShapeData.new()
broken.positions = tile.positions
broken.lines = { 0, 9 }
_G.fixtureKept = { marker:SetShapeData(broken), marker.hasData }

Event.Draw.Subscribe("fixture-shapes-ok", function()
    ShapeList.Draw({ shapeData = tile })
end)
Event.Logic.Subscribe("fixture-shapes", function()
    pcall(ShapeList.Draw, { shapeData = tile })
end)
