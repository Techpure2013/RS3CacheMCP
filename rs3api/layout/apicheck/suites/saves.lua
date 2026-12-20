-- Saved strings read back, by size

local saves = { name = "saves" }

function saves.clear() end

-- a string of n bytes, read back
local function size(t, n)
    local key = "apicheck size " .. n
    local text = ("x"):rep(n)
    PersistentDB:SetString(key, text)
    local back = PersistentDB:GetString(key)
    PersistentDB:Delete(key)
    t.say("limit", "PersistentDB#GetString", "a saved string read back",
        ("fine at %d bytes: %s"):format(n, back == text and "the same" or ("%d came back"):format(#(back or ""))))
end

-- every size could take the client down
function saves.steps(t)
    local risky = {}
    for _, n in ipairs({ 3000, 4000, 4096, 5000, 8000, 16000 }) do
        risky[#risky + 1] = { name = n .. " byte saved string", run = function() size(t, n) end }
    end
    return {}, risky
end

return saves
