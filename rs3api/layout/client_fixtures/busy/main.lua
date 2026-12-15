-- spins for as long as the tick asks; the test hands it a clock
Event.Logic.Subscribe("fixture-busy", function(e)
    local stop = clock() + e.seconds
    while clock() < stop do end
end)
