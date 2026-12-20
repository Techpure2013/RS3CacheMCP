-- Run 22 rows: what needs the console or a changed setting.
-- launch.lua allows HTTP as quest-dev does and puts back an option
-- a crashed run left changed. Sounds play at volume 0. Clear runs
-- in api-check-clear, on its own save, never this one.

local launch = require("launch")
local kit = require("kit")
local ways = require("ways")

local reach = {}

local out = ways.outcome
local live = {}

function reach.clear()
    for i = #live, 1, -1 do
        audio.Stop(live[i])
        live[i] = nil
    end
    -- the Clear step, if it stopped early
    if rawget(_G, "apicheckClear") ~= nil then
        ExecuteConsoleCommand("poff api-check-clear")
        _G.apicheckClear = nil
    end
    if reach.listening then
        Event.ChatMessage.Unsubscribe("apicheck:chat1")
        Event.ChatMessage.Unsubscribe("apicheck:chat2")
        reach.listening = false
    end
    -- a permission a ppd step took
    if reach.took then
        ExecuteConsoleCommand("ppe api-check " .. reach.took)
        reach.took = nil
    end
end

local function yes(v) return tostring(v) end

-- up to 10 s for done() to hold
local function waitFor(t, done)
    local n = 0
    while not done() and n < 600 do
        t.frames(1)
        n = n + 1
    end
    return n
end

--
-- HTTP, allowed at launch
--

-- data/client/want-apicheck.json, 20 KB
local WANT = "/want/apicheck"

local function request(name, path)
    local base = Plugin.urls[name]
    assert(base ~= nil, "no url " .. name .. " in plugin.json, run plugins_refresh")
    return HTTPRequest.new(base, path)
end

local function report(r, frames)
    return ("%d frames: ok %s, failed %s, timed out %s, cancelled %s; response %s, error %s %q; header %d B, data %d B, %s of %s B, progress %s")
        :format(frames, yes(r.successful), yes(r.failed), yes(r.timedOut), yes(r.cancelled), yes(r.responseCode),
            yes(r.errorCode), yes(r.errorInfo), #r.header, #r.data, yes(r.downloadedBytes), yes(r.downloadTotalBytes),
            yes(r.progress))
end

-- one GET or POST, its callbacks counted
local function fetch(name, path, body, header)
    return function(t)
        local r = request(name, path)
        if header then r:AddHeader(header[1], header[2]) end
        local done, moved, inside = 0, 0, "never"
        local function finish(self)
            done = done + 1
            inside = ("finished %s, self is it %s"):format(yes(r.finished), yes(self == r))
        end
        local function progress() moved = moved + 1 end
        if body then r:Post(body, finish, progress) else r:Get(finish, progress) end
        local frames = waitFor(t, function() return r.finished end)
        t.frames(2)
        return ("%s; completion %d (%s), progress %d"):format(report(r, frames), done, inside, moved)
    end
end

local function many(n)
    return function(t)
        local list, done = {}, 0
        for i = 1, n do
            list[i] = request("harvest", WANT)
            list[i]:Get(function() done = done + 1 end)
        end
        local frames = waitFor(t, function() return done == n end)
        local ok = 0
        for _, r in ipairs(list) do
            if r.successful then ok = ok + 1 end
        end
        return ("%d of %d done in %d frames, %d ok"):format(done, n, frames, ok)
    end
end

-- run fn without the permission
local function without(name, fn)
    return function(t)
        local p = PluginPermissions[name]
        reach.took = name
        ExecuteConsoleCommand("ppd api-check " .. name)
        local gone = yes(Plugin.HasPermission(p))
        local got = out(function() return fn(t) end)
        ExecuteConsoleCommand("ppe api-check " .. name)
        reach.took = nil
        return ("allowed after ppd %s; %s; after ppe %s"):format(gone, got, yes(Plugin.HasPermission(p)))
    end
end

