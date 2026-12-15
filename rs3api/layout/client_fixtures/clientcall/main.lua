-- gc-probe's Find scan: a short plugin loop around a client call
local found = 0
local function findOne(id)
    if Find(id) ~= nil then found = found + 1 end
end
Event.Logic.Subscribe("fixture-clientcall", function()
    for id = 0, 20000 do
        pcall(findOne, id)
    end
end)
