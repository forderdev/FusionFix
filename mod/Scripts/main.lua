-- FusionFix 1.0.2
--
-- Lets several mods add props, shop entries, recipes and so on to Voices of the
-- Void at once. Reads mods made for NynrahGhost's Fusion as they are and does
-- not need Fusion itself. Written from scratch; contains no code from Fusion.
local VERSION = "1.0.2"

local folder = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("/", "\\"):match("^(.*)\\[Ss]cripts\\[^\\]+$")
local modsFolder = folder:match("^(.*)\\[^\\]+$")

local log = require("ff.log")
log.open(folder)
log.info("version %s", VERSION)

local timer = require("ff.timer") -- starts its loop, which has to happen now

local cleanup = require("ff.cleanup")
local reFusionIsBack = cleanup.undoRenames(folder, modsFolder, VERSION)
local hasReFusion = cleanup.hasReFusion(modsFolder)
if hasReFusion then log.info("ReFusion is installed, its files are left alone and no pak is renamed") end

local scan = require("ff.scan")
local found = scan.run()
log.info("%d pak(s) read: %d mod table(s), %d data file(s), %d key binding file(s)",
    found.paks, #found.deltas, #found.packs, #found.inputs)

local doubles = require("ff.doubles")
doubles.run(found, modsFolder)
cleanup.restoreFreed(doubles.freed)
if not hasReFusion then -- otherwise these are ReFusion's
    cleanup.restoreParked(found.parked)
    if found.stalePatch then cleanup.retireStalePatch(found.stalePatch) end
end

local cooked = require("ff.cooked")
local merge = require("ff.merge")
merge.afterReFusion = hasReFusion
local report = require("ff.report")
local packs = require("ff.packs")
local check = require("ff.check")
local inspect = require("ff.inspect")
local off = require("ff.off")

local function queuePacks()
    local running = {}
    for _, pack in ipairs(found.packs) do
        if not off.mods[pack.source] then running[#running + 1] = pack end
    end
    packs.queue(running)
end

--- Tables in the usual folder are always meant for merging. For the others it
--- takes more: one that was made for an older game is most likely a leftover, and
--- LessGore's would leave the game's own props without a mesh.
local function wantsMerging(job)
    local facts = inspect.tables[job.package]
    if not facts.isTable or off.mods[job.source] then return false end
    if not job.loose then return true end
    local why = facts.unknown and "the game has no such table"
        or facts.outdated and "it was made for an older version of the game"
        or job.path and not cooked.isFrom(job.path, job.size) and "another mod has the same file"
    if why then log.info("%s: %s is not merged, it is not in a _Content folder and %s", job.source, job.package, why) end
    return not why
end

--- Mods that would crash the game.
local function disabled()
    local entries = {}
    local function add(source, why) entries[#entries + 1] = { name = source, why = why } end
    for source, reason in pairs(off.mods) do add(source, reason.short) end
    for source, why in pairs(off.waiting) do
        if not off.mods[source] then add(source, why) end
    end
    for source, rows in pairs(merge.leftOut) do
        local names = {}
        for row in pairs(rows) do names[#names + 1] = row end
        table.sort(names)
        if not off.mods[source] then add(source, ("only %s is disabled, the rest works"):format(table.concat(names, ", "))) end
    end
    table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
    return entries
end

--- What the player gets to see on the main menu, one window after the other.
local function windows()
    local out = {}
    if reFusionIsBack then
        out[#out + 1] = {
            title = "ReFusion is back", subtitle = "(FusionFix 1.0.0 had switched it off)",
            entries = { { name = "Moddy-ReFusion", why = "ReFusion switches FusionFix off, so from the next start on only ReFusion runs. If you want to use FusionFix, disable or uninstall ReFusion in your mod manager." } },
        }
    end
    out[#out + 1] = { title = "These mods are deprecated", subtitle = "(disabled because they crash the game)", entries = disabled() }
    out[#out + 1] = { title = "These mods could not be read", subtitle = "(their files are damaged, install them again)", entries = found.unreadable }
    return out
end

local started = false

local function apply()
    if not started then
        started = true
        inspect.run(found, folder, VERSION)
        off.run(found, not hasReFusion)
        report.write(folder, report.lines(VERSION, found)) -- in case the game does not get any further
        for _, job in ipairs(found.deltas) do
            if wantsMerging(job) then merge.queueDelta(job) end
        end
        merge.apply()
        cooked.forget()
        local inputs = require("ff.inputs")
        inputs.apply(found.inputs)
        if inputs.hasAxes() then timer.every(3000, inputs.restoreAxes) end
        merge.loadPacks(queuePacks)
        check.run()
        report.write(folder, report.lines(VERSION, found))
        ModRef:SetSharedVariable("FusionFix", VERSION)
        require("ff.notice").show(windows())
        log.info("done, %d problem(s)", #merge.problems)
    else
        merge.apply()
    end
end

-- Runs when a map has loaded and before anything in it has started, the title
-- screen included. That is ahead of the menu drawing its prop icons and ahead
-- of a save putting its props back.
RegisterInitGameStatePreHook(function()
    local ok, err = pcall(apply)
    if not ok then log.warn("merge failed: %s", tostring(err)) end
end)

require("ff.console").register({
    folder = folder,
    report = function() return report.lines(VERSION, found) end,
    reload = function()
        found.packs = scan.run().packs
        merge.loadPacks(queuePacks)
        check.run()
        report.write(folder, report.lines(VERSION, found))
    end,
})
