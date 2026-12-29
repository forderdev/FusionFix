-- Cleans up what Fusion, ReFusion and older versions of FusionFix leave behind.
--
-- The original Fusion is left alone. overlay/Mods/NynrahGhost-Fusion has a marker
-- in it that makes shimloader hide Fusion, and without FusionFix it is back.
--
-- ReFusion merges before the game starts and FusionFix after that, so the two can
-- run together. What ReFusion made or set aside is its own then, and no pak that
-- it reads is renamed. ReFusion 1.0.1 has such a marker for FusionFix, and as long
-- as it does, FusionFix is not started next to it.
--
-- Files are renamed through cmd.exe, which only happens when there is something
-- to clean up, and that is once.
local files = require("ff.files")
local log = require("ff.log")
local shell = require("ff.shell")

local M = {}

local REFUSION = "Moddy-ReFusion"
local OFF = ".off-by-FusionFix"

local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
end

function M.hasReFusion(modsFolder)
    return exists(modsFolder .. "\\" .. REFUSION .. "\\manifest.json")
end

local function restore(path)
    return ('(if exist "%s%s" if not exist "%s" move "%s%s" "%s")'):format(path, OFF, path, path, OFF, path)
end

--- FusionFix 1.0.0 switched Fusion and ReFusion off by renaming their files. They
--- get their names back. True when ReFusion is back from the next start on.
function M.undoRenames(folder, modsFolder, version)
    -- Fusion is hidden from the game, so whether there is something to undo cannot
    -- be seen from here. It is enough to look once, on the first start.
    local file = io.open(folder .. "\\checked-mods.json", "rb")
    local known = file and file:read("a"):find('"' .. version .. "|", 1, true)
    if file then file:close() end
    if not known then shell(restore("%SHIMLOADER_MOD_DIR%\\NynrahGhost-Fusion\\enabled.txt")) end

    if not M.hasReFusion(modsFolder) or not exists(modsFolder .. "\\..\\ue4ss.dll" .. OFF) then return false end
    local package = "%SHIMLOADER_OVERLAY_DIR%\\" .. REFUSION
    local dll, marker = package .. "\\ue4ss.dll", package .. "\\Mods\\forder-FusionFix\\.shim-removed"
    local said = shell(('%s & if exist "%s" (%s & echo it is back)'):format(restore(dll), dll, restore(marker)))
    if not said:find("it is back") then
        log.warn("could not switch ReFusion on again. Install %s again in your mod manager.", REFUSION)
        return false
    end
    log.info("ReFusion was switched off by FusionFix 1.0.0, it is back from the next start on")
    return true
end

--- Older FusionFix versions set conflicting paks aside, and ReFusion every pak
--- with many of the game's own tables in it. FusionFix gets along with both, so
--- they go back; the game sees them on the next launch.
function M.restoreParked(parked)
    for _, relative in ipairs(parked) do
        local original = relative:gsub("%.[Ff]usion[Ff]ix%-[Dd]isabled$", ""):gsub("%.disabled%-by%-refusion$", "")
        -- When the mod was updated since, its new pak is in place already.
        if not exists(files.PAKS .. original) then
            shell(('move "%%SHIMLOADER_PAK_DIR%%\\%s" "%%SHIMLOADER_PAK_DIR%%\\%s"'):format(relative, original))
            log.info("%s was set aside by an older FusionFix or by ReFusion, it is back from the next launch on", original)
        end
    end
end

--- Paks put aside for a clash with another mod go back once that mod is gone.
function M.restoreFreed(paks)
    for _, relative in ipairs(paks) do
        local original = relative:sub(1, -#OFF - 1)
        if not exists(files.PAKS .. original) then
            shell(('move "%%SHIMLOADER_PAK_DIR%%\\%s" "%%SHIMLOADER_PAK_DIR%%\\%s"'):format(relative, original))
            log.info("%s does not clash with another mod any more, it is back from the next launch on", original)
        end
    end
end

--- The game has its paks open, so they can only be renamed once it has closed:
--- a minimised window tries every five seconds and closes itself when none is
--- left, be it renamed or uninstalled.
function M.setAsideWhenClosed(paks)
    local moves, left = {}, {}
    for i, relative in ipairs(paks) do
        local real = "%SHIMLOADER_PAK_DIR%\\" .. relative
        moves[i] = ('(if exist "%s" move /y "%s" "%s%s" >nul 2>nul)'):format(real, real, real, OFF)
        left[i] = ('if not exist "%s"'):format(real)
    end
    local wait = ("for /l %%i in (1,1,8640) do @(%s & (%s exit) & ping -n 6 127.0.0.1 >nul)"):format(
        table.concat(moves, " & "), table.concat(left, " "))
    local pipe = io.popen('start "FusionFix: waiting for the game to close" /min cmd /d /c "' .. wait .. '"')
    if not pipe then return end
    pipe:close()
    log.info("%s: switched off as soon as the game closes", table.concat(paks, ", "))
end

--- The pak that Fusion and ReFusion build holds full copies of the game's tables as
--- they were that day. Both build it again when it is missing.
function M.retireStalePatch(relative)
    log.warn("%s is left over from Fusion or ReFusion and holds outdated copies of the game's tables", relative)
    M.setAsideWhenClosed({ relative })
end

return M
