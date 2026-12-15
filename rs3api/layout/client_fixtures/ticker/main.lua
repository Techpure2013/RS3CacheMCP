-- a tick handler that counts
_G.tickerCalls = _G.tickerCalls or 0
Event.Logic.Subscribe("fixture-ticker", function() _G.tickerCalls = _G.tickerCalls + 1 end)
