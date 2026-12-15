-- spins inside a coroutine for as long as the tick asks
Event.Logic.Subscribe("fixture-cobusy", function(e)
    local co = coroutine.create(function()
        local stop = clock() + e.seconds
        while clock() < stop do end
    end)
    coroutine.resume(co)
end)
