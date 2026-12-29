-- Switches off mods that would end the game, for as long as they would.
--
-- Nothing in the mod's folder is touched for that. Its rows are not merged, and
-- when the loader asks the engine for the mod's blueprint it gets nothing. Once
-- the mod is updated, or the mod it needs is installed, it simply runs again.
--
-- The exception is a pak with a second version of another mod (see doubles.lua).
-- The game has mixed the two before any script runs, so that pak is put aside
-- while the game is closed, and until then the mod and all that build on it are
-- held back. Next to ReFusion no pak is renamed, because ReFusion reads them too,
-- and the player has to uninstall one of the two.
local cleanup = require("ff.cleanup")
local doubles = require("ff.doubles")
local inspect = require("ff.inspect")
local log = require("ff.log")
local scan = require("ff.scan")

local keepOn = {} -- lowercase names of mods the player wants no matter what

local M = {
    mods = {}, -- source -> { short = "for the player", long = "for the report" }
    count = 0,
    waiting = {}, -- source -> what has to happen before it works again
}

local SETTINGS = [[
; FusionFix switches off mods that would crash the game and lists them on the
; main menu. If it is wrong about one, put its name here as the window shows it,
; with commas between several. "all" keeps every mod on.
;
; Example: keep_on = SomeMod, author-AnotherMod

keep_on =
]]

local function readKeepOn()
    for line in scan.config("FusionFix.ini", SETTINGS):gmatch("[^\r\n]+") do
        local names = line:match("^%s*keep_on%s*=(.*)$")
        for name in (names or ""):gmatch("[^,]+") do keepOn[name:match("^%s*(.-)%s*$"):lower()] = true end
    end
end

--- By the name in the window, with or without its author.
local function isKeptOn(source)
    local name = source:lower()
    return keepOn.all or keepOn[name] or keepOn[name:match("^[^-]+%-(.+)$") or name]
end

local function switchOff(source, short, long)
    if M.mods[source] then return end
    if isKeptOn(source) then
        log.warn("%s would be switched off, but FusionFix.ini says to keep it: %s", source, long or short)
        return
    end
    M.mods[source] = { short = short, long = long or short }
    M.count = M.count + 1
    log.warn("%s is switched off, it would crash the game: %s", source, long or short)
end

local OUTDATED = "made for an older version of the game"

local function because(source, missing)
    local needs = inspect.neededMod(missing)
    switchOff(source, needs and ("needs the mod %s, which is not installed"):format(needs) or OUTDATED, inspect.reason(missing))
end

local function second(double)
    local file, by = double.file, double.by
    if double.carried then
        switchOff(file.source, ("brings its own version of %s along"):format(by.mod),
            ("it brings its own version of %s along, and the game mixes it with the one from %s"):format(by.mod, by.source))
    else
        switchOff(file.source, ("an older version of %s"):format(by.source),
            ("it is an older version of %s, and the game mixes the two"):format(by.source))
    end
end

--- The mods that suffer from a mix of two versions.
local function victims(double)
    local out = {}
    for _, source in ipairs(inspect.users[double.by.mod:lower()] or {}) do
        if source ~= double.file.source then out[#out + 1] = source end
    end
    return out
end

--- The loader looks a mod's blueprint up by its path. Without a path it finds
--- nothing and goes on with the next mod.
local function holdBack(paths)
    RegisterHook("/Script/AssetRegistry.AssetRegistryHelpers:GetAsset", function(_, parameter)
        local asset = parameter:get()
        if paths[asset.ObjectPath:ToString():lower()] then asset.ObjectPath = FName("None") end
    end)
end

--- mayRename: whether paks can be put aside.
function M.run(found, mayRename)
    readKeepOn()
    for _, double in ipairs(doubles.aside) do
        if isKeptOn(double.file.source) or double.carried and #victims(double) == 0 then
            cleanup.restoreFreed({ double.file.relative })
        else
            second(double)
        end
    end

    local paks, mixed = {}, {}
    for _, double in ipairs(doubles.active) do
        local file, by, users = double.file, double.by, victims(double)
        local clash = #users > 0 or not double.carried and inspect.actors[by.source]
        if clash and not isKeptOn(file.source) then
            second(double)
            paks[#paks + 1] = file.relative
            mixed[by.source] = true
            local why = mayRename and "clashes with one of the others, works again after a restart"
                or ("clashes with %s, uninstall that one or %s"):format(file.source, by.source)
            M.waiting[by.source] = why
            for _, source in ipairs(users) do M.waiting[source] = why end
        end
    end
    for _, file in ipairs(found.files) do
        -- Of a mixed mod it is not certain which version was looked at.
        if inspect.actors[file.source] and not mixed[file.source] then because(file.source, inspect.actors[file.source]) end
    end
    for _, job in ipairs(found.deltas) do
        local facts = inspect.tables[job.package]
        -- Of a loose table it is not certain that it is meant for the game at all.
        if job.loose then facts = {} end
        if facts.unknown then
            switchOff(job.source, OUTDATED, ("it adds to %s, which the game does not have any more"):format(facts.unknown))
        elseif facts.nothingLeft then
            because(job.source, facts.nothingLeft)
        end
    end
    if #paks > 0 and mayRename then
        cleanup.setAsideWhenClosed(paks)
        for source in pairs(M.waiting) do
            if not M.mods[source] then log.info("%s waits until the next start, when only one version is left", source) end
        end
    end

    local paths = {}
    for _, file in ipairs(found.files) do
        if M.mods[file.source] or M.waiting[file.source] then
            paths[("/Game/Mods/%s/ModActor.ModActor_C"):format(file.mod):lower()] = true
        end
    end
    if next(paths) then holdBack(paths) end
end

return M
