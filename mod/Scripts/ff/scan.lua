-- Finds what the installed mods want merged, without starting any process.
local files = require("ff.files")
local log = require("ff.log")
local pak = require("ff.pak")

local M = {}

local function eachFile(folder, relative, visit)
    for _, file in pairs(folder.__files or {}) do visit(relative .. file.__name, file.__name) end
    for key, child in pairs(folder) do
        if type(child) == "table" and key ~= "__files" then
            eachFile(child, relative .. tostring(key) .. "\\", visit)
        end
    end
end

--- Text as UTF-8. Unreal and Windows Notepad also like to write UTF-16, with or
--- without a mark at the start.
function M.toUtf8(text)
    if text:sub(1, 3) == "\239\187\191" then return text:sub(4) end
    local first, second = text:byte(1, 2)
    if not second then return text end
    local marked = first == 255 and second == 254 or first == 254 and second == 255
    if not marked and (first == 0) == (second == 0) then return text end
    local unit, out, high = (first == 255 or second == 0) and "<I2" or ">I2", {}, nil
    for at = marked and 3 or 1, #text - 1, 2 do
        local code = string.unpack(unit, text, at)
        if code >= 0xD800 and code < 0xDC00 then
            high = code
        else
            if high then code, high = 0x10000 + ((high - 0xD800) << 10) + (code - 0xDC00), nil end
            out[#out + 1] = utf8.char(code)
        end
    end
    return table.concat(out)
end

local function readFile(root, relative)
    local file = files.open(root, relative)
    if not file then return nil end
    local text = file:read("a")
    file:close()
    return M.toUtf8(text)
end

--- A settings file in the profile's cfg folder, written on the first start. Not
--- part of the package, because updates would overwrite what the player wrote.
function M.config(name, default)
    local text = readFile(files.CFG, name)
    if text then return text end
    local file = io.open(files.CFG .. name, "wb")
    if file then
        file:write((default:gsub("\n", "\r\n")))
        file:close()
    end
    return default
end

--- "VotV/Content/Mods/X/_Content/main/datatables/_list_props.uasset"
---   -> delta "/Game/Mods/X/_Content/main/datatables/_list_props._list_props"
---   -> base  "/Game/main/datatables/list_props.list_props"
--- Some mods have their _list_props in another folder called datatables. That
--- means the same, unless the game has no such table: then it is the mod's own.
--- Such a job is "loose".
function M.deltaFromPath(path)
    local inside = path:match("^[^/]+/[Cc]ontent/(.+)%.[Uu][Aa]sset$")
    local folder, name = ("/" .. (inside or "")):match("^(.*/)_([^/]+)$")
    if not name then return nil end
    local target, loose = folder:match("^.-/_[Cc]ontent(/.*)$"), nil
    if not target then
        if not folder:lower():find("/datatables/$") then return nil end
        target, loose = "/main/datatables/", true
    end
    local package = "/Game/" .. inside
    return {
        package = package,
        delta = package .. "._" .. name,
        base = ("/Game%s%s.%s"):format(target, name, name),
        loose = loose,
    }
end

--- A pak and the mod folders in it: { ["voidmod2"] = { [path] = true } }.
local function describe(file, source, names, size)
    local folders = {}
    for _, path in ipairs(names) do
        local folder, inside = path:lower():match("/content/mods/([^/]+)/(.+)$")
        if folder then
            folders[folder] = folders[folder] or {}
            folders[folder][inside] = true
        end
    end
    local mod = file.name:gsub("%.[Pp][Aa][Kk].*$", "")
    return { relative = file.relative, source = source, mod = mod, size = size, folders = folders }
end

local function isInput(name) return name:lower():find("defaultinput%.ini$") ~= nil end

--- Files for which it matters how large they are, see cooked.isFrom.
local function isWanted(path)
    local job = M.deltaFromPath(path)
    return isInput(path) or job and job.loose
end

--- A mod that packs the game's own table replaces it outright.
function M.replacedTable(path)
    return path:match("^[^/]+/Content/main/datatables/([^/_][^/]*)%.uasset$")
end

function M.run()
    local found = { deltas = {}, packs = {}, inputs = {}, replaced = {}, files = {}, aside = {}, stalePatch = nil, parked = {}, unreadable = {}, paks = 0 }

    local ok, tree = pcall(IterateGameDirectories)
    local game = ok and tree and tree.Game
    if not game then
        log.warn("could not list the game folders: %s", tostring(tree))
        return found
    end

    local paks = game.Content and game.Content.Paks and game.Content.Paks.LogicMods
    local all = {}
    if paks then
        eachFile(paks, "", function(relative, name) all[#all + 1] = { relative = relative, name = name } end)
    end
    -- Same order on every machine, so two mods fighting over a row always end the same way.
    table.sort(all, function(a, b) return a.relative:lower() < b.relative:lower() end)

    for _, file in ipairs(all) do
        local lower = file.name:lower()
        local source = file.relative:match("^([^\\]+)\\") or file.name
        if lower == "fusionpatch_p.pak" then
            found.stalePatch = file.relative
        elseif lower:find("%.pak%.off%-by%-fusionfix$") then
            local listed, names, size = pcall(pak.list, file.relative)
            if listed and not lower:find("^fusionpatch_p") then
                found.aside[#found.aside + 1] = describe(file, source, names, size)
            end
        elseif lower:find("%.fusionfix%-disabled$") or lower:find("%.disabled%-by%-refusion$") then
            if not lower:find("^fusionpatch_p") then found.parked[#found.parked + 1] = file.relative end
        elseif lower:find("%.pak$") then
            found.paks = found.paks + 1
            local listed, names, size, entries = pcall(pak.list, file.relative, isWanted)
            found.files[#found.files + 1] = describe(file, source, listed and names or {}, size or 0)
            if not listed then
                log.warn("%s: %s, skipped", file.relative, tostring(names))
                found.unreadable[#found.unreadable + 1] = { name = source, why = tostring(names) }
            else
                for path, entry in pairs(entries) do
                    if isInput(path) then
                        local text = pak.read(file.relative, entry)
                        found.inputs[#found.inputs + 1] = { name = source, text = text and M.toUtf8(text), path = path, size = entry.size }
                    end
                end
                for _, path in ipairs(names) do
                    local job = M.deltaFromPath(path)
                    if job then
                        job.source = source
                        if job.loose and entries[path] then job.path, job.size = path, entries[path].size end
                        found.deltas[#found.deltas + 1] = job
                    else
                        local name = M.replacedTable(path)
                        if name then
                            found.replaced[name] = found.replaced[name] or {}
                            table.insert(found.replaced[name], source)
                        end
                    end
                end
            end
        elseif lower:find("%.fusion%.json$") or lower:find("%.fusion%.lua$") then
            local text = readFile(files.PAKS, file.relative)
            if text then
                found.packs[#found.packs + 1] = {
                    source = source, name = file.name, text = text, lua = lower:sub(-4) == ".lua",
                    path = files.PAKS .. file.relative,
                }
            else
                log.warn("%s could not be read", file.relative)
            end
        end
    end

    if game.Config then
        eachFile(game.Config, "", function(relative, name)
            if isInput(name) then
                local text = readFile(files.CFG, relative)
                if text then found.inputs[#found.inputs + 1] = { name = name, text = text } end
            end
        end)
    end
    table.sort(found.inputs, function(a, b) return a.name:lower() < b.name:lower() end)
    files.cleanUp()
    return found
end

return M
