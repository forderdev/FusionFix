-- Data files a mod can ship instead of, or next to, a cooked table:
--   pak/<anything>.fusion.json   rows written by hand
--   pak/<anything>.fusion.lua    the same, computed
local json = require("ff.json")
local engine = require("ff.engine")
local merge = require("ff.merge")
local log = require("ff.log")

local M = {}

local SECTIONS = { add = true, patch = true, remove = true }

--- The object inside data[key], or an error that says which one is wrong.
local function object(value, what)
    if value == nil then return {} end
    if type(value) ~= "table" then error(what .. " has to be an { object }", 0) end
    return value
end

local function columnsOnly(values)
    local out, order = {}, {}
    for _, key in ipairs(json.keys(values)) do
        if key:sub(1, 1) ~= "$" then
            out[key] = values[key]
            order[#order + 1] = key
        end
    end
    return setmetatable(out, { order = order })
end

local function loadJson(pack)
    local data = json.decode(pack.text)
    if type(data) ~= "table" then error("the file has to be an { object }", 0) end
    for _, section in ipairs(json.keys(data)) do
        if not SECTIONS[section] and tostring(section):sub(1, 1) ~= "$" then
            error(('"%s" is not a section, use "add", "patch" or "remove"'):format(tostring(section)), 0)
        end
    end
    for _, tableName in ipairs(json.keys(object(data.add, '"add"'))) do
        for _, row in ipairs(json.keys(object(data.add[tableName], tableName))) do
            local values = object(data.add[tableName][row], row)
            merge.queueAdd(pack.source, tableName, row, values["$from"], columnsOnly(values))
        end
    end
    for _, tableName in ipairs(json.keys(object(data.patch, '"patch"'))) do
        for _, row in ipairs(json.keys(object(data.patch[tableName], tableName))) do
            merge.queuePatch(pack.source, tableName, row, columnsOnly(object(data.patch[tableName][row], row)))
        end
    end
    for _, tableName in ipairs(json.keys(object(data.remove, '"remove"'))) do
        for _, row in ipairs(object(data.remove[tableName], tableName)) do merge.queueRemove(pack.source, tableName, row) end
    end
end

local function api(source)
    local function open(tableName)
        return engine.load(engine.objectPath(tableName)) or error("the game has no table " .. tableName, 3)
    end
    return {
        add = function(tableName, row, values)
            merge.queueAdd(source, tableName, row, values["$from"], columnsOnly(values))
        end,
        patch = function(tableName, row, values) merge.queuePatch(source, tableName, row, values) end,
        remove = function(tableName, row) merge.queueRemove(source, tableName, row) end,
        has = function(tableName, row) return open(tableName):FindRow(row) ~= nil end,
        get = function(tableName, row, column)
            local base = open(tableName)
            local found = base:FindRow(row)
            if found == nil then return nil end
            return engine.read(found, engine.column(base, column))
        end,
        rows = function(tableName) return engine.rowNames(open(tableName)) end,
        log = function(message) log.info("%s: %s", source, tostring(message)) end,
    }
end

local function loadLua(pack)
    local chunk, err = load(pack.text, "=" .. pack.name, "t")
    if not chunk then error(err, 0) end
    local setup = chunk()
    if type(setup) ~= "function" then error("the file has to return a function(fusion)", 0) end
    setup(api(pack.source))
end

--- Runs on the game thread, once the game's tables can be read.
function M.queue(list)
    for _, pack in ipairs(list) do
        local ok, err = pcall(pack.lua and loadLua or loadJson, pack)
        if ok then
            log.info("%s: read %s", pack.source, pack.name)
        else
            merge.problem(pack.source, "%s: %s", pack.name, tostring(err))
        end
    end
end

return M
