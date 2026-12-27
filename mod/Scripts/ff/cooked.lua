-- Reads cooked assets the way they are stored, without loading them.
--
-- Two things can only be seen here. Every column of a blueprint struct carries
-- a number of its own ("price_27_397ABECF..."), and the game got new numbers
-- over time. Unreal silently drops the columns it does not recognise, so a mod
-- made for an older version loads with props that have no name and no mesh. The
-- values are still in the file. And a blueprint whose parent class is gone
-- ends the game the moment it is loaded, so that has to be known before.
--
-- The game's own file plugin does the reading. It sees what is inside the paks,
-- already unpacked, whatever they are compressed with.
local M = {}

local ROOT = "../../../"
local CONTENT = ROOT .. "VotV/Content/"

local function readFile(path)
    local files = StaticFindObject("/Script/FileSDK.Default__FileSDKBPLibrary")
    if not files or not files:IsValid() then return nil end
    local bytes = {}
    local ok, found = pcall(function() return files:ReadBytesFromFile(path, bytes) end)
    if not ok or not found or #bytes == 0 then return nil end
    for i = 1, #bytes do bytes[i] = string.char(bytes[i]:get()) end
    return table.concat(bytes)
end

-- ---- package header --------------------------------------------------------

local Reader = {}
Reader.__index = Reader

local function reader(data, at, names) return setmetatable({ data = data, at = at or 1, names = names }, Reader) end

function Reader:get(format)
    local a, b
    a, b, self.at = string.unpack("<" .. format, self.data, self.at)
    if self.at == nil then self.at, b = b, nil end
    return a, b
end

