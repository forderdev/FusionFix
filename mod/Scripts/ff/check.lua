-- Looks over the rows mods added and says what will go wrong in game, in the
-- words of the mod that added them. These all end up as an "error" prop or a
-- recipe that silently cannot be made.
local engine = require("ff.engine")
local merge = require("ff.merge")

local M = {}

local function reader(dataTable)
    local columns = engine.columns(dataTable)
    return function(row, name)
        local column = columns.by[name:lower()]
        return column and engine.read(row, column)
    end
end

function M.run()
    local props = engine.load(engine.objectPath("list_props"))
    if not props then return end
    local function isProp(name) return props:FindRow(name) ~= nil end

    local function each(tableName, visit)
        local entry = merge.tables[engine.objectPath(tableName)]
        local base = entry and engine.load(entry.path)
        if not base then return end
        local get = reader(base)
        for name, source in pairs(entry.owners) do
            local row = base:FindRow(name)
            if row ~= nil then visit(name, source, function(column) return get(row, column) end) end
        end
    end

    each("list_props", function(name, source, get)
        if not get("mesh") and not get("spawnAsObject") and not get("parseNameToObject") then
            merge.problem(source, 'prop "%s" has no mesh and no spawnAsObject, it will spawn as "error"', name)
        end
    end)
    each("list_craftRecipes", function(name, source, get)
        for _, column in ipairs({ "ingredients", "result" }) do
            for _, prop in ipairs(get(column) or {}) do
                if not isProp(prop) then
                    merge.problem(source, 'recipe "%s" needs the prop "%s", which does not exist', name, prop)
                end
            end
        end
    end)
    each("list_store", function(name, source, get)
        local asProp = get("asProp")
        if asProp and asProp ~= "" and asProp ~= "None" then
            if not isProp(asProp) then
                merge.problem(source, 'shop entry "%s" sells the prop "%s", which does not exist', name, asProp)
            end
        elseif not get("object") and not get("parseRowNameToObject") then
            merge.problem(source, 'shop entry "%s" has neither object nor asProp, there is nothing to deliver', name)
        end
    end)
end

return M
