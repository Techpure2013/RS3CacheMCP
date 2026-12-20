---@meta
-- from the docs' prose

---@alias PluginURL string

---@class Plugin
---@field urls table<string, PluginURL> The manifest's "urls", by name: `Plugin.urls.wiki`.

---@class VarDomain
---@field [string] VarType
VarDomain = {}

---@param id integer
---@return VarType?
function VarDomain.FromID(id) end

---@class var
---@field VarClient VarDomain Vars on the local client; the server can set them too.
---@field VarPlayer VarDomain Vars in the player's save, varbits included.
var = {}
