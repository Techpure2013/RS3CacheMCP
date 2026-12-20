-- Review leads tests can't catch, run from a Quest_Helper root:
--   lua scripts/review.lua                  classes in folders changed against origin/main
--   lua scripts/review.lua quests/x ...     classes in those folders or files
--   lua scripts/review.lua --facts out.json ...   also writes what check.py reads
package.path = "./?.lua;" .. package.path

local harness = require("tests/harness")
local sandbox = require("tests/fake/sandbox")
local vocab = require("tests/fake/vocab")

-- the time CI gives a class
if not os.getenv("QUEST_TEST_SECONDS") then sandbox.SECONDS = 10 end

local SETUP = { "setupZones", "setupRequirements", "setupConditions", "setupConfig", "setupSteps", "loadSteps" }
local COMMON_WORDS = { yes = true, no = true, right = true, wrong = true, ok = true, okay = true, sure = true, back = true }

---@param cmd string
---@return string[]
local function lines(cmd)
  local out = {}
  local p = io.popen(cmd)
  if not p then return out end
  for line in p:lines() do
    out[#out + 1] = line
  end
  p:close()
  return out
end

---@param path string
---@return string[]?
local function readLines(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local out = {}
  for line in f:lines() do
    out[#out + 1] = line
  end
  f:close()
  return out
end

---Folders from the args, else changed ones.
---@return table<string, true>
local function wantedFolders()
  local folders = {}
  local paths = {}
  if #arg > 0 then
    paths = arg
  else
    for _, cmd in ipairs({ "git diff --name-only origin/main -- quests", "git ls-files --others --exclude-standard -- quests" }) do
      for _, p in ipairs(lines(cmd)) do
        paths[#paths + 1] = p
      end
    end
  end
  for _, p in ipairs(paths) do
    local folder = p:gsub("\\", "/"):match("^quests/([^/]+)")
    if folder then folders[folder] = true end
  end
  return folders
end

---An instance's class, or a class's parent.
local function classOf(t)
  local mt = getmetatable(t)
  if type(mt) ~= "table" then return nil end
  local index = rawget(mt, "__index")
  if type(index) == "table" then return index end
  return mt
end

local function isA(o, class)
  local c = classOf(o)
  for _ = 1, 20 do
    if c == nil then return false end
    if c == class then return true end
    local parent = classOf(c)
    if parent == c then return false end
    c = parent
  end
  return false
end

---Visits each reachable table once.
local function walk(root, visit)
  local seen = {}
  local function go(v, depth)
    if type(v) ~= "table" or seen[v] or depth > 14 then return end
    seen[v] = true
    visit(v)
    for k, x in next, v do
      if k ~= "helper" and k ~= "parent" then go(x, depth + 1) end
    end
  end
  go(root, 0)
end

-- numbered obj names by stem
local families
local function familyOf(name)
  if not families then
    families = {}
    for _, n in ipairs(vocab("Obj").sorted) do
      local stem = n:match("^(.-)X?%d+$")
      if stem and #stem >= 6 then
        families[stem] = families[stem] or {}
        table.insert(families[stem], n)
      end
    end
  end
  local stem = name:match("^(.-)X?%d+$")
  return stem, stem and families[stem]
end

---@param mask integer
---@return integer
local function bitsIn(mask)
  local n = 0
  while mask ~= 0 do
    n = n + (mask & 1)
    mask = mask >> 1
  end
  return n
end

-- vocab lists split into words
local GAME_WORDS = { "Obj", "NPC", "Loc", "Interface", "Component", "Category", "Enum", "Inv", "VarPlayer", "VarClient", "Quest" }

-- repo words per folder, and game words
local corpus
local function loadCorpus()
  if corpus then return corpus end
  corpus = { total = {}, byFolder = {}, byLength = {}, game = {} }
  for _, path in ipairs(lines('git ls-files -- "*.lua"')) do
    local folder = path:match("^quests/([^/]+)/")
    local own = folder and (corpus.byFolder[folder] or {})
    if folder then corpus.byFolder[folder] = own end
    for _, line in ipairs(readLines(path) or {}) do
      for s in line:gmatch('"([^"]*)"') do
        for word in s:gmatch("%a+") do
          local w = word:lower()
          corpus.total[w] = (corpus.total[w] or 0) + 1
          if own then own[w] = (own[w] or 0) + 1 end
        end
      end
    end
  end
  for _, t in ipairs(GAME_WORDS) do
    for _, name in ipairs((vocab(t) or { sorted = {} }).sorted) do
      for word in name:gmatch("%a+") do
        corpus.game[word:lower()] = true
      end
    end
  end
  for w, n in pairs(corpus.total) do
    if n >= 3 and #w >= 4 then
      corpus.byLength[#w] = corpus.byLength[#w] or {}
      table.insert(corpus.byLength[#w], w)
    end
  end
  return corpus
end

---One swapped, extra or missing letter.
local function oneSlip(a, b)
  if a:sub(1, 1) ~= b:sub(1, 1) or a == b then return false end
  local i = 2
  while a:sub(i, i) == b:sub(i, i) do
    i = i + 1
  end
  if #a == #b then return a:sub(i, i + 1) == b:sub(i + 1, i + 1) .. b:sub(i, i) and a:sub(i + 2) == b:sub(i + 2) end
  if #a == #b + 1 then return a:sub(i + 1) == b:sub(i) end
  if #b == #a + 1 then return b:sub(i + 1) == a:sub(i) end
  return false
end

local ENDINGS = { "s", "es", "d", "ed", "ing", "er", "ers", "ly", "n", "y" }

---One word plus an ending.
local function inflected(a, b)
  if #a < #b then
    a, b = b, a
  end
  for _, e in ipairs(ENDINGS) do
    if a == b .. e then return true end
  end
  return false
end

---@class Review
---@field entry RosterEntry
---@field files table<string, string[]>
---@field found { where: string, text: string }[]
---@field seen table<string, true>
---@field env table
---@field quest table
---@field sections Section[]?
---@field phase string?
---@field phaseFn function?
local Review = {}
Review.__index = Review

function Review.new(entry)
  local r = setmetatable({ entry = entry, files = {}, found = {}, seen = {} }, Review)
  local folder = entry.path:match("^(quests/[^/]+)/")
  for _, file in ipairs(require("tests/harness/files").list(folder)) do
    if file:match("%.lua$") then r.files[folder .. "/" .. file] = readLines(folder .. "/" .. file) end
  end
  return r
end

function Review:add(where, text)
  local key = where .. text
  if self.seen[key] then return end
  self.seen[key] = true
  self.found[#self.found + 1] = { where = where, text = text }
end

---First path:line holding needle.
function Review:lineOf(needle)
  local main = self.entry.path .. ".lua"
  local order = { main }
  for path in pairs(self.files) do
    if path ~= main then order[#order + 1] = path end
  end
  for _, path in ipairs(order) do
    for i, line in ipairs(self.files[path] or {}) do
      if line:find(needle, 1, true) then return ("%s:%d"):format(path, i) end
    end
  end
  return main
end

-- var reads and checks before the quest runs
function Review:watch(env)
  local review = self
  -- top level or the setup method itself
  local function classLine(level)
    local at = debug.getinfo(level, "Slf")
    if not at or not at.short_src:find("^quests/") then return nil end
    if at.what == "main" or at.func == review.phaseFn then return ("%s:%d"):format(at.short_src, at.currentline) end
  end
  local function note(level, what)
    if not review.phase then return end
    local where = classLine(level + 2)
    if where then
      review:add(
        where,
        ("%s during %s, so the answer is kept until the plugin reloads; read it in a requirement instead"):format(what, review.phase)
      )
    end
  end

  local realVar = rawget(env, "var")
  local watched = {}
  for _, domain in ipairs({ "VarPlayer", "VarClient" }) do
    local real, cache = realVar[domain], {}
    watched[domain] = setmetatable({}, {
      __index = function(_, name)
        local v = real[name]
        if cache[name] == nil then
          cache[name] = setmetatable({}, {
            __index = function(_, k)
              if k == "value" then note(2, ("reads var.%s.%s"):format(domain, name)) end
              return v[k]
            end,
            __newindex = v,
          })
        end
        return cache[name]
      end,
    })
  end
  rawset(env, "var", watched)

  local Requirement = env.require("src/requirements/requirement")
  local Composite = classOf(env.require("src/requirements/logic").AND())
  for _, class in ipairs({ Requirement, Composite }) do
    local check = class.check
    class.check = function(req, ...)
      note(2, "checks a requirement")
      return check(req, ...)
    end
  end
end

function Review:load()
  local env = sandbox.new()
  self:watch(env)
  self.env = env

  self.phase = "load"
  local ok, q = pcall(sandbox.run, env.require, self.entry.path)
  if not ok then return false, q end
  self.quest = q
  for _, method in ipairs(SETUP) do
    if type(q[method]) == "function" then
      self.phase, self.phaseFn = method, q[method]
      local done, result = pcall(sandbox.run, q[method], q)
      if not done then return false, result end
      if method == "loadSteps" then self.steps = result end
    end
  end
  self.phase = nil
  if type(q.getSections) == "function" then
    local done, sections = pcall(sandbox.run, q.getSections, q)
    if done then self.sections = sections end
  end
  return true
end

-- sidebar title against the game's spelling
function Review:checkName()
  local q, rank = self.quest, self.env.require("src/data/optimalorder")
  if rank[q.name] then return end
  local function loose(s) return s:lower():gsub("[^%w]", "") end
  for name in pairs(rank) do
    if loose(name) == loose(q.name) then
      self:add(self:lineOf(q.name), ("the sidebar title reads %q, the game spells it %q"):format(q.name, name))
      return
    end
  end
end

function Review:checkObjects()
  local env, objNames = self.env, vocab("Obj").byId
  local Item = env.require("src/requirements/item")
  local Var = env.require("src/requirements/var")
  local WidgetText = env.require("src/requirements/widgettext")
  local Step = env.require("src/steps/step")
  local Section = env.require("src/section")
  local Requirement = env.require("src/requirements/requirement")
  local referenced, texts = {}, {}

  local function visit(o)
    if isA(o, Item) and type(rawget(o, "ids")) == "table" then
      local count = {}
      for _, objId in ipairs(o.ids) do
        local row = objNames[objId]
        if row then referenced[row.name] = true end
        count[objId] = (count[objId] or 0) + 1
        if count[objId] == 2 and row then
          self:add(self:lineOf(row.name), ("id.Obj.%s is listed twice in %q"):format(row.name, tostring(rawget(o, "text"))))
        end
      end
    elseif isA(o, Var) then
      self:checkVar(o)
    elseif isA(o, WidgetText) and type(rawget(o, "substrings")) == "table" then
      for _, s in ipairs(o.substrings) do
        -- a capitalised short word is usually a name
        if COMMON_WORDS[s:lower()] or (#s <= 5 and not s:find("^%u")) then
          self:add(self:lineOf(('"%s"'):format(s)), ("text %q matches inside any line that contains it"):format(s))
        end
      end
    elseif isA(o, Section) then
      texts[#texts + 1] = rawget(o, "header")
      for _, field in ipairs({ "requirements", "recommended" }) do
        local list = rawget(o, field)
        if type(list) == "table" and getmetatable(list) ~= nil then
          self:add(
            self:lineOf(('"%s"'):format(o.header)),
            ("section %q is given one requirement as its %s, it takes a list"):format(o.header, field)
          )
        end
      end
    end
    if isA(o, Step) then
      self:checkStep(o)
      for _, text in ipairs(rawget(o, "text") or {}) do
        texts[#texts + 1] = text
      end
    elseif isA(o, Requirement) and not isA(o, WidgetText) then
      texts[#texts + 1] = rawget(o, "text")
    end
  end

  walk(self.quest, visit)
  if self.sections then walk(self.sections, visit) end
  self:checkSpelling(texts)

  for _, source in pairs(self.files) do
    for _, line in ipairs(source) do
      for name in line:gmatch("id%.Obj%.([%w_]+)") do
        referenced[name] = true
      end
    end
  end
  self:checkFamilies(referenced)
end

function Review:checkStep(step)
  for _, option in ipairs(rawget(step, "dialogSteps") or {}) do
    -- numbers match exactly, words by substring
    local number = type(option) == "string" and option:match("^%d+%.?$")
    if type(option) == "string" and not number and option == option:lower() and not option:find("%s") then
      self:add(
        self:lineOf(('"%s"'):format(option)),
        ("dialog option %q is a fragment, it lights every option containing it"):format(option)
      )
    end
  end
  for _, text in ipairs(rawget(step, "text") or {}) do
    if type(text) == "string" and (text:find("%s$") or text:find("%S  +%S")) then
      self:add(self:lineOf(text:match("^%s*(.-)%s*$")), ("step text %q has stray spaces"):format(text))
    end
  end
end

function Review:checkVar(req)
  local domain = rawget(req, "type") or "VarPlayer"
  local row = vocab(domain) and vocab(domain).byName[rawget(req, "configName") or ""]
  local wanted, op = rawget(req, "wanted"), rawget(req, "op")
  if not row or math.type(wanted) ~= "integer" then return end
  local mask = math.tointeger(tonumber(row.cols[5] or ""))
  if not mask then return end
  local max = (1 << bitsIn(mask)) - 1
  local never = ((op == "==" or op == ">=") and wanted > max) or (op == ">" and wanted >= max)
  if never then
    self:add(
      self:lineOf(('"%s"'):format(row.name)),
      ("%s %s %d can never be true, the varbit only holds 0 to %d"):format(row.name, op, wanted, max)
    )
  end
end

function Review:checkFamilies(referenced)
  local byStem = {}
  for name in pairs(referenced) do
    local stem, family = familyOf(name)
    if family and #family > 1 and #family <= 16 then
      byStem[stem] = byStem[stem] or { family = family, used = {} }
      table.insert(byStem[stem].used, name)
    end
  end
  for _, f in pairs(byStem) do
    if #f.used >= 2 then
      local missing = {}
      for _, name in ipairs(f.family) do
        if not referenced[name] then missing[#missing + 1] = name end
      end
      if #missing > 0 then
        table.sort(f.used)
        self:add(
          self:lineOf(f.used[1]),
          ("uses %s but never %s; check whether the quest can hand those out too"):format(
            table.concat(f.used, ", "),
            table.concat(missing, ", ")
          )
        )
      end
    end
  end
end

-- unknown words near a common one
function Review:checkSpelling(texts)
  local c = loadCorpus()
  local own = c.byFolder[self.entry.path:match("^quests/([^/]+)/")] or {}
  local function known(w)
    if c.game[w] or (c.total[w] or 0) - (own[w] or 0) > 0 then return true end
    for _, e in ipairs(ENDINGS) do
      local stem = w:sub(1, -#e - 1)
      if w:sub(-#e) == e and (c.game[stem] or c.game[stem .. "e"] or (c.total[stem] or 0) > 0) then return true end
    end
    return false
  end
  for _, text in ipairs(texts) do
    if type(text) == "string" then
      -- quoted parts are the game's words
      local plain = (" " .. text):gsub("<[^>]*>", " "):gsub("%s'[^']*'", " "):gsub('"[^"]*"', " ")
      -- capitalised words are names
      for token in plain:gmatch("[%a']+") do
        for w in (token:find("%u") and "" or token):gmatch("%l+") do
          if #w >= 4 and not known(w) then
            local best
            for len = #w - 1, #w + 1 do
              for _, other in ipairs(c.byLength[len] or {}) do
                if oneSlip(w, other) and not inflected(w, other) and (not best or c.total[other] > c.total[best]) then best = other end
              end
            end
            if best then self:add(self:lineOf(w), ("%q in %q looks like a typo of %q"):format(w, text, best)) end
          end
        end
      end
    end
  end
end

-- cache-checkable facts of a built class
local function textOf(step)
  local text = rawget(step, "text")
  if type(text) == "table" then text = text[1] end
  return type(text) == "string" and text or ""
end

local function coordOf(c)
  if type(c) ~= "table" or type(rawget(c, "x")) ~= "number" then return nil end
  return { x = c.x, z = c.z, level = c.level }
end

local function sortedKeys(t)
  local out = {}
  for k in pairs(t or {}) do
    if type(k) == "number" then out[#out + 1] = k end
  end
  table.sort(out)
  return out
end

local SKILL_NAMES = {}
for name, n in pairs(require("tests/fake/game/types").SKILLS) do
  SKILL_NAMES[n] = name
end

-- an unnamed composite reads as its parts
local function reqName(req)
  local name = textOf(req)
  if name ~= "" or type(rawget(req, "parts")) ~= "table" then return name end
  local names = {}
  for _, part in ipairs(req.parts) do
    names[#names + 1] = reqName(part)
  end
  return table.concat(names, req.logic == "OR" and " or " or " and ")
end

-- skills, marked when only ironmen see them
local function skillsIn(list, ironman, Skill, found)
  for _, req in ipairs(list or {}) do
    local forIronmen = ironman or rawget(req, "forIronmen") == true
    if isA(req, Skill) and rawget(req, "skillType") then
      table.insert(found, { skill = req.skillType, name = SKILL_NAMES[req.skillType], level = req.level, ironman = forIronmen })
    elseif type(rawget(req, "parts")) == "table" then
      skillsIn(req.parts, forIronmen, Skill, found)
    end
  end
end

local REQUIREMENT_LISTS = { "getSkillRequirements", "getCombatRequirements", "getRequiredItems", "getRecommendedItems", "getGeneralRequirements" }

function Review:facts()
  local env, q = self.env, self.quest
  local NpcStep, LocStep = env.require("src/steps/npc"), env.require("src/steps/loc")
  local Combat, Skill = env.require("src/requirements/combat"), env.require("src/requirements/skill")
  local Item, Helper = env.require("src/requirements/item"), env.require("src/core/helper")
  local out = {
    name = self.entry.name,
    path = self.entry.path,
    configName = self.entry.configName,
    stages = sortedKeys(self.steps),
    ownSkills = q.getSkillRequirements ~= Helper.getSkillRequirements,
    skills = {},
    npcSteps = {},
    locSteps = {},
    combat = {},
    topItems = {},
  }

  local roots = { q, self.steps or {}, self.sections or {} }
  for _, method in ipairs(REQUIREMENT_LISTS) do
    if type(q[method]) == "function" then
      local ok, got = pcall(sandbox.run, q[method], q)
      if ok then roots[#roots + 1] = got end
      if ok and method == "getRequiredItems" then
        for _, req in ipairs(got or {}) do
          table.insert(out.topItems, { name = reqName(req), qty = isA(req, Item) and req.qty or nil })
        end
      end
      if ok and method == "getSkillRequirements" then skillsIn(got, false, Skill, out.skills) end
    end
  end

  -- skip class tables, which pass isA too
  walk(roots, function(o)
    if isA(o, NpcStep) and rawget(o, "npcIds") then
      table.insert(out.npcSteps, { text = textOf(o), ids = o.npcIds, coord = coordOf(rawget(o, "coord")), exact = rawget(o, "_exact") == true })
    elseif isA(o, LocStep) and rawget(o, "locIdMap") then
      table.insert(out.locSteps, { text = textOf(o), ids = sortedKeys(o.locIdMap), parent = rawget(o, "_isParent") == true })
    elseif isA(o, Combat) and rawget(o, "name") then
      table.insert(out.combat, { name = o.name, ids = o.npcIds or {}, level = o.level })
    end
  end)
  return out
end

local function jsonString(s)
  return '"' .. (s:gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end)) .. '"'
end

local function toJson(v)
  local kind = type(v)
  if kind == "string" then return jsonString(v) end
  if kind ~= "table" then return tostring(v) end
  local parts = {}
  if #v > 0 or next(v) == nil then
    for _, x in ipairs(v) do
      parts[#parts + 1] = toJson(x)
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  for k, x in pairs(v) do
    parts[#parts + 1] = jsonString(tostring(k)) .. ":" .. toJson(x)
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function review(entry)
  local r = Review.new(entry)
  local ok, err = r:load()
  if not ok then
    r:add(entry.path .. ".lua", "did not load, so nothing else was looked at: " .. tostring(err):gsub("\n.*", ""))
    return r
  end
  r:checkName()
  r:checkObjects()
  table.sort(r.found, function(a, b)
    local fa, la = a.where:match("^(.-):?(%d*)$")
    local fb, lb = b.where:match("^(.-):?(%d*)$")
    if fa ~= fb then return fa < fb end
    return (tonumber(la) or 0) < (tonumber(lb) or 0)
  end)
  return r
end

-- --facts PATH: dump facts as JSON
local factsPath
if arg[1] == "--facts" then
  factsPath = table.remove(arg, 2)
  table.remove(arg, 1)
end

local folders = wantedFolders()
local total, classes, facts = 0, 0, {}
for _, entry in ipairs(harness:roster()) do
  local folder = entry.path:match("^quests/([^/]+)/")
  if folders[folder] then
    classes = classes + 1
    local r = review(entry)
    if factsPath and r.quest then facts[#facts + 1] = r:facts() end
    print(("%s  (%s)"):format(entry.name, entry.path))
    if #r.found == 0 then print("  nothing found") end
    for _, f in ipairs(r.found) do
      print(("  %s  %s"):format(f.where, f.text))
    end
    total = total + #r.found
    print()
  end
end

if classes == 0 then
  print("no quest classes to look at: name a folder, or change one against origin/main")
  os.exit(2)
end
print(("%d found in %d class%s. These are leads, not failures: each needs a look."):format(total, classes, classes == 1 and "" or "es"))

if factsPath then
  local file = assert(io.open(factsPath, "w"))
  file:write(toJson(facts))
  file:close()
end
