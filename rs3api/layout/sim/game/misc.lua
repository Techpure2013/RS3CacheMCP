-- enums, sound, opaque values and input
local S = ...
local HERE, clientMod, replay, game, me, c_live, profile_live =
    S.HERE, S.clientMod, S.replay, S.game, S.me, S.c_live, S.profile_live

-- enum values from the typings
local TYPINGS = HERE .. "../../data/api-typings/"
local stimulus = dofile(HERE .. "stimulus.lua")
stimulus.replay = replay
local enums = stimulus.enums(TYPINGS)
-- enums get FromID [docs]
for ename, e in pairs(enums) do
    if game[ename] == nil and not ename:find(".", 1, true) then
        local values = {}
        for k, v in pairs(e) do values[k] = v end
        local function fromID(value)
            for k, v in pairs(e) do
                if v == value then return k end
            end
            return nil
        end
        -- values in the metatable [inferred: WikiSync walks getmetatable(SkillType).__index]
        game[ename] = setmetatable({ FromID = fromID }, { __index = values })
    end
end

-- sound [docs]: documented defaults, a playable instance
local function audioEnum(name) return enums["audio." .. name] or {} end
local soundMethods = {
    Start = function(s) s.playing = true end,
    Stop = function(s) s.playing = false end,
    Pause = function(s) s.playing = false end,
    Resume = function(s) s.playing = true end,
}
game.audio = {
    AudioBus = audioEnum("AudioBus"), EmitterShape = audioEnum("EmitterShape"), SoundType = audioEnum("SoundType"),
    SoundPlaybackParams = {
        new = function()
            local p = {
                audioBus = audioEnum("AudioBus").SFX, delayTick = 0, emitterShape = audioEnum("EmitterShape").NONE,
                level = -1, maxDistance = 0, minDistance = 0, numLoops = 0, origin = game.Vector3.new(0, 0, 0),
                samplingRate = 0, type = audioEnum("SoundType").SCRIPT, volume = 1.0,
            }
            clientMod.USERDATA[p] = true
            return p
        end,
    },
    Play = function(_, params)
        local s = setmetatable({ playing = (params == nil or params.delayTick == 0) }, { __index = soundMethods })
        clientMod.USERDATA[s] = true
        return s
    end,
}
-- [played] opaque values, not numbers
local function permission(name)
    local perm = setmetatable({}, { __tostring = function() return "PluginPermission " .. name end })
    clientMod.USERDATA[perm] = true
    return perm
end
game.PluginPermissions = { httpAccess = permission("httpAccess"), chatAccess = permission("chatAccess"),
    trackingAccess = permission("trackingAccess") }

game.Mouse = {
    IsAvailable = function() return true end,
    GetPosition = function()
        local x, y = c_live().input.position()
        return game.Vector2.new(x, y)
    end,
    GetX = function() return (c_live().input.position()) end,
    GetY = function() return select(2, c_live().input.position()) end,
}
-- no keys held, nothing focused
local up = function() return false end
game.Keyboard = {
    IsAvailable = function() return true end,
    IsBlocked = up,
    IsAltDown = up,
    IsControlDown = up,
    IsMetaDown = up,
    IsShiftDown = up,
    IsGameKeyDown = up,
    GetGameKeysDown = function() return {} end,
}
game.World = {
    IsAvailable = function() return true end,
    IsRegion = function() return false end,
    IsMembers = function() return true end,
    GetPing = function() return 40 end,
    GetRebootTimer = function() return 0 end,
    GetGroundHeight = function() return 0 end,
    GetRegionSourceForCoordGrid = function(coord) return coord end,
    GetMapSquareBounds = function() return nil end,
    RemoveRoof = { Add = function() end, Remove = function() end },
}
game.Player = {
    IsAvailable = function() return true end,
    GetEntity = function() return me end,
    GetCombatLevel = function() return profile_live().combat end,
    GetLevelCapped = function(s) return math.min(profile_live().levels[s] or 1, 99) end,
    GetLevelGameplay = function(s) return profile_live().levels[s] or 1 end,
    GetLevelUncapped = function(s) return profile_live().levels[s] or 1 end,
    GetXPCapped = function(s) return profile_live().xp[s] or 0 end,
    GetXPUncapped = function(s) return profile_live().xp[s] or 0 end,
    GetRunEnergy = function() return 100 end,
    GetWeight = function() return 0 end,
    GetTrackingID = function() return 1 end,
}


return { TYPINGS = TYPINGS, stimulus = stimulus, enums = enums, up = up }
