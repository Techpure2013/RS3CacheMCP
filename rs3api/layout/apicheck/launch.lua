-- Console permissions and option restore at load

local launch = { notes = {} }

local STASH = "apicheck:option"

local function note(text) launch.notes[#launch.notes + 1] = text end

-- kept until the option is back
function launch.stash(name, setting)
    PersistentDB:SetStructuredData(STASH, { name = name, setting = setting })
end

function launch.unstash() PersistentDB:Delete(STASH) end

local function restore()
    local left = PersistentDB:GetStructuredData(STASH)
    if type(left) ~= "table" then return end
    local back = game.options[left.name]:Set(left.setting)
    note(("%s put back to %s: %s"):format(left.name, left.setting, tostring(back)))
    launch.unstash()
end

-- ChatMessage events need chatAccess too
launch.PERMISSIONS = { "httpAccess", "chatAccess", "trackingAccess" }

local function allowed(name) return Plugin.HasPermission(PluginPermissions[name]) end

-- request, then enable, as quest-dev does
local function permissions()
    local before, missing = {}, false
    for i, name in ipairs(launch.PERMISSIONS) do
        before[i] = name .. " " .. tostring(allowed(name))
        missing = missing or not allowed(name)
    end
    if missing then ExecuteConsoleCommand("ppr api-check") end
    for _, name in ipairs(launch.PERMISSIONS) do
        if not allowed(name) then ExecuteConsoleCommand("ppe api-check " .. name) end
    end
    local after = {}
    for i, name in ipairs(launch.PERMISSIONS) do after[i] = tostring(allowed(name)) end
    note(("before %s; straight after %s"):format(table.concat(before, ", "), table.concat(after, ", ")))
end

restore()
permissions()

return launch