-- console rows filed under HasPermission
local http = {
    { api = "Plugin.HasPermission", run = 22,
        answer = { { "ExecuteConsoleCommand at load: ppr, then ppe api-check httpAccess", function()
            return table.concat(launch.notes, "; ")
        end } },
        refuse = {
            { "ExecuteConsoleCommand, a command that doesn't exist", function()
                return out(function() return ExecuteConsoleCommand("apicheck_nothing") end)
            end },
            { "ExecuteConsoleCommand, a number, 5", function() return out(function() return ExecuteConsoleCommand(5) end) end },
        },
    },
    { api = "Plugin.HasPermission", run = 22,
        answer = { { "httpAccess, chatAccess, trackingAccess", function()
            local p = PluginPermissions
            return ("%s %s %s"):format(yes(Plugin.HasPermission(p.httpAccess)), yes(Plugin.HasPermission(p.chatAccess)),
                yes(Plugin.HasPermission(p.trackingAccess)))
        end } },
        refuse = { { "a number, 99", function() return out(function() return Plugin.HasPermission(99) end) end } },
        limit = function()
            local p = PluginPermissions.httpAccess
            return function(n)
                for _ = 1, n do Plugin.HasPermission(p) end
            end
        end,
    },
    { api = "HTTPRequest.new", run = 22,
        answer = {
            { "Plugin.urls.harvest with a path: url, path, baseURL, finished", function()
                local r = request("harvest", WANT)
                return ("url %s, path %s, baseURL %s, finished %s"):format(r.url, yes(r.path), type(r.baseURL), yes(r.finished))
            end },
            { "no path", function()
                local r = request("harvest")
                return ("url %s, path %s"):format(r.url, yes(r.path))
            end },
        },
        refuse = {
            { "a string url", function() return out(function() return HTTPRequest.new("http://127.0.0.1:8777", WANT) end) end },
            { "nil", function() return out(function() return HTTPRequest.new(nil) end) end },
        },
        limit = function()
            local base = Plugin.urls.harvest
            return function(n)
                for _ = 1, n do HTTPRequest.new(base, WANT) end
            end
        end,
        -- after 1000, the client fell to 10 fps
        at = { 10, 100 },
    },
    { api = "HTTPRequest#Get", run = 22,
        answer = {
            { "20 KB from the harvest server", fetch("harvest", WANT) },
            { "a path it doesn't have, 404", fetch("harvest", "/want/nothere") },
            { "a port nothing listens on", fetch("closed", "/") },
            { "10 started in one frame", many(10) },
            { "50 started in one frame", many(50) },
        },
        refuse = { { "with httpAccess taken by ppd", without("httpAccess", function(t)
            local r = request("harvest", WANT)
            r:Get()
            return report(r, waitFor(t, function() return r.finished end))
        end) }, { "Get twice on one request", function(t)
            local r = request("harvest", WANT)
            r:Get()
            local again = out(function() return r:Get() end)
            local frames = waitFor(t, function() return r.finished end)
            return again .. "; " .. report(r, frames)
        end } },
    },
    { api = "HTTPRequest#Post", run = 22,
        answer = {
            { "a small json row", fetch("harvest", "/rec/apicheck", '{"probe":1}') },
            { "text that isn't json, 400", fetch("harvest", "/rec/apicheck", "not json") },
            { "64 KB of json", fetch("harvest", "/rec/apicheck", '{"pad":"' .. ("x"):rep(65536) .. '"}') },
        },
        refuse = { { "a number body", function() return out(function() return request("harvest", "/rec/apicheck"):Post(5) end) end } },
    },
    { api = "HTTPRequest#AddHeader", run = 22,
        answer = { { "an Origin header, which the server answers 403", fetch("harvest", WANT, nil, { "Origin", "http://example.invalid" }) } },
        refuse = { { "a number value", function() return out(function() return request("harvest", WANT):AddHeader("X-Probe", 5) end) end } },
    },
    { api = "HTTPRequest#Cancel", run = 22,
        answer = {
            { "in the frame it started", function(t)
                local r, called = request("harvest", WANT), 0
                r:Get(function() called = called + 1 end)
                r:Cancel()
                local frames = waitFor(t, function() return r.finished end)
                t.frames(2)
                return ("%s; completion %d"):format(report(r, frames), called)
            end },
            { "after it finished", function(t)
                local r = request("harvest", WANT)
                r:Get()
                waitFor(t, function() return r.finished end)
                local got = out(function() return r:Cancel() end)
                return ("%s; cancelled %s, ok %s"):format(got, yes(r.cancelled), yes(r.successful))
            end },
            { "never started", function()
                local r = request("harvest", WANT)
                return ("%s; cancelled %s, finished %s"):format(out(function() return r:Cancel() end), yes(r.cancelled), yes(r.finished))
            end },
        },
    },
}

