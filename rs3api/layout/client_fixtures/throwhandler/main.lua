-- a tick handler that always throws
_G.throwCalls = 0
Event.Logic.Subscribe("fixture-throw", function()
    _G.throwCalls = _G.throwCalls + 1
    error("fixture error")
end)
