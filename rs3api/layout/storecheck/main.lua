-- Store Check: does reading back a saved "" crash the load

local function print(text)
    log("[storecheck] " .. text)
end

-- 0.4.0: a non-empty value first, as a control
if not PersistentDB:CheckExists("dash") then
    PersistentDB:SetString("dash", "-")
end
print(("control read back: %q"):format(PersistentDB:GetString("dash")))

if PersistentDB:CheckExists("blank") then
    print("reading the saved empty string now")
    print(("read it back: %q"):format(PersistentDB:GetString("blank")))
else
    PersistentDB:SetString("blank", "")
    print("saved an empty string. prl store-check to read it back")
end
