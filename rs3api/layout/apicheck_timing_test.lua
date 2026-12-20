-- api-check's clock against a client whose costs are known
-- usage: lua apicheck_timing_test.lua [seeds]

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local timing = dofile(HERE .. "apicheck/timing.lua")
local SEEDS = tonumber(arg and arg[1]) or 20

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL  " .. name .. "  " .. (detail or ""))
    end
end

-- script ms of this frame
local script
-- spin speed; drift moves it like a CPU boosting
local speed = 1
timing.spin = function(units) script = script + units * 0.012 * speed end

-- drifting scene, random hitches
local function client(opts)
    local n = 0
    script = 0
    return function()
        n = n + 1
        speed = opts.drift and 1 + opts.drift * math.sin(n / 70) or 1
        local drift = 3 * math.sin(n / 90) + (n // 400 % 2) * (opts.jump or 2)
        local cpu = 6 + script + drift / 2 + math.random() * 1.5
        local gpu = (opts.gpu or 19) + drift + math.random() * 2
        local ms = math.max(cpu, gpu)
        if math.random() < 0.03 then ms = ms + 5 + math.random() * 60 end
        if opts.sync then ms = math.ceil(ms / opts.sync) * opts.sync end
        if opts.away and n > opts.away and n < opts.away + 40 then ms = 66.7 end
        script = 0
        return ms, n
    end
end

local function number(text)
    local under = text:match("under ([%d.]+)")
    return tonumber(under or text:match("(-?[%d.]+) ms")), under ~= nil, tonumber(text:match("%+%-([%d.]+)"))
end

local function quiet() end

-- each known cost, many scenes
local function accuracy(label, opts, cost, once)
    local bad, worst, unsteady, frames = 0, 0, 0, 0
    for seed = 1, SEEDS do
        math.randomseed(seed)
        local frame = client(opts)
        local clock = timing.new(frame, quiet)
        if not clock.calibrate() then
            unsteady = unsteady + 1
        else
            local got = clock.cost(function()
                script = script + cost
            end, 1024)
            local ms, under = number(got.each)
            local off = math.abs(ms - cost)
            if not (under and cost <= ms) and off > math.max(0.1 * cost, 0.003) then bad = bad + 1 end
            worst = math.max(worst, under and 0 or off / cost)
        end
        frames = frames + select(2, frame())
    end
    print(("%-34s %5.3f ms: worst %4.1f%% off, %d of %d outside 10%%, %d frames a way"):format(label, cost, worst * 100,
        bad, SEEDS - unsteady, frames // SEEDS))
    check(label .. ", clock steady", unsteady <= SEEDS // 10, unsteady .. " refused")
    check(label .. ", cost read right", bad <= SEEDS // 10, bad .. " wrong")
end

for _, cost in ipairs({ 0.012, 0.118, 0.868, 50 }) do
    accuracy("graphics is the slow part", { gpu = 19 }, cost)
    accuracy("script is the slow part", { gpu = 4 }, cost)
end
accuracy("a frame limit of 60", { gpu = 16.7 }, 0.868)
accuracy("the window loses focus halfway", { gpu = 19, away = 250 }, 0.868)
accuracy("the CPU speed drifts 40%", { gpu = 19, drift = 0.4 }, 0.868)

-- nothing reads as nothing
local claimed = 0
for seed = 1, SEEDS do
    math.randomseed(seed)
    local clock = timing.new(client({}), quiet)
    clock.calibrate()
    local _, under = number((clock.shown(quiet)))
    if not under then claimed = claimed + 1 end
end
check("no cost is called no cost", claimed <= SEEDS // 10, claimed .. " of " .. SEEDS .. " claimed one")

-- two ways in their true order
local swapped = 0
for seed = 1, SEEDS do
    math.randomseed(seed)
    local clock = timing.new(client({}), quiet)
    clock.calibrate()
    local a = number(clock.cost(function() script = script + 0.25 end, 1024).each)
    local b = number(clock.cost(function() script = script + 0.30 end, 1024).each)
    if a >= b then swapped = swapped + 1 end
end
check("0.25 ms ranks under 0.30 ms", swapped == 0, swapped .. " swapped")

-- vertical sync rounds every frame up
local trusted = 0
for seed = 1, SEEDS do
    math.randomseed(seed)
    if timing.new(client({ gpu = 8, sync = 1000 / 60 }), quiet).calibrate() then trusted = trusted + 1 end
end
check("vertical sync is refused", trusted == 0, trusted .. " of " .. SEEDS .. " trusted it")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
