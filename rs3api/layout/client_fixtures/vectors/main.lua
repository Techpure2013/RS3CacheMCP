-- the vector page's examples, as asserts
local function near(a, b) return math.abs(a - b) < 1e-9 end

local v = Vector2.new(0.3, 10.0)
v = v + Vector2.new(5.0, 0.1)
assert(near(v.x, 5.3) and near(v.y, 10.1), "Vector2 add")
assert(near(v:Dot(Vector2.new(1.0, 0.0)), 5.3), "Dot")
assert(near(v.u, 5.3) and near(v.v, 10.1), "u/v alias")

local w = Vector3.new(5.0)
assert(w.x == 5 and w.y == 5 and w.z == 5, "one number fills every element")
w.y = -3.1
w.z = w.z - 9.5
w = w:Abs()
assert(near(w.x, 5.0) and near(w.y, 3.1) and near(w.z, 4.5), "Abs")

local colour = Vector4.new(1.0, 0.5, 0.0, 1.0)
colour = colour * Vector4.new(1.0, 0.0, 0.0, 1.0)
assert(colour.r == 1 and colour.g == 0 and colour.b == 0 and colour.a == 1, "Vector4 multiply and rgba")
local rgbOnly = colour.rgb + Vector3.new(0.0, 0.3, 0.7)
assert(near(rgbOnly.x, 1.0) and near(rgbOnly.y, 0.3) and near(rgbOnly.z, 0.7), "rgb and Vector3 add")

-- Quest Helper's instance_set.lua line
local translation = Vector3.new(1, 2, 3) + Vector3.new(0, 78, 0)
assert(translation.y == 80, "Vector3 add")
assert(Vector3.new(1, 0, 0):Cross(Vector3.new(0, 1, 0)) == Vector3.new(0, 0, 1), "Cross and ==")
assert(near(Vector3.new(3, 4, 0).length, 5), "length")
VECTORS_OK = true
