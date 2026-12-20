-- Steps and results, on disk as they happen.

local note = {}

-- a new number starts the run over
local RUN = "31"
-- no step running
local IDLE = "-"
local results, prefix = 0, ""

local function read(key)
    return PersistentDB:CheckExists(key) and PersistentDB:GetString(key) or ""
end

local function key(kind, i)
    return ("%s%s %03d"):format(prefix, kind, i)
end

-- each run keeps its own keys
function note.load(steps, print)
    local run = RUN .. "/" .. steps
    prefix = run .. " "
    if read("run") ~= run then
        PersistentDB:SetString("run", run)
    end
    results = tonumber(read(prefix .. "results")) or 0
    local last = tonumber(read(prefix .. "running"))
    if last then
        print(("the client died during step %d"):format(last))
        PersistentDB:SetString(key("crashed", last), "1")
        PersistentDB:SetString(prefix .. "running", IDLE)
    end
end

function note.done(i)
    return PersistentDB:CheckExists(key("done", i))
end

function note.crashed(i)
    return PersistentDB:CheckExists(key("crashed", i))
end

function note.start(i)
    PersistentDB:SetString(prefix .. "running", tostring(i))
end

function note.stop()
    PersistentDB:SetString(prefix .. "running", IDLE)
end

function note.finish(i)
    PersistentDB:SetString(key("done", i), "1")
    note.stop()
end

function note.result(line)
    results = results + 1
    PersistentDB:SetString(key("result", results), line)
    PersistentDB:SetString(prefix .. "results", tostring(results))
end

return note
