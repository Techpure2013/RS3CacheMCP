-- Costs from frame times: off and on in turns, under a fixed load

local timing = {}

local BLOCK, SETTLE = 5, 2
local LEAST, MOST = 8, 16
local TARGET = 10
local QUICK = 5
-- ms the fixed load may reach
local HEAVIEST = 60
-- an unfocused client draws 15 frames a second
local BACKGROUND = 60

local function median(list)
    local sorted = { table.unpack(list) }
    table.sort(sorted)
    local n = #sorted
    return (sorted[(n + 1) // 2] + sorted[n // 2 + 1]) / 2
end

-- median and its error
local function middle(list)
    local mid, off = median(list), {}
    for i, v in ipairs(list) do
        off[i] = math.abs(v - mid)
    end
    return mid, 5 * median(off) / math.sqrt(#list)
end

-- fixed work, no garbage
function timing.spin(units)
    local x = 0
    for i = 1, units * 1000 do
        x = (x * 31 + i) % 65521
    end
    return x
end

-- a ceiling when noise is bigger
function timing.text(ms, err)
    local places = math.abs(ms) + err < 0.01 and "%.5f" or "%.3f"
    if math.abs(ms) <= err then
        return ("under " .. places .. " ms"):format(math.abs(ms) + err)
    end
    return (places .. " ms +-" .. places):format(ms, err)
end

-- frame() waits one frame and returns its ms
function timing.new(frame, print)
    local clock = { load = 0 }

    local function typical(fn)
        local seen = {}
        for i = 1, QUICK + SETTLE do
            fn()
            local ms = frame()
            if i > SETTLE then seen[#seen + 1] = ms end
        end
        return median(seen)
    end

    local function nothing() end
    local function load() timing.spin(clock.load) end
    local function spinning(units)
        return function() timing.spin(units) end
    end

    local function focused()
        local said
        while typical(nothing) >= BACKGROUND do
            if not said then
                print("waiting: click the game window")
                said = true
            end
        end
    end

    local function block(fn)
        local seen = {}
        for i = 1, BLOCK do
            fn()
            local ms = frame()
            if i > SETTLE then seen[#seen + 1] = ms end
        end
        return median(seen)
    end

    -- extra ms a frame, and its error
    function clock.compare(off, on)
        local diffs, lost = {}, 0
        local mid, err
        repeat
            local a, b, c, d = block(off), block(on), block(on), block(off)
            if a < BACKGROUND and d < BACKGROUND or lost >= 3 then
                diffs[#diffs + 1] = (b + c - a - d) / 2
                mid, err = middle(diffs)
            else
                lost = lost + 1
                focused()
            end
        until #diffs >= MOST or #diffs >= LEAST and err < math.max(0.03 * math.abs(mid), 0.05)
        return mid, err
    end

    -- frames on a fixed step: vertical sync
    local function stepped()
        local seen = {}
        for i = 1, 60 do seen[i] = frame() end
        local typicalMs = median(seen)
        for _, hz in ipairs({ 30, 60, 75, 100, 120, 144, 165, 240 }) do
            local period = 1000 / hz
            local near = 0
            for _, ms in ipairs(seen) do
                local k = math.max(math.floor(ms / period + 0.5), 1)
                if math.abs(ms - k * period) < 0.3 then near = near + 1 end
            end
            if typicalMs > 0.9 * period and near >= 0.85 * #seen then return hz end
        end
    end

    -- sizes the load; refuses stepped frames
    function clock.calibrate()
        focused()
        local hz = stepped()
        if hz then
            return false, ("frames come in steps of %d a second"):format(hz)
        end
        local idle, units = typical(nothing), 25
        while typical(spinning(units)) - idle < TARGET and units < 20000 do
            units = units * 2
        end
        local rate = clock.compare(spinning(units), spinning(units * 2)) / units
        local wait = math.max(rate * units - clock.compare(nothing, spinning(units)), 0)
        if rate * units < 2 or wait + 4 > HEAVIEST then
            return false, ("frame %.1f ms, known work didn't show in it"):format(idle)
        end
        -- room for the CPU to run 40% slow
        clock.load = math.ceil((wait + 4) / rate / 0.6)

        -- logged only: the CPU speed drifts
        local more = math.ceil(units * 0.4)
        local got, err = clock.compare(load, spinning(clock.load + more))
        return true, ("known work of %.2f ms read as %.2f ms +-%.2f, frame %.1f ms, %.1f ms of it waiting"):format(
            more * rate, got, err, idle, wait)
    end

    -- change(n) once, from many a frame
    function clock.cost(change, most)
        local n, times = 0, 1
        local function on()
            timing.spin(clock.load)
            for _ = 1, times do
                n = n + 1
                change(n)
            end
        end
        while times < most and typical(on) - typical(load) < TARGET do
            times = times * 2
        end
        local ms, err = clock.compare(load, on)
        local cost = { times = times, each = timing.text(ms / times, err / times) }
        if times > 1 then
            -- what the client does once, however many changes
            times = 1
            cost.once = timing.text(clock.compare(load, on))
        end
        return cost
    end

    -- draw(shown) runs every frame
    function clock.shown(draw)
        local ms, err = clock.compare(function() draw(false) end, function() draw(true) end)
        local busy, busyErr = clock.compare(function()
            load()
            draw(false)
        end, function()
            load()
            draw(true)
        end)
        return timing.text(ms, err), timing.text(busy, busyErr)
    end

    return clock
end

return timing