--
-- client options, each Set stashed first
--

local OPTIONS = { "AmbientOcclusion", "AnimationQuality", "AnisotropicFiltering", "AntialiasingMode",
    "AntialiasingQuality", "Bloom", "CanopyCutout", "CustomPlayerModelCount", "DOF", "DrawDistance",
    "EntityHighlights", "GameRenderScale", "GroundBlending", "GroundDecor", "LightingQuality", "ParticleQuality",
    "Reflections", "ShadowQuality", "Shadows", "SmoothClipFade", "Texturing", "MaxBackgroundFps",
    "MaxForegroundFps", "VolumetricLighting", "VSync", "VolumeBackgroundEffects", "VolumeLoginMusic",
    "VolumeMainEffects", "VolumeMainMusic", "VolumeMaster", "VolumeSpeech", "RemoveRoof", "CursorScale",
    "CutsceneSubtitles", "Language", "InterfaceScale", "Brightness", "ConsoleKey", "CustomCursors",
    "DeviceCapOverrides", "Diagnostics", "RichPresence", "HapticFeedback" }

-- only heard on the login screen
local TRY = "VolumeLoginMusic"

local function describe(from, to)
    return function()
        local parts = {}
        for i = from, math.min(to, #OPTIONS) do
            local name = OPTIONS[i]
            local o = game.options[name]
            parts[#parts + 1] = o == nil and name .. " missing" or ("%s=%s [%s-%s]%s%s%s"):format(name, yes(o.setting),
                yes(o.min), yes(o.max), o.isToggle and " toggle" or "", o.hasLabels and " labels" or "",
                o.isModifiable and "" or " locked")
        end
        return table.concat(parts, ", ")
    end
end

-- one write and back, stashed
local function nudge(write, pick)
    return function(t)
        local o = game.options[TRY]
        local was = o.setting
        local to = pick and pick(o) or (was > o.min and was - 1 or was + 1)
        launch.stash(TRY, was)
        local ok = out(function() return write(o, to) end)
        local now = o.setting
        t.frames(2)
        local later = o.setting
        local back = o.setting ~= was and yes(o:Set(was)) or "not needed"
        local final = o.setting
        launch.unstash()
        return ("%s to %s: %s, reads %s, a frame later %s; back %s, reads %s"):format(was, yes(to), ok, now, later, back, final)
    end
end

local function set(o, v) return o:Set(v) end
local function write(o, v) o.setting = v end

local function labels(name)
    return function()
        local o, parts = game.options[name], {}
        for i = o.min, math.min(o.max, o.min + 11) do parts[#parts + 1] = i .. "=" .. yes(o:GetLabel(i)) end
        return table.concat(parts, " ")
    end
end

local options = {
    { api = "game.Option#Set", run = 22,
        answer = {
            { "every option 1-15: setting [min-max]", describe(1, 15) },
            { "every option 16-30", describe(16, 30) },
            { "every option 31-43", describe(31, 43) },
            { "game.options walked with pairs", function()
                return out(function()
                    local n = 0
                    for _ in pairs(game.options) do n = n + 1 end
                    return n
                end)
            end },
            { "VolumeLoginMusic one step and back", nudge(set) },
            { "setting written, as the docs' example, and back", nudge(write) },
        },
        refuse = {
            { "max + 1", nudge(set, function(o) return o.max + 1 end) },
            { "min - 1", nudge(set, function(o) return o.min - 1 end) },
            { "a fraction, 1.5", nudge(set, function() return 1.5 end) },
        },
    },
    { api = "game.Option#GetLabel", run = 22,
        answer = {
            { "AntialiasingMode, every label", labels("AntialiasingMode") },
            { "Language, every label", labels("Language") },
            { "VolumeLoginMusic, the first 12", labels("VolumeLoginMusic") },
        },
        refuse = { { "max + 1 and -1", function()
            local o = game.options.AntialiasingMode
            return out(function() return o:GetLabel(o.max + 1) end) .. "; " .. out(function() return o:GetLabel(-1) end)
        end } },
        limit = function()
            local o = game.options.AntialiasingMode
            return function(n)
                for _ = 1, n do o:GetLabel(o.min) end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "game.Option#CheckIsValidSetting", run = 22,
        answer = { { "min - 1, min, max, max + 1, for VolumeLoginMusic and DrawDistance", function()
            local parts = {}
            for _, name in ipairs({ TRY, "DrawDistance" }) do
                local o = game.options[name]
                parts[#parts + 1] = ("%s %s %s %s %s"):format(name, yes(o:CheckIsValidSetting(o.min - 1)),
                    yes(o:CheckIsValidSetting(o.min)), yes(o:CheckIsValidSetting(o.max)), yes(o:CheckIsValidSetting(o.max + 1)))
            end
            return table.concat(parts, "; ")
        end }, { "minMaxRange", function() return out(function() return game.options[TRY].minMaxRange end) end } },
        refuse = { { "a string, \"x\"", function() return out(function() return game.options[TRY]:CheckIsValidSetting("x") end) end } },
        limit = function()
            local o = game.options[TRY]
            return function(n)
                for _ = 1, n do o:CheckIsValidSetting(1) end
            end
        end,
        ways = { { what = "one option's setting read", ways = {
            { "game.options.X.setting each time", "game.Option#Set", function()
                return function() return game.options.VolumeLoginMusic.setting end
            end },
            { "the option kept, .setting", "game.Option#Set", function()
                local o = game.options.VolumeLoginMusic
                return function() return o.setting end
            end },
        } } },
    },
}

--
-- sounds, every one at volume 0
--

-- id.Sound walked once: id, then name
local best, bestName
local seenTypes = {}
local function lowest()
    if best == nil then
        for value, name in pairs(id.Sound) do
            local kind = type(value) .. " to " .. type(name)
            seenTypes[kind] = (seenTypes[kind] or 0) + 1
            if type(value) == "number" and (best == nil or value < best) then best, bestName = value, name end
        end
        if best == nil then best, bestName = 1, "none, id 1" end
    end
    return best, bestName
end

local function walked()
    lowest()
    local parts = {}
    for k, v in pairs(seenTypes) do parts[#parts + 1] = k .. " " .. v end
    table.sort(parts)
    return table.concat(parts, ", ")
end

local function quiet(extra)
    local p = audio.SoundPlaybackParams.new()
    p.volume = 0
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end

local function play(extra)
    local s = audio.Play((lowest()), quiet(extra))
    if s then live[#live + 1] = s.id end
    return s
end

local function state(s) return ("playing %s paused %s"):format(yes(s.isPlaying), yes(s.isPaused)) end

-- a method's effect on a playing sound
local function after(call)
    return function(t)
        local s = play()
        if not s then return "Play gave nil" end
        t.frames(2)
        local before = state(s)
        local got = out(function() return call(s) end)
        t.frames(2)
        return ("%s; %s; then %s"):format(before, got, state(s))
    end
end

local sounds = {
    { api = "audio.Play", run = 22,
        limitWhat = "SoundPlaybackParams.new calls in one frame",
        answer = { { "SoundPlaybackParams.new, the defaults", function()
            local p = audio.SoundPlaybackParams.new()
            local o = p.origin
            return ("type %s bus %s volume %s loops %s delay %s rate %s shape %s level %s min %s max %s origin %s,%s,%s")
                :format(yes(p.type), yes(p.audioBus), yes(p.volume), yes(p.numLoops), yes(p.delayTick), yes(p.samplingRate),
                    yes(p.emitterShape), yes(p.level), yes(p.minDistance), yes(p.maxDistance), yes(o and o.x), yes(o and o.y), yes(o and o.z))
        end } },
        limit = function()
            return function(n)
                for _ = 1, n do audio.SoundPlaybackParams.new() end
            end
        end,
    },
    { api = "audio.Play", run = 23,
        answer = {
            { "the lowest id.Sound: id, then 2 and 60 frames on", function(t)
                local idOf, name = lowest()
                local s = play()
                if not s then return ("pairs saw %s; %s %s: nil"):format(walked(), yes(idOf), yes(name)) end
                local now = state(s)
                t.frames(2)
                local soon = state(s)
                t.frames(58)
                return ("pairs saw %s; %s gives id %s; %s; %s; %s"):format(walked(), yes(idOf), yes(s.id), now, soon, state(s))
            end },
            { "delayTick 100000, then Start()", function(t)
                local s = play({ delayTick = 100000 })
                if not s then return "nil" end
                t.frames(2)
                local held = state(s)
                s:Start()
                t.frames(2)
                return held .. "; after Start " .. state(s)
            end },
            { "Start(5) on a held one", function(t)
                local s = play({ delayTick = 100000 })
                if not s then return "nil" end
                s:Start(5)
                t.frames(2)
                local early = state(s)
                t.frames(240)
                return early .. "; 240 frames on " .. state(s)
            end },
        },
        refuse = {
            { "id -1", function() return out(function() return audio.Play(-1, quiet()) end) end },
            { "nil", function() return out(function() return audio.Play(nil, quiet()) end) end },
            { "a text file named .ogg", function()
                return out(function() return audio.Play(Plugin.resources.bad_sound, quiet()) end)
            end },
        },
        limit = function()
            local idOf, p = lowest(), quiet()
            return function(n)
                for _ = 1, n do
                    local s = audio.Play(idOf, p)
                    if s then s:Stop() end
                end
            end
        end,
        at = { 10, 100 },
        risky = true,
    },
    { api = "audio.SoundInstance#Pause", run = 23,
        answer = { { "a playing sound", after(function(s) s:Pause() end) } },
        refuse = { { "after Stop", after(function(s)
            s:Stop()
            return out(function() return s:Pause() end)
        end) } },
    },
    { api = "audio.SoundInstance#Resume", run = 23,
        answer = { { "after Pause", after(function(s)
            s:Pause()
            s:Resume()
        end) } },
        refuse = { { "not paused", after(function(s) s:Resume() end) } },
    },
    { api = "audio.SoundInstance#Stop", run = 23,
        answer = { { "a playing sound", after(function(s) s:Stop() end) } },
        refuse = { { "twice", after(function(s)
            s:Stop()
            return out(function() return s:Stop() end)
        end) } },
    },
    { api = "audio.SoundInstance#Start", run = 23,
        refuse = { { "already playing", after(function(s) s:Start() end) } },
    },
    { api = "audio.Stop", run = 23,
        answer = { { "by id, then the same id again", after(function(s)
            audio.Stop(s.id)
            return out(function() return audio.Stop(s.id) end)
        end) } },
        refuse = { { "an id never used, 999999", function() return out(function() return audio.Stop(999999) end) end } },
    },
    { api = "audio.StopSoundsUsingResource", run = 23,
        answer = { { "three playing, by id", function(t)
            local a, b, c = play(), play(), play()
            if not (a and b and c) then return "Play gave nil" end
            t.frames(2)
            audio.StopSoundsUsingResource((lowest()))
            t.frames(2)
            return ("%s; %s; %s"):format(state(a), state(b), state(c))
        end } },
        refuse = { { "a text file named .ogg", function()
            return out(function() return audio.StopSoundsUsingResource(Plugin.resources.bad_sound) end)
        end } },
    },
}

--
-- the plugin's own files, under resources/
--

local CODES = { "success", "errorFilesystem", "errorDecode", "errorExceedsLimits", "errorConstruction" }

local function codeName(v)
    local enum = PluginResourceLoadResult or PluginResource
    for _, k in ipairs(CODES) do
        if enum[k] == v then return k end
    end
    return yes(v)
end

local function fields(r) return ("loaded %s inUse %s"):format(yes(r.loaded), yes(r.inUse)) end

local function loads(name)
    return function()
        local r = Plugin.resources[name]
        local before = fields(r)
        local got = codeName(r:Load())
        local text = ("%s: %s, then %s; %s"):format(before, got, fields(r), r.path:match("[^/\\]+$"))
        r:Unload()
        return text
    end
end

local files = {
    { api = "PluginResource#Load", run = 22,
        answer = {
            { "what Plugin.resources holds", function()
                local keys = {}
                for k, v in pairs(Plugin.resources) do keys[#keys + 1] = k .. ":" .. type(v) end
                table.sort(keys)
                return table.concat(keys, " ")
            end },
            { "a 16 px png", loads("dot") },
            { "a png in a folder, more/dot", function()
                local r = Plugin.resources.more.dot
                return ("%s, %s"):format(codeName(r:Load()), fields(r))
            end },
            { "a 1100 px wide png", loads("wide") },
            { "a text file named .png", loads("bad_image") },
            { "a text file named .ogg", loads("bad_sound") },
            { "twice", function()
                local r = Plugin.resources.dot
                local a, b = codeName(r:Load()), codeName(r:Load())
                r:Unload()
                return a .. ", " .. b
            end },
        },
        limit = function()
            local r = Plugin.resources.dot
            return function(n)
                for _ = 1, n do r:Load() end
            end
        end,
        at = { 100, 1000 },
    },
    { api = "PluginResource#Unload", run = 22,
        answer = {
            { "loaded, then Unload", function()
                local r = Plugin.resources.dot
                r:Load()
                local before = fields(r)
                r:Unload()
                return before .. "; " .. fields(r)
            end },
            { "shown on a sprite, Unload, then the sprite gone", function(t)
                local r, host = Plugin.resources.dot, kit.host()
                local s = ui.Sprite.new(host)
                s:SetSize(16, 16)
                local how = out(function() s.sprite = r end)
                t.frames(2)
                local shown = fields(r)
                r:Unload()
                local unloaded = fields(r)
                s:Destroy()
                kit.clear()
                t.frames(2)
                return ("sprite = resource %s; %s; Unload %s; sprite gone %s"):format(how, shown, unloaded, fields(r))
            end },
            { "never loaded", function()
                local r = Plugin.resources.wide
                return out(function() return r:Unload() end) .. "; " .. fields(r)
            end },
        },
    },
}

--
-- achievements, read only
--

local HAVE = { "QUEST_COOKS_ASSISTANT", "CHEEVO_ALL_QUESTS" }

local function each(fn)
    return function()
        local parts = {}
        for _, name in ipairs(HAVE) do parts[#parts + 1] = name .. " " .. out(function() return fn(config.Achievement[name]) end) end
        return table.concat(parts, "; ")
    end
end

-- every group a method takes, 0 to count
local function groups(method, count)
    return each(function(a)
        local got = {}
        for g = 0, a[count] do got[#got + 1] = g .. "=" .. out(function() return a[method](a, g) end) end
        return table.concat(got, " ")
    end)
end

local cheevos = {
    { api = "Achievement#GetPrereqGroupComplete", run = 22,
        answer = {
            { "name, complete, progress, groups, counts", each(function(a)
                return ("%s, complete %s, progress %s, prereq groups %s need %s, requirement groups %s need %s, runescore %s")
                    :format(a.name, yes(a.isComplete), yes(a.progress), yes(a.prereqGroupCount), yes(a.completionCountForPrereqGroups),
                        yes(a.requirementGroupCount), yes(a.completionCountForRequirementGroups), yes(a.runeScore))
            end) },
            { "every prereq group, 0 to count", groups("GetPrereqGroupComplete", "prereqGroupCount") },
        },
        refuse = { { "group -1 and 999", each(function(a)
            return out(function() return a:GetPrereqGroupComplete(-1) end) .. ", " .. out(function() return a:GetPrereqGroupComplete(999) end)
        end) } },
        limit = function()
            local a = config.Achievement.QUEST_COOKS_ASSISTANT
            return function(n)
                for _ = 1, n do a:GetPrereqGroupComplete(0) end
            end
        end,
    },
    { api = "Achievement#GetSubItemCompletionCountForPrereqGroup", run = 22,
        answer = { { "every prereq group, 0 to count", groups("GetSubItemCompletionCountForPrereqGroup", "prereqGroupCount") } },
    },
    { api = "Achievement#GetSubItemCompletionCountForRequirementGroup", run = 22,
        answer = { { "every requirement group, 0 to count", groups("GetSubItemCompletionCountForRequirementGroup", "requirementGroupCount") } },
        refuse = { { "group -1", each(function(a) return a:GetSubItemCompletionCountForRequirementGroup(-1) end) } },
    },
}

--
-- chat, our own probe lines only
--

local PROBE = "apicheck probe"
local seen

-- two handlers: the first edits, the second reads
local function listen()
    seen = { n = 0, ours = 0, types = {}, second = "never" }
    reach.listening = true
    Event.ChatMessage.Subscribe("apicheck:chat1", function(e)
        seen.n = seen.n + 1
        if e.chatMessage == PROBE then
            seen.ours = seen.ours + 1
            seen.types[#seen.types + 1] = yes(e.chatType)
            e.chatMessage = PROBE .. " edited"
        end
    end)
    Event.ChatMessage.Subscribe("apicheck:chat2", function(e)
        if e.chatMessage:find(PROBE, 1, true) then seen.second = e.chatMessage == PROBE .. " edited" and "edited" or "as sent" end
    end)
end

local function heard(t, want)
    local frames = waitFor(t, function() return seen.ours >= want end)
    return ("%d of %d heard in %d frames, type %s (PLUGIN is %s), second handler saw it %s, %d lines heard in all")
        :format(seen.ours, want, frames, table.concat(seen.types, " "), yes(ChatType.PLUGIN), seen.second, seen.n)
end

local chat = {
    -- Chat is missing from the typings
    { api = "Plugin.HasPermission", run = 22,
        answer = {
            { "Chat.AddMessage, one probe line, two ChatMessage handlers", function(t)
                listen()
                Chat.AddMessage(PROBE)
                return heard(t, 1)
            end },
            { "Chat.AddMessage, 5 probe lines in one frame", function(t)
                listen()
                for _ = 1, 5 do Chat.AddMessage(PROBE) end
                return heard(t, 5)
            end },
        },
        refuse = {
            { "Chat.AddMessage, nil", function() return out(function() return Chat.AddMessage(nil) end) end },
            { "Chat.AddMessage, a number, 5", function() return out(function() return Chat.AddMessage(5) end) end },
            { "Chat.AddMessage with chatAccess taken by ppd", without("chatAccess", function(t)
                listen()
                local got = out(function() return Chat.AddMessage(PROBE) end)
                return got .. "; " .. heard(t, 1)
            end) },
        },
    },
}

--
-- Clear, on api-check-clear's own save
--

local function stage(box, want) return function() return box.stage == want end end

local function clearing(t)
    local box = { stage = "asked" }
    _G.apicheckClear = box
    ExecuteConsoleCommand("pon api-check-clear")
    local how = "pon"
    if waitFor(t, stage(box, "cleared")) >= 600 then
        how = "pon did nothing, prl"
        ExecuteConsoleCommand("prl api-check-clear")
        waitFor(t, stage(box, "cleared"))
    end
    if box.stage ~= "cleared" then
        ExecuteConsoleCommand("poff api-check-clear")
        return "it never answered: is api-check-clear installed, and is _G shared?"
    end
    box.stage = "reload"
    ExecuteConsoleCommand("prl api-check-clear")
    waitFor(t, stage(box, "done"))
    ExecuteConsoleCommand("poff api-check-clear")
    _G.apicheckClear = nil
    return ("%s; %s keys, Clear gave %s, then %s keys, a cleared key reads %s; after prl %s keys, the one written after %s, ended at %s")
        :format(how, yes(box.before), yes(box.returned), yes(box.after), yes(box.gone), yes(box.reloaded), yes(box.kept), box.stage)
end

local clear = {
    { api = "PersistentDB#Clear", run = 22,
        refuse = { { "api-check-clear's own save, then a prl", clearing } },
    },
}

reach.rows = {}
for _, list in ipairs({ http, chat, options, sounds, files, cheevos, clear }) do
    table.move(list, 1, #list, #reach.rows + 1, reach.rows)
end

return reach