function Reader:text()
    local length = self:get("i4")
    if length >= 0 then
        local text = self.data:sub(self.at, self.at + length - 2)
        self.at = self.at + length
        if not text:find("[\x80-\xff]") then return text end
        return (text:gsub("[\x80-\xff]", function(c) return utf8.char(c:byte()) end)) -- Latin-1
    end
    local out, stop = {}, self.at - length * 2 - 2
    while self.at < stop do
        local unit = self:get("I2")
        if unit >= 0xD800 and unit < 0xDC00 then
            unit = 0x10000 + ((unit - 0xD800) << 10) + (self:get("I2") - 0xDC00)
        end
        out[#out + 1] = utf8.char(unit)
    end
    self.at = stop + 2
    return table.concat(out)
end

function Reader:name()
    local index, number = self:get("i4i4")
    local name = self.names[index]
    return number == 0 and name or name .. "_" .. (number - 1)
end

--- A file by its path inside the paks, "VotV/Config/DefaultInput.ini". When
--- several paks have it, this is the one the game sees.
function M.file(path) return readFile(ROOT .. path) end

--- Whether the game sees the copy of a file that is this many bytes long.
function M.isFrom(path, size)
    local data = M.file(path)
    return data ~= nil and #data == size
end

local cache = {}

--- Lets go of everything read so far.
function M.forget() cache = {} end

--- False when the game has no file plugin, then none of this works.
function M.available() return M.header("/Game/main/datatables/list_props") ~= nil end

--- Header of "/Game/x/y": { imports, exports } or nil when there is no such file.
function M.header(package)
    if cache[package] ~= nil then return cache[package] or nil end
    cache[package] = false
    local data = readFile(CONTENT .. package:gsub("^/Game/", "") .. ".uasset")
    if not data then return nil end

    local names = {}
    local r = reader(data, 21, names)
    r.at = r.at + 4 + 20 * string.unpack("<i4", data, 21)
    local asset = { package = package, headerSize = r:get("i4"), names = names, imports = {}, exports = {} }
    r:text()
    r:get("I4")
    local nameCount, nameAt = r:get("i4i4")
    r:get("i4i4")
    local exportCount, exportAt = r:get("i4i4")
    local importCount, importAt = r:get("i4i4")

    r.at = nameAt + 1
    for i = 0, nameCount - 1 do
        names[i] = r:text()
        r:get("I4")
    end
    r.at = importAt + 1
    for i = 1, importCount do
        r:get("i4i4")
        local class = r:name()
        asset.imports[i] = { class = class, outer = r:get("i4"), name = r:name() }
    end
    for i = 1, exportCount do
        r.at = exportAt + 1 + (i - 1) * 104
        local class, super = r:get("i4i4")
        local _, outer = r:get("i4i4")
        local name = r:name()
        r:get("I4")
        local _, at = r:get("i8i8")
        asset.exports[i] = { class = class, super = super, outer = outer, name = name, at = at }
    end
    cache[package] = asset
    return asset
end

--- Object path behind a reference: "/Game/x/y.y_C", or nil for "nothing".
local function pathOf(asset, index)
    local names = {}
    while index ~= 0 do
        local entry = index < 0 and asset.imports[-index] or asset.exports[index]
        table.insert(names, 1, entry.name)
        if index > 0 and entry.outer == 0 then table.insert(names, 1, asset.package) end
        index = entry.outer
    end
    if #names == 0 then return nil end
    return names[1] .. (#names > 1 and "." .. table.concat(names, ".", 2) or "")
end

-- ---- rows ------------------------------------------------------------------

local value = {}
value.Bool = function(_, tag) return tag.bool end
value.Int = function(r) return r:get("i4") end
value.Float = function(r) return r:get("f") end
value.Name = function(r) return r:name() end
value.Str = function(r) return r:text() end
value.Object = function(r, tag) return pathOf(tag.asset, r:get("i4")) end
value.Class = value.Object
value.Enum = function(r) return r:name() end
value.Byte = function(r, tag)
    if tag.inner == "None" then return r:get("I1") end
    return r:name()
end
value.Text = function(r)
    r:get("I4")
    local kind = r:get("i1")
    if kind == -1 then return r:get("I4") ~= 0 and r:text() or "" end
    if kind ~= 0 then error("this kind of text cannot be read", 0) end
    r:text()
    r:text()
    return r:text()
end

local readTags

--- Structs that are stored as bare numbers instead of named members.
local PLAIN = {
    Vector2D = { "f", "X", "Y" }, Vector = { "f", "X", "Y", "Z" }, Rotator = { "f", "Pitch", "Yaw", "Roll" },
    LinearColor = { "f", "R", "G", "B", "A" }, Color = { "I1", "B", "G", "R", "A" }, IntPoint = { "i4", "X", "Y" },
}
local function readStruct(r, tag)
    if tag.struct == "DateTime" then
        if r:get("i8") ~= 0 then error("dates cannot be read", 0) end
        return nil
    end
    local plain = PLAIN[tag.struct]
    if not plain then return { tags = readTags(r, tag.asset) } end
    local out = {}
    for i = 2, #plain do out[plain[i]] = r:get(plain[1]) end
    return out
end
value.Struct = readStruct
value.Array = function(r, tag)
    local count, out = r:get("i4"), {}
    local item = { asset = tag.asset, inner = tag.inner }
    if tag.inner == "Struct" then
        r:name() r:name() r:get("i4i4")
        item.struct = r:name()
        r.at = r.at + 17
    elseif tag.inner == "Byte" then
        item.inner = tag.size == 4 + count and "None" or "enum"
    end
    for i = 1, count do
        if tag.inner == "Bool" then item.bool = r:get("I1") ~= 0 end
        out[i] = value[tag.inner](r, item) or false
    end
    return out
end

--- The stored columns of one row: a list of { name, type, value } or { name, type, problem }.
function readTags(r, asset)
    local out = {}
    while true do
        local name = r:name()
        if name == "None" then return out end
        local tag = { asset = asset, name = name, type = (r:name():gsub("Property$", "")) }
        tag.size = r:get("i4i4")
        if tag.type == "Struct" then
            tag.struct = r:name()
            r.at = r.at + 16
        elseif tag.type == "Bool" then
            tag.bool = r:get("I1") ~= 0
        elseif tag.type == "Byte" or tag.type == "Enum" or tag.type == "Array" or tag.type == "Set" then
            tag.inner = r:name():gsub("Property$", "")
        elseif tag.type == "Map" then
            r:name() r:name()
        end
        if r:get("I1") ~= 0 then r.at = r.at + 16 end
        local start = r.at
        if value[tag.type] then
            local ok, result = pcall(value[tag.type], r, tag)
            if ok then tag.value = result else tag.problem = tostring(result) end
        else
            tag.problem = tag.type .. " columns cannot be read"
        end
        r.at = start + tag.size
        out[#out + 1] = tag
    end
end

--- All rows of a mod's table: { { name, tags }, ... }, or nil and the reason.
function M.rows(package)
    local asset = M.header(package)
    local data = asset and readFile(CONTENT .. package:gsub("^/Game/", "") .. ".uexp")
    if not data then return nil, "the file could not be read" end
    for _, export in ipairs(asset.exports) do
        if (pathOf(asset, export.class) or ""):find("DataTable$") then
            local r = reader(data, export.at - asset.headerSize + 1, asset.names)
            local ok, rows = pcall(function()
                readTags(r, asset)
                if r:get("I4") ~= 0 then r.at = r.at + 16 end
                local out = {}
                for i = 1, r:get("i4") do out[i] = { name = r:name(), tags = readTags(r, asset) } end
                return out
            end)
            if ok then return rows end
            return nil, tostring(rows)
        end
    end
    return nil, "it is not a table"
end

--- The name of the table in the file, false when it holds something else, nil when it cannot be read.
function M.tableName(package)
    local asset = M.header(package)
    if not asset then return nil end
    for _, export in ipairs(asset.exports) do
        if (pathOf(asset, export.class) or ""):find("DataTable$") then return export.name end
    end
    return false
end

--- True when the file mentions a column that the game's table does not have.
function M.mayBeOutdated(package, columns)
    local asset = M.header(package)
    for _, name in pairs(asset and asset.names or {}) do
        if #name > 34 and name:find("_%d+_%x+$") and not columns.by[name:lower()] then return true end
    end
    return false
end

-- ---- would loading it end the game? ----------------------------------------

local function exportPaths(asset)
    if not asset.paths then
        asset.paths = {}
        for i in ipairs(asset.exports) do asset.paths[pathOf(asset, i):lower()] = true end
    end
    return asset.paths
end

--- The mod blueprints a file cannot be loaded without. Meshes, textures and
--- the like have no parent class, so there is no need to look into those.
local function blueprintsIn(asset)
    local out = {}
    for _, import in ipairs(asset and asset.imports or {}) do
        if import.class:find("GeneratedClass$") and import.outer < 0 then
            local home = asset.imports[-import.outer].name
            if home:find("^/Game/Mods/") then out[#out + 1] = home end
        end
    end
    return out
end

local own = {}

--- What this one file inherits from that does not exist, or nil.
local function ownMissing(package, asset)
    if own[package] ~= nil then return own[package] or nil end
    own[package] = false
    for _, export in ipairs(asset.exports) do
        local parent = export.super < 0 and pathOf(asset, export.super)
        if parent and parent:find("^/Game/") then
            local home = M.header(parent:match("^[^.]+"))
            if not home or not exportPaths(home)[parent:lower()] then
                own[package] = parent
                return parent
            end
        end
    end
    return nil
end

--- Calls visit(package, asset) for a mod blueprint and all the mod blueprints
--- that get loaded along with it, until one call returns something.
local function walk(package, visit)
    local queue, seen = { package }, { [package:lower()] = true }
    for _, current in ipairs(queue) do -- grows while it runs
        local asset = M.header(current)
        local result = asset and visit(current, asset)
        if result then return result end
        for _, blueprint in ipairs(blueprintsIn(asset)) do
            if not seen[blueprint:lower()] then
                seen[blueprint:lower()] = true
                queue[#queue + 1] = blueprint
            end
        end
    end
    return nil
end

--- nil when "/Game/Mods/x/y" can be loaded, else what it needs and does not get.
function M.missingParent(package) return walk(package, ownMissing) end

--- The first file of the game that "/Game/Mods/x/y" mentions and matches("main/lib") accepts.
function M.firstUse(package, matches)
    return walk(package, function(_, asset)
        for _, import in ipairs(asset.imports) do
            local path = import.class == "Package" and import.name:match("^/Game/(.+)$")
            if path and matches(path:lower()) then return path end
        end
    end)
end

--- A struct of the game that a blueprint works with and that is gone. It loads,
--- but reading a member of that struct ends the game too.
local function missingStruct(package)
    local asset = M.header(package)
    for _, import in ipairs(asset and asset.imports or {}) do
        if import.class == "UserDefinedStruct" and import.outer < 0 then
            local home = asset.imports[-import.outer].name
            if home:find("^/Game/") and not M.header(home) then return home .. "." .. import.name end
        end
    end
    return nil
end

--- What a blueprint can ask before it uses something another mod may not bring.
local QUESTIONS = { IsValid = true, IsValidClass = true, NotEqual_ObjectObject = true, EqualEqual_ObjectObject = true }

--- The same for a mod's own actor. Many of them ask first whether the other mod
--- is there, so only one that never asks anything is sure to fail.
function M.missingStructUnasked(package)
    local missing = missingStruct(package)
    if not missing then return nil end
    local asset = M.header(package)
    for _, import in ipairs(asset.imports) do
        if import.class == "Function" and QUESTIONS[import.name] then return nil end
    end
    for _, name in pairs(asset.names) do
        if name == "K2Node_DynamicCast_bSuccess" then return nil end
    end
    return missing
end

--- The blueprints a table refers to that would end the game: { lowercase package -> what is missing }.
function M.dangerous(package)
    local out = {}
    for _, blueprint in ipairs(blueprintsIn(M.header(package))) do
        out[blueprint:lower()] = M.missingParent(blueprint) or missingStruct(blueprint)
    end
    return out
end

return M
