-- four conditions play never makes true
local st = { viewMode = "list" }
local read = { sips = {} }
hits = {}

Event.Logic.Subscribe("forceTestLogic", function()
    local wanted = nil
    if wanted ~= nil then
        hits.localSet = true
    end
    if st.viewMode == "detail" then
        hits.fieldSet = true
    end
    local days = {}
    if #days > 1 then
        hits.lengthSet = true
    end
    for _, d in ipairs(read.sips) do
        hits.loopRan = d ~= nil
    end
    local ok, err = pcall(function() return 1 end)
    if not ok then
        hits.handled = err
        error("handler gave up: " .. err)
    end
end)

-- nothing calls this
local function neverCalled(count, name)
    hits.called = count .. name
end
tools = { neverCalled = neverCalled }
