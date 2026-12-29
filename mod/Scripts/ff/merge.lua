-- Puts the mods' rows into the game's tables, in memory.
--
-- Fusion wrote a merged copy of every table into a pak and restarted the game
-- so that it would be mounted. The tables are ordinary objects once the game
-- has loaded them, so the rows can simply be added there: no pak, no restart,
-- and nothing left on disk that goes stale when the game or a mod updates.
local cooked = require("ff.cooked")
local engine = require("ff.engine")
local inspect = require("ff.inspect")
local json = require("ff.json")
local log = require("ff.log")

local M = {
    -- base path -> { ops = {...}, owners = {row -> source}, packRows = {row -> true},
    --                before = {row -> {column = value before it was patched}}, address, sentinel }
    tables = {},
    order = {},
    problems = {},
    leftOut = {}, -- mod -> { row that would crash the game -> true }
    afterReFusion = false, -- its rows are in the tables already
}

function M.problem(source, fmt, ...)
    local text = source .. ": " .. fmt:format(...)
    M.problems[#M.problems + 1] = text
    log.warn("%s", text)
end

local function record(path)
    local entry = M.tables[path]
    if not entry then
        entry = { path = path, name = engine.shortTable(path), ops = {}, owners = {}, packRows = {}, before = {}, added = 0, patched = 0, removed = 0 }
        M.tables[path] = entry
        M.order[#M.order + 1] = entry
    end
    return entry
end

local function queue(kind, tableName, op)
    op.kind = kind
    local entry = record(engine.objectPath(tableName))
    entry.ops[#entry.ops + 1] = op
end

function M.queueDelta(job) queue("delta", job.base, job) end
function M.queueAdd(source, tableName, row, from, values)
    queue("add", tableName, { source = source, row = row, from = from, values = values or {} })
end
function M.queuePatch(source, tableName, row, values)
    queue("patch", tableName, { source = source, row = row, values = values })
end
function M.queueRemove(source, tableName, row)
    queue("remove", tableName, { source = source, row = row })
end

--- before: optional table that keeps what each column held until now.
local function setColumns(base, row, op, before)
    for _, name in ipairs(json.keys(op.values)) do
        local ok, err = pcall(function()
            local column = engine.column(base, name)
            local value = engine.convert(column, op.values[name])
            if before and before[column] == nil then before[column] = engine.read(row, column) end
            row[column.full] = value
        end)
        if not ok then M.problem(op.source, '%s, "%s": %s', op.row, name, tostring(err)) end
    end
end

--- Copy a row whose struct is a different asset than the table's own. AddRow
--- copies raw memory, so the two layouts have to match or the game corrupts
--- its heap; going column by column by name is safe either way.
local function copyByColumn(base, name, delta)
    base:AddRow(name, {})
    local row, source = base:FindRow(name), delta:FindRow(name)
    local theirs = engine.columns(delta)
    for _, column in ipairs(engine.columns(base).order) do
        local match = theirs.by[column.short:lower()]
        if match and match.type == column.type and match.inner == column.inner and match.struct == column.struct then
            row[column.full] = source[match.full]
        end
    end
end

local run = {}

--- The same message for many rows becomes one line.
local function grouped()
    local groups = { order = {} }
    function groups.add(message, row)
        if not groups[message] then
            groups[message] = {}
            groups.order[#groups.order + 1] = message
        end
        table.insert(groups[message], row)
    end
    function groups.each(visit)
        for _, message in ipairs(groups.order) do
            local rows = groups[message]
            local shown = table.concat(rows, ", ", 1, math.min(#rows, 5))
            visit(message, #rows > 5 and ("%s and %d more"):format(shown, #rows - 5) or shown)
        end
    end
    return groups
end

--- Writes what the file holds into the columns the engine could not match.
local function restoreColumns(row, columns, tags, engineHasExact, problems)
    local restored = false
    for _, tag in ipairs(tags) do
        local column, exact = engine.matching(columns, tag.name)
        if column and not (exact and engineHasExact) then
            local ok, err = pcall(function()
                if tag.problem then error(tag.problem, 0) end
                if tag.value ~= nil then row[column.full] = engine.convert(column, tag.value) end
            end)
            if ok then restored = true else problems.add(('"%s" was left empty: %s'):format(column.short, tostring(err)), tag.row) end
        end
    end
    return restored
end

function run.delta(entry, base, op)
    local facts = inspect.tables[op.package]
    -- Loading a table loads every blueprint it names, so a bad one rules that out.
    local safe = next(facts.broken) == nil
    local delta = safe and engine.load(facts.object or op.delta) or nil
    if safe and not delta then
        M.problem(op.source, "%s did not load", op.delta)
        return
    end
    local struct = delta and engine.rowStruct(delta)

    local stored, names = {}, {}
    if facts.outdated or not struct then
        local rows, why = cooked.rows(op.package)
        if not rows then
            M.problem(op.source, "%s was made for another version of the game and %s", entry.name, why)
            if not struct then return end
        end
        for _, row in ipairs(rows or {}) do
            stored[row.name] = row.tags
            names[#names + 1] = row.name
        end
    end
    if struct then names = engine.rowNames(delta) end

    local columns = engine.columns(base)
    local sameStruct = struct and struct:GetAddress() == base:GetRowStruct():GetAddress()
    local problems, notes, restored = grouped(), grouped(), 0
    for _, name in ipairs(names) do
        local tags = stored[name] or {}
        local missing = not safe and inspect.brokenBlueprint(tags, facts.broken)
        if missing and M.afterReFusion and base:FindRow(name) ~= nil then
            problems.add("ReFusion added it, but its blueprint " .. inspect.reason(missing), name)
        elseif missing then
            problems.add("left out, its blueprint " .. inspect.reason(missing), name)
            M.leftOut[op.source] = M.leftOut[op.source] or {}
            M.leftOut[op.source][name] = true
        else
            local owner = entry.owners[name]
            if owner and owner ~= op.source then
                problems.add(("already added to %s by %s, the later one is used"):format(entry.name, owner), name)
            elseif not owner and not M.afterReFusion and base:FindRow(name) ~= nil then
                notes.add("replaces the game's own row", name)
            end
            if sameStruct then
                base:AddRow(name, delta:FindRow(name))
            elseif struct then
                copyByColumn(base, name, delta)
            else
                base:AddRow(name, {})
            end
            for _, tag in ipairs(tags) do tag.row = name end
            if restoreColumns(base:FindRow(name), columns, tags, struct ~= nil, problems) then restored = restored + 1 end
            entry.owners[name] = op.source
            entry.added = entry.added + 1
        end
    end
    problems.each(function(message, rows) M.problem(op.source, "%s: %s", rows, message) end)
    notes.each(function(message, rows) log.info("%s: %s in %s: %s", op.source, message, entry.name, rows) end)
    if restored > 0 then
        log.info("%s: %s was made for an older version of the game, brought %d row(s) up to date", op.source, entry.name, restored)
    end
end

function run.add(entry, base, op)
    if base:FindRow(op.row) ~= nil then
        M.problem(op.source, '%s already has a row "%s", use "patch" to change it', entry.name, op.row)
        return
    end
    if op.from then
        local template = base:FindRow(op.from)
        if template == nil then
            M.problem(op.source, '%s, "$from": %s has no row "%s"', op.row, entry.name, op.from)
            return
        end
        base:AddRow(op.row, template)
    else
        base:AddRow(op.row, {})
    end
    setColumns(base, base:FindRow(op.row), op)
    entry.owners[op.row] = op.source
    entry.packRows[op.row] = true
    entry.added = entry.added + 1
end

function run.patch(entry, base, op)
    local row = base:FindRow(op.row)
    if row == nil then
        M.problem(op.source, '%s has no row "%s" to patch', entry.name, op.row)
        return
    end
    entry.before[op.row] = entry.before[op.row] or {}
    setColumns(base, row, op, entry.before[op.row])
    entry.patched = entry.patched + 1
end

function run.remove(entry, base, op)
    if base:FindRow(op.row) == nil then return end
    base:RemoveRow(op.row)
    entry.owners[op.row] = nil
    entry.packRows[op.row] = nil
    entry.removed = entry.removed + 1
end

-- Every mod's rows go in before anyone changes one, so a mod can patch another
-- mod's row no matter which of the two comes first in the alphabet.
local PHASES = { "delta", "add", "patch", "remove" }

local function runAll(entry, base, ops)
    for _, kind in ipairs(PHASES) do
        for _, op in ipairs(ops) do
            if op.kind == kind then
                local ok, err = pcall(run[kind], entry, base, op)
                if not ok then M.problem(op.source, "%s: %s", entry.name, tostring(err)) end
            end
        end
    end
    entry.sentinel = next(entry.owners)
end

local function applyTable(entry)
    local base = engine.load(entry.path)
    if not base then
        if not entry.missing then
            entry.missing = true
            M.problem(entry.ops[1].source, "the game has no table %s", entry.name)
        end
        return
    end
    -- The game keeps its tables loaded, so this normally happens once. If one
    -- was thrown away and loaded again the rows are gone and go back in.
    local address = base:GetAddress()
    if entry.address == address and (not entry.sentinel or base:FindRow(entry.sentinel) ~= nil) then return end

    local first = entry.address == nil
    entry.address, entry.owners, entry.packRows, entry.before = address, {}, {}, {}
    entry.added, entry.patched, entry.removed = 0, 0, 0
    local before = #M.problems
    runAll(entry, base, entry.ops)
    if not first then
        -- Same rows, same complaints; one copy of them is enough.
        for i = #M.problems, before + 1, -1 do M.problems[i] = nil end
    end
    log.info("%s: %d added, %d changed, %d removed%s", entry.name, entry.added, entry.patched, entry.removed,
        first and "" or " (the game had reloaded the table)")
end

function M.apply()
    for _, entry in ipairs(M.order) do
        local ok, err = pcall(applyTable, entry)
        if not ok then M.problem("FusionFix", "%s: %s", entry.name, tostring(err)) end
    end
end

local problemsBefore

--- Apply the data files' changes, which queueAll() queues. The cooked rows are
--- in place by then, so a .fusion.lua can look at them.
--- While the game runs this swaps the changes for freshly read ones: patched
--- values go back to what they were and added rows are taken out first. A row
--- they removed only comes back when the game restarts.
function M.loadPacks(queueAll)
    problemsBefore = problemsBefore or #M.problems
    for i = #M.problems, problemsBefore + 1, -1 do M.problems[i] = nil end
    for _, entry in ipairs(M.order) do
        local base = engine.load(entry.path)
        for name, columns in pairs(entry.before) do
            local row = base and base:FindRow(name)
            for column, value in pairs(row and columns or {}) do row[column.full] = engine.convert(column, value) end
        end
        for row in pairs(entry.packRows) do
            if base then base:RemoveRow(row) end
            entry.owners[row] = nil
        end
        entry.before, entry.packRows = {}, {}
        local cooked = {}
        for _, op in ipairs(entry.ops) do
            if op.kind == "delta" then cooked[#cooked + 1] = op end
        end
        entry.ops, entry.cooked = cooked, #cooked
    end
    queueAll()
    for _, entry in ipairs(M.order) do
        local base = engine.load(entry.path)
        if base and entry.address then
            runAll(entry, base, table.move(entry.ops, entry.cooked + 1, #entry.ops, 1, {}))
        end
    end
    M.apply() -- tables that only the new files touch
end

return M
