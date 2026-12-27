-- Finds mods that are there twice, in two versions.
--
-- A mod's files have fixed paths inside the game. With two versions installed
-- the game takes some files from one and some from the other. The mod itself
-- mostly survives that, but mods that build on it get data they were not made
-- for, and that ends the game. It happens when a mod was published again under
-- a new name while others still ask for the old one, and when a pak carries a
-- copy of another mod along. off.lua decides which of them have to go.
local M = {
    -- { file = the one that would have to go, by = the one that stays,
    --   carried = true when it is another mod with a copy inside }
    active = {},
    aside = {}, -- the same for paks that have been put aside already
    freed = {}, -- paks put aside whose other half is not installed any more
}

local function versionOf(modsFolder, source)
    local file = io.open(modsFolder .. "\\" .. source .. "\\manifest.json", "rb")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    local major, minor, patch = text:match('"version_number"%s*:%s*"(%d+)%.(%d+)%.(%d+)')
    return major and { tonumber(major), tonumber(minor), tonumber(patch) }
end

local function isOlder(a, b)
    if not a or not b then return false end
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] < b[i] end
    end
    return false
end

local function sameFiles(a, b)
    for path in pairs(a) do if not b[path] then return false end end
    for path in pairs(b) do if not a[path] then return false end end
    return true
end

local function replacedBy(file, all)
    local best, carried
    for _, other in ipairs(all) do
        local name = other.mod:lower()
        local copy, original = file.folders[name], other.folders[name]
        if other.source ~= file.source and copy and original then
            local sameMod = file.mod:lower() == name
            local clash
            if sameMod then clash = isOlder(file.version, other.version) else clash = not sameFiles(copy, original) end
            if clash and (not best or isOlder(best.version, other.version)) then best, carried = other, not sameMod end
        end
    end
    return best and { file = file, by = best, carried = carried }
end

function M.run(found, modsFolder)
    local all = {}
    for _, list in ipairs({ found.files, found.aside }) do
        for _, file in ipairs(list) do
            file.version = versionOf(modsFolder, file.source)
            all[#all + 1] = file
        end
    end
    for _, file in ipairs(found.files) do
        M.active[#M.active + 1] = replacedBy(file, all)
    end
    for _, file in ipairs(found.aside) do
        local double = replacedBy(file, all)
        if double then table.insert(M.aside, double) else table.insert(M.freed, file.relative) end
    end
end

return M
