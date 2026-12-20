-- api-check picks up where a crash left it
-- usage: lua apicheck_test.lua

local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local saved, longest, cleared = {}, 0, 0
PersistentDB = {
    CheckExists = function(_, key) return saved[key] ~= nil end,
    GetString = function(_, key)
        longest = math.max(longest, #(saved[key] or ""))
        return saved[key]
    end,
    SetString = function(_, key, value) saved[key] = value end,
    Delete = function(_, key) saved[key] = nil end,
    Clear = function()
        cleared = cleared + 1
        saved = {}
    end,
}
local failed, passed = 0, 0
local function check(name, ok)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL  " .. name)
    end
end
local said = {}
local function load(steps)
    said, longest = {}, 0
    local note = dofile(HERE .. "apicheck/note.lua")
    note.load(steps or 5, function(text) said[#said + 1] = text end)
    return note
end

-- a long list left by run 3
saved = { run = "3", done = ("x"):rep(4842) }
local note = load()
check("an earlier run's saves stay, unread", saved.done ~= nil and longest < 100)
note.start(1)
note.result("answer | a")
note.finish(1)
note.start(2)

-- the client dies here
note = load()
check("the crash names its step", said[1] == "the client died during step 2" and note.crashed(2))
check("a finished step stays finished", note.done(1) and not note.done(2))
local run = saved.run
check("results outlive the crash", saved[run .. " result 001"] == "answer | a")
note.result("answer | b")
check("new results go after the old", saved[run .. " result 002"] == "answer | b" and saved[run .. " results"] == "2")

note.start(3)
note.stop()
note = load()
check("a clean unload is no crash", said[1] == nil and not note.crashed(3) and note.crashed(2))

note = load(6)
check("a different plan is a new run", not note.done(1) and not note.crashed(2))
check("the old plan's results stay", saved[run .. " result 001"] == "answer | a")

for i = 1, 300 do
    note.finish(i)
end
note = load(6)
check("nothing read back is long", longest < 100)
check("nothing is ever cleared", cleared == 0)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
