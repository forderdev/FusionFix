-- Adds the key bindings mods ship as DefaultInput.ini, the file the Unreal
-- editor writes: in the package's cfg folder or inside the pak. The original
-- baked these into its patch pak.
local cooked = require("ff.cooked")
local log = require("ff.log")
local merge = require("ff.merge")
local scan = require("ff.scan")

local M = {}

local function field(text, name)
    local value = text:match("[%(,]%s*" .. name .. '%s*=%s*"([^"]*)"') or text:match("[%(,]%s*" .. name .. "%s*=%s*([^,%)]+)")
    return value and value:match("^%s*(.-)%s*$")
end

function M.parse(text)
    local found = {}
    for line in text:gmatch("[^\r\n]+") do
        local kind, body = line:match("^%s*%+?(%a+)Mappings%s*=%s*(%(.+%))%s*$")
        local name = body and field(body, kind == "Axis" and "AxisName" or "ActionName")
        local key = body and field(body, "Key")
        if name and key and (kind == "Action" or kind == "Axis") then
            local function flag(which) return (field(body, which) or ""):lower() == "true" end
            found[#found + 1] = {
                axis = kind == "Axis", name = name, key = key, scale = tonumber(field(body, "Scale")) or 1.0,
                shift = flag("bShift"), ctrl = flag("bCtrl"), alt = flag("bAlt"), cmd = flag("bCmd"),
            }
        end
    end
    return found
end

local function inputSettings()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    return settings and settings:IsValid() and settings or nil
end

local function isBound(settings, binding)
    local mappings = {}
    if binding.axis then
        settings:GetAxisMappingByName(FName(binding.name), mappings)
    else
        settings:GetActionMappingByName(FName(binding.name), mappings)
    end
    return next(mappings) ~= nil
end

local function add(settings, binding)
    local key = { KeyName = FName(binding.key) }
    if binding.axis then
        settings:AddAxisMapping({ AxisName = FName(binding.name), Scale = binding.scale, Key = key }, false)
    else
        settings:AddActionMapping({
            ActionName = FName(binding.name), Key = key,
            bShift = binding.shift, bCtrl = binding.ctrl, bAlt = binding.alt, bCmd = binding.cmd,
        }, false)
    end
end

--- Adds the bindings whose action or axis has no key yet. One that has a key
--- was either shipped by the game or rebound by the player, so it stays.
local function addMissing(settings, bindings)
    local bound, added = {}, 0
    for _, binding in ipairs(bindings) do
        local id = (binding.axis and "axis " or "action ") .. binding.name
        local ok, err = pcall(function()
            if bound[id] == nil then bound[id] = isBound(settings, binding) end
            if bound[id] then return end
            add(settings, binding)
            added = added + 1
        end)
        if not ok then
            bound[id] = true
            merge.problem(binding.file, "%s: %s", binding.name, tostring(err))
        end
    end
    if added > 0 then settings:ForceRebuildKeymaps() end
    return added
end

--- Most paks are compressed, and then only the game can read them. It sees one
--- DefaultInput.ini per path, so with several the size tells whose it is.
local function textOf(file)
    if file.text then return file.text end
    local data = cooked.file(file.path)
    if data and #data == file.size then return scan.toUtf8(data) end
    if merge.afterReFusion then return "" end -- that is ReFusion's, with the bindings of all mods in it
    merge.problem(file.name, "its key bindings are hidden by another DefaultInput.ini, it should ship them as cfg/%s-DefaultInput.ini", file.name)
    return ""
end

local axes = {}

function M.apply(files)
    if #files == 0 then return end
    local settings = inputSettings()
    if not settings then
        log.warn("no input settings, key bindings were not added")
        return
    end
    local all = {}
    for _, file in ipairs(files) do
        for _, binding in ipairs(M.parse(textOf(file))) do
            binding.file = file.name
            all[#all + 1] = binding
            if binding.axis then axes[#axes + 1] = binding end
        end
    end
    log.info("key bindings: %d added from %d file(s)", addMissing(settings, all), #files)
end

function M.hasAxes() return #axes > 0 end

--- When the game applies its settings it deletes every axis and puts only the
--- mouse back, so the mods' axes have to be put back too.
function M.restoreAxes()
    local settings = inputSettings()
    if not settings then return end
    local problems = #merge.problems
    addMissing(settings, axes)
    if #merge.problems > problems then axes = {} end -- once is enough
end

return M
