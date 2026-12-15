-- like gc-probe: a tick handler, nothing else
_G.fixtureLoads = (_G.fixtureLoads or 0) + 1
local ticks = 0
Event.Logic.Subscribe("fixture-plain", function() ticks = ticks + 1 end)
