-- Everything that touches Unreal objects: loading assets, finding a table's
-- columns by their readable name, and converting values both ways.
local UEHelpers = require("UEHelpers")
local cooked = require("ff.cooked")

local M = {}

local TABLES = "/Game/main/datatables/"

--- Load by object path. UE4SS's LoadAsset asks the registry that was cooked
--- with the game, which never lists a mod's assets; this route does not.
function M.load(path)
    local object = StaticFindObject(path)
    if object and object:IsValid() then return object end
    local helpers = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    if not helpers or not helpers:IsValid() then return nil end
    local ok, loaded = pcall(function()
        return helpers:GetAsset({ ObjectPath = UEHelpers.FindOrAddFName(path) })
    end)
    if ok and loaded and loaded:IsValid() then return loaded end
    return nil
end

--- "list_props" -> "/Game/main/datatables/list_props.list_props".
--- "/Game/x/y" -> "/Game/x/y.y". Full object paths pass through.
function M.objectPath(name)
    if name:sub(1, 1) ~= "/" then name = TABLES .. name end
    if name:match("%.[^/]+$") then return name end
    return name .. "." .. name:match("([^/]+)$")
end

function M.shortTable(path)
    return path:sub(1, #TABLES) == TABLES and path:match("%.([^%.]+)$") or path
end

function M.pathOf(object)
    return object:GetFullName():match("^%S+ (.+)$")
end

--- Blueprint structs name their columns "price_27_397ABECF466FF5CA25FEBCBD300108FB".
local function shortColumn(full)
    return full:match("^(.-)_%d+_%x+$") or full
end

local function className(property)
    return (property:GetClass():GetFName():ToString():gsub("Property$", ""))
end

local columnCache = {}

--- Columns of a struct: { order = {column...}, by = {lowercase short name -> column} }
function M.columnsOf(struct)
    local path = M.pathOf(struct)
    if columnCache[path] then return columnCache[path] end
    local columns = { order = {}, by = {}, byId = {} }
    StaticFindObject(path):ForEachProperty(function(property)
        local full = property:GetFName():ToString()
        local column = { full = full, short = shortColumn(full), type = className(property), owner = path }
        if column.type == "Array" then
            local inner = property:GetInner()
            column.inner = className(inner)
            if column.inner == "Struct" then column.struct = M.pathOf(inner:GetStruct()) end
        end
        if column.type == "Struct" then column.struct = M.pathOf(property:GetStruct()) end
        columns.order[#columns.order + 1] = column
        columns.by[column.short:lower()] = column
        columns.by[full:lower()] = column
        columns.byId[(full:match("_%d+_(%x+)$") or full):lower()] = column
    end)
    columnCache[path] = columns
    return columns
end

--- nil when the table was built on a struct that is gone.
function M.rowStruct(dataTable)
    local ok, struct = pcall(function()
        local struct = dataTable:GetRowStruct()
        return struct:IsValid() and struct
    end)
    return ok and struct or nil
end

function M.columns(dataTable)
    return M.columnsOf(dataTable:GetRowStruct())
end

--- Which column a mod's stored column is today, and whether it is spelled the
--- same. The id at the end survives when a column is renamed, the name
--- survives when it is recreated.
function M.matching(columns, stored)
    local full = stored:lower()
    local column = columns.by[full]
    if column and column.full:lower() == full then return column, true end
    local short, id = full:match("^(.-)_%d+_(%x+)$")
    return columns.byId[id] or columns.by[short], false
end

function M.column(dataTable, name)
    local columns = M.columns(dataTable)
    local column = columns.by[name:lower()]
    if column then return column end
    local known = {}
    for _, each in ipairs(columns.order) do known[#known + 1] = each.short end
    error(('no column "%s". Columns: %s'):format(name, table.concat(known, ", ")), 0)
end

local function expect(value, kind, what)
    if type(value) ~= kind then
        error(("needs %s, got %s"):format(what, type(value)), 0)
    end
    return value
end

local toEngine = {}
toEngine.Text = function(value) return FText(expect(value, "string", "text")) end
toEngine.Name = function(value) return FName(expect(value, "string", "a name")) end
toEngine.Str = function(value) return expect(value, "string", "text") end
toEngine.Bool = function(value) return expect(value, "boolean", "true or false") end
toEngine.Float = function(value) return expect(value, "number", "a number") + 0.0 end
toEngine.Int = function(value)
    return math.tointeger(expect(value, "number", "a whole number")) or error("needs a whole number", 0)
end

--- "NewEnumerator6" is a name, not a number: entries get moved around. The
--- struct's own file says which list of entries it uses.
local function enumEntry(text, column)
    local list, entry = text:match("^(.-):*([^:]+)$")
    local enums, struct = {}, cooked.header(column.owner:match("^[^.]+"))
    for _, import in ipairs(struct and struct.imports or {}) do
        if import.class == "UserDefinedEnum" then
            enums[#enums + 1] = struct.imports[-import.outer].name .. "." .. import.name
            if import.name == list then enums = { enums[#enums] } break end
        end
    end
    local enum = #enums == 1 and M.load(enums[1])
    local found
    if enum then
        enum:ForEachName(function(name, number)
            if name:ToString():match("[^:]+$") == entry then found = number end
        end)
    end
    return found or error(('the game has no entry "%s" for this'):format(entry), 0)
end

toEngine.Byte = function(value, column)
    if type(value) == "string" then value = enumEntry(value, column) end
    value = type(value) == "number" and math.tointeger(value)
    if not value or value < 0 or value > 255 then error("needs a number from 0 to 255", 0) end
    return value
end
toEngine.Enum = toEngine.Byte
toEngine.Object = function(value)
    local path = M.objectPath(expect(value, "string", "an asset path"))
    return M.load(path) or error("asset not found: " .. path, 0)
end
toEngine.Class = function(value)
    local path = M.objectPath(expect(value, "string", "a class path"))
    if path:sub(1, 8) ~= "/Script/" and path:sub(-2) ~= "_C" then path = path .. "_C" end
    return M.load(path) or error("class not found: " .. path, 0)
end

--- cooked.lua hands structs over as a list of stored columns.
toEngine.Struct = function(value, column)
    if not value.tags then return value end
    local columns, out = M.columnsOf(StaticFindObject(column.struct)), {}
    for _, tag in ipairs(value.tags) do
        local inner = M.matching(columns, tag.name)
        if inner and tag.value ~= nil then out[inner.full] = M.convert(inner, tag.value) end
    end
    return out
end

function M.convert(column, value)
    if column.type == "Array" then
        local convert = column.inner ~= "Array" and toEngine[column.inner]
        if not convert then error("lists of " .. tostring(column.inner) .. " cannot be written from a data file", 0) end
        local out = {}
        for i, item in ipairs(expect(value, "table", "a [list]")) do out[i] = convert(item, column) end
        return out
    end
    local convert = toEngine[column.type]
    if not convert then error(column.type .. " columns cannot be written from a data file", 0) end
    -- "spawnAsObject" is stored as an Object but always holds a class.
    if column.type == "Object" and type(value) == "string" and value:sub(-2) == "_C" then convert = toEngine.Class end
    return convert(value, column)
end

--- True when an object column points at something.
function M.isSet(object)
    if object == nil then return false end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid and true or false
end

local fromEngine = {}
fromEngine.Text = function(value) return value:ToString() end
fromEngine.Name = fromEngine.Text
fromEngine.Str = fromEngine.Text
fromEngine.Object = function(value) return M.isSet(value) and M.pathOf(value) or nil end
fromEngine.Class = fromEngine.Object
local function same(value) return value end
fromEngine.Bool, fromEngine.Float, fromEngine.Int, fromEngine.Byte, fromEngine.Enum = same, same, same, same, same

--- Column value as plain Lua, or nil when the type has no plain form.
function M.read(row, column)
    local ok, result = pcall(function()
        if column.type == "Array" then
            local convert = fromEngine[column.inner]
            if not convert then return nil end
            local out = {}
            row[column.full]:ForEach(function(_, item) out[#out + 1] = convert(item:get()) end)
            return out
        end
        local convert = fromEngine[column.type]
        return convert and convert(row[column.full])
    end)
    if ok then return result end
    return nil
end

--- Row names of a table as plain strings.
function M.rowNames(dataTable)
    local names = {}
    for _, name in pairs(dataTable:GetRowNames()) do
        names[#names + 1] = type(name) == "string" and name or name:ToString()
    end
    return names
end

return M
