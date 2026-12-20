-- The same job done several ways, each measured alone

local ways = {}

local SETTLE = 10
-- changes in one frame
local GARBAGE_RUNS = 5

-- for things the client keeps drawing by itself
function ways.toggle(set)
    local was
    return function(shown)
        if shown ~= was then
            set(shown)
            was = shown
        end
    end
end

local function measure(t, job, way, open)
    local name, apis, make, most = way[1], way[2], way[3], way.most or 1024
    local parent = open()
    local run
    local kept = t.kept(function() run = make(parent) end)
    t.frames(SETTLE)
    local result
    if job.shown then
        run(false)
        run(true)
        local garbage = t.garbage(function() run(true) end)
        local ms, busy = t.clock.shown(run)
        result = ("%s a frame, %s under load, garbage %.1f KB a frame"):format(ms, busy, garbage)
    else
        run(1)
        local runs = math.min(GARBAGE_RUNS, most)
        local garbage = t.garbage(function()
            for n = 1, runs do run(n + 1) end
        end) / runs
        local cost = t.clock.cost(run, most)
        result = ("%s a change%s, garbage %.1f KB (x%d)"):format(cost.each,
            cost.once and (", %s once a frame"):format(cost.once) or "", garbage, cost.times)
    end
    t.say("ways", apis, job.what .. ": " .. name, ("%s, keeps %.1f KB"):format(result, kept))
end

-- a call's answer, short enough for one line
function ways.plain(value)
    local kind = type(value)
    if value == nil or kind == "boolean" or kind == "number" or kind == "string" then return tostring(value) end
    if kind == "table" then
        local parts = {}
        for i = 1, math.min(#value, 4) do parts[i] = ways.plain(value[i]) end
        return ("[%d: %s]"):format(#value, table.concat(parts, " "))
    end
    return "an object"
end

function ways.outcome(fn)
    local got = table.pack(pcall(fn))
    if not got[1] then
        return "error: " .. tostring(got[2]):gsub("%s+", " ")
    end
    local out = {}
    for i = 2, got.n do out[#out + 1] = ways.plain(got[i]) end
    return #out > 0 and table.concat(out, ", ") or "nothing back"
end

function ways.steps(t, jobs, open)
    local steps = {}
    for _, job in ipairs(jobs) do
        for _, way in ipairs(job.ways) do
            steps[#steps + 1] = {
                name = job.what .. ": " .. way[1],
                crashed = way.crashed,
                run = function() measure(t, job, way, open) end,
            }
        end
    end
    return steps
end

return ways
