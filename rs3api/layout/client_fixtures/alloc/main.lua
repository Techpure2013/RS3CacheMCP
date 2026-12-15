-- a known allocation per tick: one 10000 byte string
local keep
Event.Logic.Subscribe("fixture-alloc", function(e)
    keep = string.rep("x", 10000) .. tostring(e.n)
end)
