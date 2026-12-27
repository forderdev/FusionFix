-- Looks into the mods' files before the engine loads them: which tables were
-- made for an older game, and which blueprints would end the game. That takes
-- a moment, so the answers are kept until a mod or the game itself changes.
local cooked = require("ff.cooked")
local doubles = require("ff.doubles")
local engine = require("ff.engine")
local json = require("ff.json")
local log = require("ff.log")
local pak = require("ff.pak")

local M = {
    -- "/Game/.../_list_props" -> { isTable, object, outdated, broken = { blueprint -> what it misses },
    --     unknown = name of a table the game does not have, nothingLeft = what every row of it misses }
    tables = {},
    actors = {}, -- mod -> what its ModActor misses
    users = {}, -- lowercase name of a mod that is there twice -> the mods that build on it
}

local GAME = "..\\..\\Content\\Paks\\VotV-WindowsNoEditor.pak"

local function sizeOf(path)
    local file = io.open(path, "rb")
    if not file then return 0 end
    local size = file:seek("end")
    file:close()
    return size
end

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local ok, saved = pcall(json.decode, file:read("a"))
    file:close()
    return ok and saved or nil
end

--- What a row misses when it names one of the broken blueprints, else nil.
function M.brokenBlueprint(tags, broken)
    for _, tag in ipairs(tags) do
        local missing = type(tag.value) == "string" and broken[tag.value:match("^[^.]*"):lower()]
        if missing then return missing end
    end
    return nil
end

local function everyRowMisses(job, broken)
    local missing
    for _, row in ipairs(next(broken) and cooked.rows(job.package) or {}) do
        missing = M.brokenBlueprint(row.tags, broken)
        if not missing then return nil end
    end
    return missing
end

local function lookAt(job)
    local name = cooked.tableName(job.package)
    local isTable = name ~= false
    local base = isTable and engine.load(job.base)
    local struct = base and engine.rowStruct(base)
    local broken = cooked.dangerous(job.package)
    return {
        isTable = isTable,
        object = name and job.package .. "." .. name, -- a renamed file keeps the old name inside
        unknown = isTable and not base and engine.shortTable(job.base) or nil,
        outdated = struct and cooked.mayBeOutdated(job.package, engine.columnsOf(struct)) or false,
        broken = broken,
        nothingLeft = everyRowMisses(job, broken),
    }
end

local function missingForActor(file)
    local actor = "/Game/Mods/" .. file.mod .. "/ModActor"
    return cooked.missingParent(actor) or cooked.missingStructUnasked(actor)
end

local function buildsOn(file, folder)
    return cooked.firstUse("/Game/Mods/" .. file.mod .. "/ModActor", function(path)
        return path:find("mods/" .. folder .. "/", 1, true) == 1
    end)
end

--- One damaged file must not stop the others from being merged.
local function guarded(source, look, ...)
    local ok, result = pcall(look, ...)
    if ok then return result end
    log.warn("%s: a file could not be looked through: %s", source, tostring(result))
    return nil
end

local function usersOf(folder, files)
    local users = {}
    for _, file in ipairs(files) do
        if file.mod:lower() ~= folder and guarded(file.source, buildsOn, file, folder) then users[#users + 1] = file.source end
    end
    return users
end

function M.run(found, folder, version)
    local signature = { version, tostring(sizeOf(GAME)) }
    for _, file in ipairs(found.files) do signature[#signature + 1] = file.relative .. " " .. file.size end
    for _, list in ipairs({ doubles.active, doubles.aside }) do
        for _, double in ipairs(list) do signature[#signature + 1] = "double " .. double.file.relative end
    end
    signature = table.concat(signature, "|")

    local path = folder .. "\\checked-mods.json"
    local saved = read(path)
    if saved and saved.signature == signature then
        M.tables, M.actors, M.users = saved.tables, saved.actors, saved.users
        return
    end

    local started = os.clock()
    if not cooked.available() then
        log.warn("the game's file reader is missing, mods made for older versions of the game cannot be repaired")
    end
    for _, job in ipairs(found.deltas) do
        M.tables[job.package] = guarded(job.source, lookAt, job) or { isTable = true, outdated = false, broken = {} }
    end
    for _, file in ipairs(found.files) do
        M.actors[file.source] = M.actors[file.source] or guarded(file.source, missingForActor, file)
    end
    for _, list in ipairs({ doubles.active, doubles.aside }) do
        for _, double in ipairs(list) do
            local folder = double.by.mod:lower()
            M.users[folder] = M.users[folder] or usersOf(folder, found.files)
        end
    end
    log.info("looked through the mods' files in %.1f s", os.clock() - started)

    local file = io.open(path, "wb")
    if file then
        file:write(json.encode({ signature = signature, tables = M.tables, actors = M.actors, users = M.users }))
        file:close()
    end
end

--- The mod folder something missing belongs to, nil when it was the game's.
function M.neededMod(missing) return missing:match("^/Game/Mods/([^/]+)/") end

--- "needs X, which ..." for the report.
function M.reason(missing)
    local owner = M.neededMod(missing)
    local thing = missing:match("[^./]+$")
    if owner then return ('needs "%s" from the mod %s, which is not installed'):format(thing, owner) end
    return ('was made for an older version of the game, "%s" does not exist any more'):format(thing)
end

return M
