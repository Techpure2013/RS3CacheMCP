-- PersistentDB:Clear on a save of its own, for API Check.
-- Does nothing unless API Check asked, through the shared _G.

local box = rawget(_G, "apicheckClear")

local function count()
    local n = 0
    PersistentDB:IterateEntries(function() n = n + 1 end)
    return n
end

-- 50 keys, Clear, then one key after
local function first()
    for i = 1, 50 do PersistentDB:SetInt("clear:" .. i, i) end
    box.before = count()
    -- may return nothing: tostring() would throw
    local got = table.pack(PersistentDB:Clear())
    box.returned = got.n == 0 and "nothing" or tostring(got[1])
    box.after = count()
    box.gone = tostring(PersistentDB:GetInt("clear:1"))
    PersistentDB:SetString("written after", "yes")
    box.stage = "cleared"
end

-- what a fresh load finds, then empty again
local function second()
    box.reloaded = count()
    box.kept = tostring(PersistentDB:GetString("written after"))
    PersistentDB:Clear()
    box.stage = "done"
end

if type(box) == "table" then
    log("api-check-clear: asked at " .. tostring(box.stage))
    if box.stage == "asked" then first() elseif box.stage == "reload" then second() end
end
