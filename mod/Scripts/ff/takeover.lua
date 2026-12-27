-- Stands in for the original Fusion and for ReFusion when they are installed too.
--
-- Mods still list NynrahGhost-Fusion as a dependency, so mod managers keep
-- installing it. Left on, it would build its pak and restart the game. UE4SS
-- starts mods in folder order and forder-FusionFix comes first, so switching
-- it off here takes effect in this same session.
--
-- ReFusion is a DLL that the game loads instead of UE4SS's own. It has done its
-- merging by the time any script runs, so switching it off counts from the next
-- start on. Until then its rows are in the tables and FusionFix adds the rest.
--
-- Files are renamed through cmd.exe, which only happens when there is something
-- to clean up, and that is once.
local files = require("ff.files")
local log = require("ff.log")
local shell = require("ff.shell")

local M = {}

local OLD = "NynrahGhost-Fusion"
local REFUSION = "Moddy-ReFusion"
local OFF = ".off-by-FusionFix"

local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
end

--- Before anything else: keep the original from starting.
function M.disableOriginal(modsFolder)
    local flag = modsFolder .. "\\" .. OLD .. "\\enabled.txt"
    if not exists(flag) then return end
    local real = "%SHIMLOADER_MOD_DIR%\\" .. OLD .. "\\enabled.txt"
    shell(('move /y "%s" "%s%s"'):format(real, real, OFF))
    if exists(flag) then
        log.warn("could not switch off the original Fusion. Disable %s in your mod manager.", OLD)
    else
        log.info("switched off the original Fusion, FusionFix does its job now")
    end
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

--- The game has its files open, so they can only be renamed once it has closed:
--- a minimised window tries every five seconds and closes itself when none is
--- left, be it renamed or uninstalled.
local function renameWhenClosed(paths)
    local moves, left = {}, {}
    for i, real in ipairs(paths) do
        moves[i] = ('(if exist "%s" move /y "%s" "%s%s" >nul 2>nul)'):format(real, real, real, OFF)
        left[i] = ('if not exist "%s"'):format(real)
    end
    local wait = ("for /l %%i in (1,1,8640) do @(%s & (%s exit) & ping -n 6 127.0.0.1 >nul)"):format(
        table.concat(moves, " & "), table.concat(left, " "))
    local pipe = io.popen('start "FusionFix: waiting for the game to close" /min cmd /d /c "' .. wait .. '"')
    if pipe then pipe:close() end
    return pipe ~= nil
end

function M.setAsideWhenClosed(paks)
    local paths = {}
    for i, relative in ipairs(paks) do paths[i] = "%SHIMLOADER_PAK_DIR%\\" .. relative end
    if renameWhenClosed(paths) then
        log.info("%s: switched off as soon as the game closes", table.concat(paks, ", "))
    end
end

--- Two mods that merge the same tables get in each other's way, and ReFusion
--- keeps UE4SS from seeing FusionFix at all. Its DLL and that marker get another
--- name, everything else stays. Installing ReFusion again brings both back.
--- True when it was on until now.
function M.replaceReFusion(modsFolder)
    local seen = modsFolder .. "\\..\\ue4ss.dll" -- ReFusion's, as far as the game can tell
    if not exists(modsFolder .. "\\" .. REFUSION .. "\\manifest.json") then return false end
    -- Off already, unless it hid FusionFix just now: then it was installed again.
    if exists(seen .. OFF) and not FusionFixMods then return false end
    local package = "%SHIMLOADER_OVERLAY_DIR%\\" .. REFUSION
    local dll, marker = package .. "\\ue4ss.dll", package .. "\\Mods\\forder-FusionFix\\.shim-removed"
    -- The game loads UE4SS's own DLL again after this. If that is not there it
    -- would not start any more, so look first; cmd.exe sees the real folder.
    local said = shell(('if exist ue4ss.dll (move /y "%s" "%s%s" & move /y "%s" "%s%s") else echo no UE4SS'):format(
        dll, dll, OFF, marker, marker, OFF))
    if said:find("no UE4SS") or exists(seen) and not renameWhenClosed({ dll }) then
        log.warn("could not switch off ReFusion. Disable %s in your mod manager.", REFUSION)
        return false
    end
    log.info("switched off ReFusion, FusionFix does its job from now on")
    return true
end

--- The pak that Fusion and ReFusion build holds full copies of the game's tables as
--- they were that day.
function M.retireStalePatch(relative)
    log.warn("%s is left over from Fusion or ReFusion and holds outdated copies of the game's tables", relative)
    M.setAsideWhenClosed({ relative })
end

return M
