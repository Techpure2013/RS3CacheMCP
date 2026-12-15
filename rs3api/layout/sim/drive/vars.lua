-- the var driver: vars a click starts watching, walked through their values
local S = ...
local clientMod, c, fire, game, varValues, stimulus, fights, step =
    S.clientMod, S.c, S.fire, S.game, S.varValues, S.stimulus, S.fights, S.step

-- vars a click starts watching, walked through their values
do
    local walked, literalsOf, progressOf = {}, {}, nil
    fights.walks = {}
    local function progress(id)
        if progressOf == nil then
            progressOf = {}
            clientMod.questVarOf(0)
            for cid, q in pairs(clientMod.QUEST_VARS) do
                if q.varId then progressOf[q.varId] = { q = q, cid = cid } end
            end
        end
        return progressOf[id]
    end
    -- whole numbers in a source file, comments and strings out
    local function literals(path)
        local got = literalsOf[path]
        if got then return got end
        got = {}
        local f = io.open(path, "rb")
        if f then
            local text = f:read("a")
            f:close()
            text = text:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", "")
                :gsub('"[^"\n]*"', '""'):gsub("'[^'\n]*'", "''")
            for n in text:gmatch("%f[%w_.]%d+%f[^%w_.]") do got[tonumber(n)] = true end
        end
        literalsOf[path] = got
        return got
    end
    local function payload(fields)
        local pl = setmetatable({}, { __index = fields, __newindex = fields })
        clientMod.USERDATA[pl] = true
        return pl
    end
    local function current(domain, row)
        if row.isVarBit then return ((varValues[domain][row.baseId] or 0) & row.varBitMask) >> row.shift end
        return varValues[domain][row.id] or 0
    end
    -- a varbit goes out as its base var [memory: quest vars are packed]
    local function transmit(domain, row, value)
        if row.isVarBit then
            local before = varValues[domain][row.baseId] or 0
            varValues[domain][row.baseId] = (before & ~row.varBitMask) | ((value << row.shift) & row.varBitMask)
            local after = varValues[domain][row.baseId]
            if after ~= before then
                fire("VarTransmit", payload({ var = game.var[domain].FromID(row.baseId), oldValue = before, newValue = after }))
            end
        else
            local before = varValues[domain][row.id] or 0
            varValues[domain][row.id] = value
            if value ~= before then
                fire("VarTransmit", payload({ var = game.var[domain].FromID(row.id), oldValue = before, newValue = value }))
            end
        end
    end
    -- a progress var: its ends and the numbers in the files the click loaded; a flag: on
    local function valuesFor(row, pr, files)
        local want = {}
        if pr == nil then return { 1 } end
        local first, last = pr.q.startState, pr.q.endState
        want[0], want[first], want[last] = true, true, true
        local inRange = 0
        for _, path in ipairs(files) do
            for n in pairs(literals(path)) do
                if n > 0 and n < last and not want[n] then
                    want[n] = true
                    inRange = inRange + 1
                end
            end
        end
        -- no numbers to go on: an even spread
        if inRange < 2 then
            for k = 1, 11 do want[first + (last - first) * k // 12] = true end
        end
        local out = {}
        for v in pairs(want) do out[#out + 1] = v end
        table.sort(out)
        while #out > 120 do table.remove(out, 2 + (#out - 2) // 2) end
        return out
    end
    -- game ms and KB so far, every plugin's calls
    local function spent()
        local ms, kb = 0, 0
        for _, byKey in pairs(c.profile) do
            for _, st in pairs(byKey) do
                ms, kb = ms + (st.gameMs or 0), kb + (st.kb or 0)
            end
        end
        return ms, kb
    end
    local function walk(key, domain, row, pr, files)
        walked[key] = true
        local was = current(domain, row)
        local costs = {}
        for _, v in ipairs(valuesFor(row, pr, files)) do
            local ms0, kb0 = spent()
            transmit(domain, row, v)
            step(2)
            local ms1, kb1 = spent()
            costs[#costs + 1] = { v, ms1 - ms0, kb1 - kb0 }
        end
        transmit(domain, row, was)
        step(2)
        fights.walks[#fights.walks + 1] = { var = row.configName or row.name or key, quest = pr and pr.cid,
            values = costs }
        return #costs
    end
    stimulus.beforeAct = function()
        return { reads = clientMod.VAR_READS.n, loaded = #clientMod.LOADED }
    end
    stimulus.afterAct = function(mark)
        if mark == nil or fights.late() then return end
        local reads = clientMod.VAR_READS
        if reads.n == mark.reads then return end
        local files = {}
        for i = mark.loaded + 1, #clientMod.LOADED do files[#files + 1] = clientMod.LOADED[i] end
        local keys = {}
        for key, last in pairs(reads.last) do
            if last > mark.reads and not walked[key] then keys[#keys + 1] = key end
        end
        table.sort(keys)
        local prog, flags = {}, {}
        for _, key in ipairs(keys) do
            local r = reads.row[key]
            local pr = progress(r.row.id)
            local fresh = reads.first[key] > mark.reads
            if pr then
                prog[#prog + 1] = { key = key, r = r, pr = pr, fresh = fresh }
            elseif fresh and r.row.isVarBit and (r.row.varBitMask >> r.row.shift) <= 7 then
                flags[#flags + 1] = { key = key, r = r }
            end
        end
        -- many quests read at once: a list redraw, only vars first read in it
        if #prog > 3 then
            local kept = {}
            for _, x in ipairs(prog) do
                if x.fresh then kept[#kept + 1] = x end
            end
            prog = kept
        end
        local n = 0
        for i = 1, math.min(3, #prog) do
            local x = prog[i]
            n = n + walk(x.key, x.r.domain, x.r.row, x.pr, files)
        end
        for i = 1, math.min(10, #flags) do
            local x = flags[i]
            n = n + walk(x.key, x.r.domain, x.r.row, nil, files)
        end
        if stimulus.log then
            local names = {}
            for i = 1, math.min(3, #prog) do names[i] = prog[i].r.row.configName or prog[i].key end
            stimulus.log("vars", #prog, #flags, #files, n, table.concat(names, ","))
        end
    end
end

