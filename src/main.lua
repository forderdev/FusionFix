-- FusionFix 0.3.1 - compatibility layer for NynrahGhost-Fusion on VotV 0.9.x
--
-- Pure Lua. No compiled helper, no .NET Framework dependency, no code shared
-- with any other mod. Everything below runs inside UE4SS (Lua 5.1 / LuaJIT).
--
-- What it does, in order:
--   1. Resolves the *physical* shimloader mod/pak/cfg directories.
--   2. Locates its own package folder without guessing its Thunderstore name.
--   3. Locates Fusion.exe by searching, not by hard-coding "NynrahGhost-Fusion".
--   4. Reports what Fusion did on its previous run, naming the pak it was
--      reading when it threw.
--   5. Starts Fusion with correct, quoted, physical paths - but only when
--      Fusion's own launcher did not already do it correctly.
--   6. Fingerprints the pak/mod set and clears Fusion's LastWrite.bin cache
--      when that set changed, so a launch of ours rebuilds from scratch.
--   7. Finds mods that ship their own copy of a base datatable. Fusion cannot
--      merge those, and they claim the same asset as FusionPatch_P.pak, so one
--      of the two loses the pak mount and its props spawn as "error". Such
--      paks are parked (renamed, never deleted) and listed on the main menu by
--      Scripts/conflict_screen.lua.

local FUSIONFIX = {
    name = "FusionFix",
    version = "0.3.1",
}

local PREFIX = "[FusionFix] "

--------------------------------------------------------------------------------
-- small helpers
--------------------------------------------------------------------------------

local logSink = nil
local logPending = {}

-- Binary mode, otherwise the C runtime turns "\r\n" into "\r\r\n" on Windows.
local function logAppend(line)
    local file = io.open(logSink, "ab")
    if not file then
        return
    end
    file:write(line .. "\r\n")
    file:close()
end

local function log(message)
    message = tostring(message)
    print(PREFIX .. message)
    local line = os.date("[%Y-%m-%d %H:%M:%S] ") .. message
    if not logSink then
        logPending[#logPending + 1] = line
        return
    end
    for _, pending in ipairs(logPending) do
        logAppend(pending)
    end
    logPending = {}
    logAppend(line)
end

-- Windows path normalisation that does not destroy UNC prefixes.
local function normalize(path)
    path = tostring(path or "")
    path = string.gsub(path, "[\r\n]", "")
    path = string.gsub(path, "^%s+", "")
    path = string.gsub(path, "%s+$", "")
    if path == "" then
        return ""
    end
    path = string.gsub(path, "/", "\\")

    local uncPrefix = ""
    if string.sub(path, 1, 2) == "\\\\" then
        uncPrefix = "\\\\"
        path = string.sub(path, 3)
    end
    while string.find(path, "\\\\", 1, true) do
        path = string.gsub(path, "\\\\", "\\")
    end
    path = string.gsub(path, "\\+$", "")
    return uncPrefix .. path
end

local function fileExists(path)
    if path == nil or path == "" then
        return false
    end
    local file = io.open(path, "rb")
    if file then
        file:close()
        return true
    end
    return false
end

-- os.rename(p, p) succeeds for both files and directories that exist.
local function pathExists(path)
    if path == nil or path == "" then
        return false
    end
    if fileExists(path) then
        return true
    end
    local ok = os.rename(path, path)
    return ok == true
end

local function parentOf(path)
    if path == nil or path == "" then
        return nil
    end
    return string.match(normalize(path), "^(.*)\\[^\\]+$")
end

local function leafOf(path)
    if path == nil or path == "" then
        return nil
    end
    return string.match(normalize(path), "([^\\]+)$")
end

local function readAll(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local text = file:read("*all")
    file:close()
    return text
end

local function writeAll(path, text)
    local file = io.open(path, "wb")
    if not file then
        return false
    end
    file:write(text)
    file:close()
    return true
end

local function runCapture(command)
    local pipe = io.popen(command)
    if not pipe then
        return nil
    end
    local output = pipe:read("*all") or ""
    pipe:close()
    return output
end

local function splitLines(text)
    local lines = {}
    for line in string.gmatch(tostring(text or ""), "[^\r\n]+") do
        lines[#lines + 1] = line
    end
    return lines
end

--------------------------------------------------------------------------------
-- 1. locate ourselves
--------------------------------------------------------------------------------

-- Under shimloader the script path we see may be the virtualised
-- <Win64>\Mods\<Package>\Scripts\main.lua rather than the physical profile path.
-- Either way the *folder name* is correct, and that is all we need.
local function resolveSelf()
    local source = debug.getinfo(1, "S").source or ""
    if string.sub(source, 1, 1) == "@" then
        source = string.sub(source, 2)
    end
    source = normalize(source)

    local marker = "\\scripts\\main.lua"
    local index = string.find(string.lower(source), marker, 1, true)
    if not index then
        return nil, nil, source
    end
    local scriptRoot = string.sub(source, 1, index - 1)
    return scriptRoot, leafOf(scriptRoot), source
end

local selfRoot, selfPackageName, selfSource = resolveSelf()

--------------------------------------------------------------------------------
-- 2. resolve the physical shimloader paths
--------------------------------------------------------------------------------

-- The game process runs with its working directory set to Binaries\Win64, and a
-- child process started through io.popen inherits the *physical* directory even
-- when the in-process filesystem is virtualised.
local function physicalWorkingDirectory()
    local output = runCapture("cd")
    if not output then
        return ""
    end
    return normalize(output)
end

-- shimloader-log.txt contains both a JSON-ish args array
--   args: ["--mod-dir", "C:\\path", "--pak-dir", "C:\\path", ...]
-- and, on some builds, a plain command line
--   --mod-dir "C:\path"
-- Both are handled; the last occurrence wins because the log is appended to
-- across runs.
local function parseShimloaderLog(logText, argumentName)
    if logText == nil or logText == "" then
        return ""
    end

    local escaped = string.gsub(argumentName, "%-", "%%-")
    local value = ""

    for match in string.gmatch(logText, '"' .. escaped .. '"%s*,%s*"([^"]+)"') do
        value = match
    end
    if value ~= "" then
        return normalize(value)
    end

    for match in string.gmatch(logText, escaped .. '%s+"([^"]+)"') do
        value = match
    end
    if value ~= "" then
        return normalize(value)
    end

    return ""
end

local function resolveShimloaderPath(environmentName, argumentName, logText)
    local value = normalize(os.getenv(environmentName))
    if value ~= "" then
        return value, "environment"
    end
    value = parseShimloaderLog(logText, argumentName)
    if value ~= "" then
        return value, "shimloader-log.txt"
    end
    return "", "unresolved"
end

--------------------------------------------------------------------------------
-- 3. configuration
--------------------------------------------------------------------------------

local config = {
    enabled = true,
    -- auto   : start Fusion only when its own UE4SS launcher did not already do
    --          it correctly. Fusion ships Scripts\main.lua and starts itself on
    --          most setups; starting it a second time just races the first.
    -- always : start it regardless (old 0.2.0 behaviour).
    -- never  : never start it, only invalidate and report.
    launch = "auto",
    force_full_rebuild = false,
    launch_debounce_seconds = 15,
    fusion_dir = "",
    verbose = false,
    -- disable : park paks that fight Fusion over a base datatable, and say so
    --           on the main menu. Reversible; the pak is renamed, never deleted.
    -- notify  : report them and change nothing.
    -- ignore  : do not look.
    conflict_action = "disable",
    language = "en",
    -- Draw the notice once with placeholder names even when nothing is wrong,
    -- so the page itself can be checked without having to stage a real clash.
    preview_notice = false,
}

local function isTruthy(value)
    value = string.lower(tostring(value or ""))
    return value == "1" or value == "true" or value == "yes" or value == "on"
end

local function applyConfigLine(line)
    local key, value = string.match(line, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if not key then
        return
    end
    key = string.lower(key)
    if key == "enabled" then
        config.enabled = isTruthy(value)
    elseif key == "launch" then
        value = string.lower(value)
        if value == "auto" or value == "always" or value == "never" then
            config.launch = value
        end
    elseif key == "force_full_rebuild" then
        config.force_full_rebuild = isTruthy(value)
    elseif key == "launch_debounce_seconds" then
        config.launch_debounce_seconds = tonumber(value) or config.launch_debounce_seconds
    elseif key == "fusion_dir" then
        config.fusion_dir = normalize(value)
    elseif key == "verbose" then
        config.verbose = isTruthy(value)
    elseif key == "conflict_action" then
        value = string.lower(value)
        if value == "disable" or value == "notify" or value == "ignore" then
            config.conflict_action = value
        end
    elseif key == "preview_notice" then
        config.preview_notice = isTruthy(value)
    elseif key == "language" then
        value = string.lower(value)
        if value == "en" or value == "tr" then
            config.language = value
        end
    end
end

local function loadConfig(cfgDir)
    if cfgDir == "" then
        return
    end
    local text = readAll(cfgDir .. "\\FusionFix.cfg")
    if not text then
        return
    end
    for _, line in ipairs(splitLines(text)) do
        local first = string.sub(line, 1, 1)
        if first ~= "#" and first ~= ";" then
            applyConfigLine(line)
        end
    end
end

--------------------------------------------------------------------------------
-- 4. filesystem scan helper (one child process, not one per question)
--------------------------------------------------------------------------------

local SCAN_BATCH = table.concat({
    "@echo off",
    "setlocal EnableExtensions DisableDelayedExpansion",
    "echo #fusion-exe",
    -- A literal (wildcard-free) name in "for /r" is emitted for every directory
    -- whether or not it exists, so each hit has to be tested explicitly.
    'if exist "%~1" for /r "%~1" %%I in (Fusion.exe) do @if exist "%%~fI" echo %%~fI',
    "echo #paks",
    'if exist "%~2" for /r "%~2" %%I in (*.pak *.utoc *.ucas) do @echo %%~fI^|%%~zI',
    "echo #mods",
    'if exist "%~1" for /d %%I in ("%~1\\*") do @echo %%~nxI',
    "echo #end",
    "exit /b 0",
}, "\r\n") .. "\r\n"

-- The batch has to be written somewhere the *external* cmd.exe can also see.
-- Under shimloader a path we can write from inside the game is not necessarily
-- the same file cmd.exe opens, so each candidate is verified end to end: the
-- scan only counts if the batch runs and returns its terminator.
local function runScanIn(scratchDir, modDir, pakDir)
    local batchPath = scratchDir .. "\\FusionFix-scan.bat"
    if not writeAll(batchPath, SCAN_BATCH) then
        return nil, "could not write " .. batchPath
    end

    local command = 'cmd.exe /d /s /c ""' .. batchPath .. '" "' .. modDir .. '" "' .. pakDir .. '""'
    local output = runCapture(command)
    os.remove(batchPath)
    if not output or not string.find(output, "#end", 1, true) then
        return nil, "could not run " .. batchPath
    end

    local result = { fusionExe = {}, paks = {}, mods = {} }
    local section = nil
    for _, line in ipairs(splitLines(output)) do
        if line == "#fusion-exe" then
            section = "fusionExe"
        elseif line == "#paks" then
            section = "paks"
        elseif line == "#mods" then
            section = "mods"
        elseif line == "#end" then
            section = nil
        elseif section then
            -- Fusion's own output must never be part of the fingerprint: it
            -- changes every time Fusion rebuilds, which would make the next
            -- launch force another rebuild, and the game would restart on
            -- every single start.
            local isFusionOutput = section == "paks"
                and string.find(string.lower(line), "fusionpatch_p.pak", 1, true) ~= nil
            if not isFusionOutput then
                local bucket = result[section]
                bucket[#bucket + 1] = line
            end
        end
    end
    table.sort(result.paks)
    table.sort(result.mods)
    table.sort(result.fusionExe)
    return result
end

local function runScan(candidates, modDir, pakDir)
    local lastError = "no candidate directory"
    for _, scratchDir in ipairs(candidates) do
        if scratchDir ~= nil and scratchDir ~= "" then
            local result, reason = runScanIn(scratchDir, modDir, pakDir)
            if result then
                return result, scratchDir
            end
            lastError = reason
        end
    end
    return nil, lastError
end

--------------------------------------------------------------------------------
-- 5. Fusion discovery
--------------------------------------------------------------------------------

local function pickFusionRoot(scan, modDir)
    if config.fusion_dir ~= "" then
        if fileExists(config.fusion_dir .. "\\Fusion.exe") then
            return config.fusion_dir, "config"
        end
        log("fusion_dir from FusionFix.cfg has no Fusion.exe: " .. config.fusion_dir)
    end

    local preferred = modDir .. "\\NynrahGhost-Fusion"
    if fileExists(preferred .. "\\Fusion.exe") then
        return preferred, "default package name"
    end

    -- Any package that ships Fusion.exe, deterministic order, preferring names
    -- that contain "fusion" over anything else that happens to bundle the file.
    local best, bestScore = nil, -1
    for _, exePath in ipairs(scan.fusionExe) do
        local root = parentOf(exePath)
        if root then
            local score = 0
            if string.find(string.lower(leafOf(root) or ""), "fusion", 1, true) then
                score = 1
            end
            if score > bestScore then
                best, bestScore = root, score
            end
        end
    end
    if best then
        return best, "scan"
    end
    return nil, "not found"
end

--------------------------------------------------------------------------------
-- 6. input fingerprint / staleness forcing
--------------------------------------------------------------------------------

local function buildFingerprint(scan, fusionRoot)
    local parts = { "fusionfix=" .. FUSIONFIX.version, "fusion_root=" .. tostring(fusionRoot) }
    parts[#parts + 1] = "#paks"
    for _, entry in ipairs(scan.paks) do
        parts[#parts + 1] = entry
    end
    parts[#parts + 1] = "#mods"
    for _, entry in ipairs(scan.mods) do
        parts[#parts + 1] = entry
    end
    return table.concat(parts, "\n") .. "\n"
end

-- Fusion decides whether to rebuild FusionPatch_P.pak by comparing the recorded
-- timestamps in LastWrite.bin against its inputs. A pak that was added *after*
-- that file was written is not represented in it, so Fusion never notices the
-- new mod and its rows are missing from the merged datatable - the prop then
-- spawns as "error". Removing LastWrite.bin makes Fusion treat every input as
-- new and rebuild from scratch.
local function invalidateFusionCache(fusionRoot, pakDir)
    local removed = {}

    local lastWrite = fusionRoot .. "\\LastWrite.bin"
    if pathExists(lastWrite) then
        if os.remove(lastWrite) then
            removed[#removed + 1] = lastWrite
        else
            log("WARNING could not remove " .. lastWrite .. " (file locked?)")
        end
    end

    if config.force_full_rebuild and pakDir ~= "" then
        local patch = pakDir .. "\\" .. (leafOf(fusionRoot) or "NynrahGhost-Fusion") .. "\\FusionPatch_P.pak"
        if pathExists(patch) then
            if os.remove(patch) then
                removed[#removed + 1] = patch
            else
                log("WARNING could not remove " .. patch ..
                    " (it is probably mounted by the running game; removing LastWrite.bin is enough)")
            end
        end
    end

    return removed
end

--------------------------------------------------------------------------------
-- 7. previous-run report
--------------------------------------------------------------------------------

-- Fusion 0.8108.3 throws ArgumentOutOfRangeException inside FuseDatatables when
-- a mod row carries a different number of properties than the base row it is
-- merged into - typically a pak built for an older VotV. Fusion keeps going, so
-- the only symptom the player sees is that one mod's props are "error". Surface
-- the failing pak by name instead.
--
-- Also reports whether Fusion's own UE4SS launcher already ran against the pak
-- directory we resolved. Fusion ships Scripts\main.lua and starts itself, and
-- UE4SS loads mods in directory order, so on most profiles it has already gone
-- by before this script runs. When that happened correctly, starting a second
-- copy only races the one that is already working.
local function reportPreviousRun(fusionRoot, statePath, pakDir)
    local logText = readAll(fusionRoot .. "\\log.txt")
    if not logText then
        return false, "Fusion has no log.txt yet; assuming it did not start itself"
    end

    local selfStarted = pakDir ~= ""
        and string.find(string.lower(logText), string.lower(pakDir), 1, true) ~= nil
    local verdict = selfStarted
        and "Fusion's own launcher already scanned the profile pak directory"
        or "Fusion's log never mentions " .. pakDir

    local markerPath = statePath .. ".fusionlog"
    local offset = tonumber(readAll(markerPath) or "") or 0
    if offset > #logText then
        offset = 0
    end
    local delta = string.sub(logText, offset + 1)
    writeAll(markerPath, tostring(#logText))

    if delta == "" then
        return selfStarted, verdict
    end

    local problems = {}
    local lastPak = nil
    for _, line in ipairs(splitLines(delta)) do
        local pak = string.match(line, "([^\\/%s\"]+%.pak)")
        if pak then
            lastPak = pak
        end
        if string.find(line, "ArgumentOutOfRangeException", 1, true)
            or string.find(line, "[ERROR]", 1, true)
            or string.find(line, "Error catched!", 1, true)
            or string.find(line, "Unhandled exception", 1, true) then
            problems[#problems + 1] = { pak = lastPak, line = line }
        end
    end

    if #problems == 0 then
        if config.verbose then
            log("Previous Fusion run reported no errors.")
        end
        return selfStarted, verdict
    end

    log("Fusion reported " .. #problems .. " problem(s) on its previous run:")
    for index, problem in ipairs(problems) do
        if index > 8 then
            log("  ... " .. (#problems - 8) .. " more, see " .. fusionRoot .. "\\log.txt")
            break
        end
        local where = problem.pak and (" while handling " .. problem.pak) or ""
        log("  " .. problem.line .. where)
    end
    log("A row-count mismatch (ArgumentOutOfRangeException in FuseDatatables) means that pak")
    log("was built for a different VotV version. Its props stay 'error' until the mod author")
    log("rebuilds it - FusionFix cannot merge an incompatible datatable row.")
    return selfStarted, verdict
end

--------------------------------------------------------------------------------
-- 8. launch
--------------------------------------------------------------------------------

local function quote(value)
    return '"' .. tostring(value) .. '"'
end

-- Fusion must be started *detached*. io.popen's pipe write end is inherited by
-- whatever the shell spawns, so reading the pipe blocks until Fusion itself
-- exits, freezing the game thread for the whole rebuild-and-restart cycle.
-- The batch therefore redirects the child's handles to NUL and lets cmd exit
-- immediately, and the pipe is closed without ever being read.
local LAUNCH_BATCH = table.concat({
    "@echo off",
    "setlocal EnableExtensions DisableDelayedExpansion",
    'start "" /d "%~1" "%~2" "%~3" "%~4" "%~5" "%~6" >nul 2>&1',
    "exit /b 0",
}, "\r\n") .. "\r\n"

local function launchFusion(scratchDir, fusionRoot, win64, modDir, pakDir, cfgDir)
    local batchPath = scratchDir .. "\\FusionFix-launch.bat"
    if not writeAll(batchPath, LAUNCH_BATCH) then
        return false, "could not write " .. batchPath
    end

    local command = table.concat({
        'cmd.exe /d /s /c ""' .. batchPath .. '"',
        quote(fusionRoot),
        quote(fusionRoot .. "\\Fusion.exe"),
        quote(win64),
        quote(modDir),
        quote(pakDir),
        quote(cfgDir) .. '"',
    }, " ")

    if config.verbose then
        log("Launch command: " .. command)
    end

    local pipe = io.popen(command)
    if not pipe then
        os.remove(batchPath)
        return false, "io.popen returned nil"
    end
    pipe:close()
    os.remove(batchPath)
    return true
end

--------------------------------------------------------------------------------
-- 9. datatable conflict detection
--------------------------------------------------------------------------------

-- Fusion merges rows that a mod publishes as a delta table under
--   VotV/Content/Mods/<Mod>/_Content/main/datatables/_list_props
-- and writes the merged result to the base path
--   VotV/Content/main/datatables/list_props
-- inside FusionPatch_P.pak.
--
-- A mod that instead ships its own full copy of the *base* path is not merged
-- at all: Fusion has no delta to read, and the mod's copy and Fusion's patch
-- both claim the same asset. Only one of them wins the pak mount, so either
-- that mod's props are "error" or everybody else's are. This is invisible in
-- Fusion's log, which is why it gets diagnosed here.
--
-- Fusion ships repak.exe, so the pak indexes can be read without bundling a
-- tool of our own.
local DISABLED_SUFFIX = ".fusionfix-disabled"

local CONFLICT_BATCH = table.concat({
    "@echo off",
    "setlocal EnableExtensions DisableDelayedExpansion",
    'set "REPAK=%~1"',
    'if not exist "%REPAK%" goto :done',
    'if exist "%~2" for /r "%~2" %%I in (*.pak *' .. DISABLED_SUFFIX .. ') do @call :one "%%~fI"',
    'if exist "%~3" for /r "%~3" %%I in (*.pak) do @call :one "%%~fI"',
    ":done",
    "echo #end",
    "exit /b 0",
    "",
    ":one",
    "echo #pak %~1",
    '"%REPAK%" list "%~1" 2>nul | findstr /i /c:"main/datatables/list_"',
    "exit /b 0",
}, "\r\n") .. "\r\n"

-- Every pak that claims one of the base datatable assets, whether it is
-- currently active or already parked by us, plus Fusion's own output wherever
-- it was written. Keyed by pak, valued by the set of table names it provides,
-- so that a pak shipping both the .uasset and the .uexp of one table counts
-- once.
local function scanDatatableProviders(scratchDir, fusionRoot, pakDir, logicMods)
    local repak = fusionRoot .. "\\repak.exe"
    if not fileExists(repak) then
        return nil, "repak.exe is not in " .. fusionRoot .. "; conflict check skipped"
    end
    if pakDir == "" then
        return nil, "no pak directory; conflict check skipped"
    end

    local batchPath = scratchDir .. "\\FusionFix-conflicts.bat"
    if not writeAll(batchPath, CONFLICT_BATCH) then
        return nil, "could not write " .. batchPath
    end
    local output = runCapture(
        'cmd.exe /d /s /c ""' .. batchPath .. '" "' .. repak ..
        '" "' .. pakDir .. '" "' .. tostring(logicMods or "") .. '""')
    os.remove(batchPath)
    if not output or not string.find(output, "#end", 1, true) then
        return nil, "repak listing failed; conflict check skipped"
    end

    local providers, order = {}, {}
    local current = nil
    for _, line in ipairs(splitLines(output)) do
        local pak = string.match(line, "^#pak%s+(.+)$")
        if pak then
            current = normalize(pak)
            if not providers[current] then
                providers[current] = { pak = current, tables = {}, names = {} }
                order[#order + 1] = current
            end
        elseif line ~= "#end" and current then
            -- "VotV/Content/main/datatables/list_props.uexp" -> "list_props"
            local name = string.match(line, "(list_[%w_]+)%.u%w+%s*$")
            local entry = providers[current]
            if name and not entry.tables[name] then
                entry.tables[name] = true
                entry.names[#entry.names + 1] = name
            end
        end
    end

    local result = {}
    for _, pak in ipairs(order) do
        local entry = providers[pak]
        if #entry.names > 0 then
            table.sort(entry.names)
            local lower = string.lower(pak)
            entry.disabled = string.sub(lower, -#DISABLED_SUFFIX) == DISABLED_SUFFIX
            entry.isFusionOutput =
                string.find(lower, "fusionpatch_p.pak", 1, true) ~= nil
            -- Only the profile's own pak directory may ever be touched; the
            -- game folder is off limits.
            entry.owned = string.sub(lower, 1, #pakDir) == string.lower(pakDir)
            entry.label = leafOf(parentOf(pak) or "") or leafOf(pak) or pak
            result[#result + 1] = entry
        end
    end
    return result
end

-- A table is contested when two or more paks would provide it once everything
-- is active. Fusion's own patch is the one that carries every merged mod, so
-- the other claimants are the ones that have to give way.
local function resolveDatatableConflicts(providers)
    local claims = {}
    for _, entry in ipairs(providers) do
        for _, name in ipairs(entry.names) do
            claims[name] = (claims[name] or 0) + 1
        end
    end

    local offenders, contested = {}, {}
    for _, entry in ipairs(providers) do
        if not entry.isFusionOutput and entry.owned then
            local hit = nil
            for _, name in ipairs(entry.names) do
                if claims[name] and claims[name] >= 2 then
                    hit = hit or {}
                    hit[#hit + 1] = name
                    contested[name] = true
                end
            end
            if hit then
                entry.contestedTables = hit
                offenders[#offenders + 1] = entry
            end
        end
    end
    return offenders, contested, claims
end

-- Parking a pak is a rename, never a delete, and it is undone as soon as the
-- conflict goes away - the mod being fixed, or the other claimant leaving.
local function applyConflictAction(providers, offenders, action)
    local isOffender = {}
    for _, entry in ipairs(offenders) do
        isOffender[entry.pak] = true
    end

    local disabled, restored, failures = {}, {}, {}
    for _, entry in ipairs(providers) do
        if entry.owned then
            local wantDisabled = (action == "disable") and isOffender[entry.pak] or false
            if wantDisabled and not entry.disabled then
                local target = entry.pak .. DISABLED_SUFFIX
                if os.rename(entry.pak, target) then
                    entry.disabled = true
                    disabled[#disabled + 1] = entry
                else
                    failures[#failures + 1] = entry.pak
                end
            elseif not wantDisabled and entry.disabled then
                local target = string.sub(entry.pak, 1, #entry.pak - #DISABLED_SUFFIX)
                if os.rename(entry.pak, target) then
                    entry.disabled = false
                    restored[#restored + 1] = entry
                else
                    failures[#failures + 1] = entry.pak
                end
            end
        end
    end
    return disabled, restored, failures
end

--------------------------------------------------------------------------------
-- 9b. on-screen notice
--------------------------------------------------------------------------------

local NOTICE_TEXT = {
    en = {
        title = "THESE MODS WERE TURNED OFF BECAUSE THEY CONFLICT WITH FUSION",
        subtitle = "They replace a datatable Fusion also writes, so only one of them could load.",
        hint = "Ask the author to publish their rows as a Fusion _list delta table.",
        back = "BACK",
    },
    tr = {
        title = "BU MODLAR FUSION ILE CAKISTIGI ICIN KAPATILMISTIR",
        subtitle = "Fusion'in da yazdigi bir datatable'i degistiriyorlar; sadece biri yuklenebilir.",
        hint = "Mod sahibinden satirlarini Fusion _list delta olarak yayinlamasini iste.",
        back = "GERI",
    },
}

local function showConflictNotice(scriptDir, entries)
    if #entries == 0 then
        return "no disabled mods to announce"
    end

    local chunk, loadError = loadfile(scriptDir .. "\\conflict_screen.lua")
    if not chunk then
        return "conflict_screen.lua could not be loaded: " .. tostring(loadError)
    end
    local okLoad, screen = pcall(chunk)
    if not okLoad or type(screen) ~= "table" then
        return "conflict_screen.lua did not return a module: " .. tostring(screen)
    end

    local text = NOTICE_TEXT[config.language] or NOTICE_TEXT.en
    local okInstall, controller = pcall(screen.install, log, {
        title = text.title,
        subtitle = text.subtitle,
        hint = text.hint,
        back = text.back,
        entries = entries,
    })
    if not okInstall then
        return "conflict notice failed to install: " .. tostring(controller)
    end
    if controller == nil then
        return "conflict notice not shown (no UE4SS widget API on this run)"
    end
    return "conflict notice installed on the main menu"
end

local function handleDatatableConflicts(
    scratchDir, fusionRoot, packageRoot, pakDir, win64, notes)
    local statePath = packageRoot .. "\\FusionFix-disabled.txt"

    if config.conflict_action == "ignore" then
        log("conflict_action = ignore; datatable claims not inspected.")
        notes[#notes + 1] = "conflicts  : not inspected"
        return
    end

    local votv = parentOf(parentOf(win64))
    local logicMods = votv and (votv .. "\\Content\\Paks\\LogicMods") or ""

    local providers, scanError =
        scanDatatableProviders(scratchDir, fusionRoot, pakDir, logicMods)
    if providers == nil then
        log(scanError)
        notes[#notes + 1] = "conflicts  : " .. scanError
        return
    end

    notes[#notes + 1] = "datatables : " .. #providers .. " pak(s) claim a base table"
    for _, entry in ipairs(providers) do
        notes[#notes + 1] = " " .. entry.pak .. " -> " ..
            table.concat(entry.names, ", ") ..
            (entry.disabled and "   [currently off]" or "")
    end

    local offenders, contested = resolveDatatableConflicts(providers)
    local disabled, restored, failures =
        applyConflictAction(providers, offenders, config.conflict_action)

    for _, entry in ipairs(restored) do
        log("Re-enabled " .. entry.label .. "; it no longer contests a base datatable.")
        notes[#notes + 1] = "re-enabled : " .. entry.pak
    end
    for _, path in ipairs(failures) do
        log("WARNING could not rename " .. path .. " (file in use?)")
        notes[#notes + 1] = "rename fail: " .. path
    end

    if #offenders == 0 then
        log("No pak contests a base datatable with Fusion's patch.")
        if #providers == 0 then
            log("  (no pak in this profile claims one at all)")
        else
            for _, entry in ipairs(providers) do
                log("  " .. entry.label .. " claims " .. table.concat(entry.names, ", ") ..
                    " - nothing else does, so it is left alone.")
            end
        end
        notes[#notes + 1] = "conflicts  : none"
        writeAll(statePath, "")
        if config.preview_notice then
            log("preview_notice = 1; drawing the page with placeholder names.")
            log(showConflictNotice(selfRoot .. "\\Scripts",
                { "ExampleMod_A (preview)", "ExampleMod_B (preview)" }))
        end
        return
    end

    local names = {}
    local contestedList = {}
    for name in pairs(contested) do contestedList[#contestedList + 1] = name end
    table.sort(contestedList)

    log("PROBLEM " .. #offenders .. " pak(s) claim a base datatable that Fusion also writes:")
    notes[#notes + 1] = "conflicts  : " .. #offenders .. " pak(s) contest " ..
        table.concat(contestedList, ", ")
    for _, entry in ipairs(offenders) do
        names[#names + 1] = entry.label
        log("  " .. entry.label .. "  ->  " ..
            table.concat(entry.contestedTables, ", ") ..
            (entry.disabled and "   [turned off]" or ""))
        notes[#notes + 1] = " " .. entry.pak .. " -> " ..
            table.concat(entry.contestedTables, ", ")
    end
    log("Fusion writes the merged table to the same asset path, so only one of them is")
    log("mounted and the loser's props spawn as 'error'. Fusion merges rows published as")
    log("  VotV/Content/Mods/<Mod>/_Content/main/datatables/_list_props")
    log("A wholesale copy of the base table cannot be merged by anything outside Fusion.")

    if config.conflict_action ~= "disable" then
        log("conflict_action = notify; nothing was changed.")
        writeAll(statePath, "")
        return
    end

    for _, entry in ipairs(disabled) do
        log("Turned off " .. entry.label .. " (renamed, not deleted).")
        notes[#notes + 1] = "turned off : " .. entry.pak .. DISABLED_SUFFIX
    end

    writeAll(statePath, table.concat(names, "\r\n") .. "\r\n")
    log(showConflictNotice(selfRoot .. "\\Scripts", names))
end

--------------------------------------------------------------------------------
-- 10. diagnostic dump
--------------------------------------------------------------------------------

local REPORT_BATCH = table.concat({
    "@echo off",
    "setlocal EnableExtensions DisableDelayedExpansion",
    "echo [fusion folder] %~1",
    'if exist "%~1" (for %%I in ("%~1\\*") do @echo   %%~nxI ^| %%~zI bytes ^| %%~tI) else (echo   MISSING)',
    "echo [pak dir] %~2",
    'if exist "%~2" (for /r "%~2" %%I in (*.pak) do @echo   %%~fI ^| %%~zI bytes ^| %%~tI) else (echo   MISSING)',
    "echo [LogicMods] %~3",
    'if exist "%~3" (for /r "%~3" %%I in (*) do @echo   %%~fI ^| %%~zI bytes ^| %%~tI) else (echo   MISSING)',
    "echo [end]",
    "exit /b 0",
}, "\r\n") .. "\r\n"

-- One self-contained file to hand back when something is wrong, so the state of
-- Fusion's inputs and outputs does not have to be guessed from symptoms.
local function writeReport(scratchDir, fusionRoot, win64, modDir, pakDir, cfgDir, notes)
    local reportPath = scratchDir .. "\\FusionFix-report.txt"
    local lines = {
        "FusionFix " .. FUSIONFIX.version .. " report",
        "generated  : " .. os.date("%Y-%m-%d %H:%M:%S"),
        "script     : " .. tostring(selfSource),
        "win64      : " .. tostring(win64),
        "mod dir    : " .. tostring(modDir),
        "pak dir    : " .. tostring(pakDir),
        "cfg dir    : " .. tostring(cfgDir),
        "fusion root: " .. tostring(fusionRoot),
        "launch mode: " .. config.launch,
        "",
    }
    for _, note in ipairs(notes or {}) do
        lines[#lines + 1] = note
    end
    lines[#lines + 1] = ""

    -- Fusion records the timestamps it believes it already merged here. Its own
    -- log prints "Is equal: False" for identical timestamps, so the raw content
    -- is worth having verbatim.
    local lastWrite = readAll(fusionRoot .. "\\LastWrite.bin")
    lines[#lines + 1] = "[LastWrite.bin]"
    if lastWrite then
        lines[#lines + 1] = "  " .. #lastWrite .. " bytes"
        for _, line in ipairs(splitLines(lastWrite)) do
            lines[#lines + 1] = "  " .. line
        end
    else
        lines[#lines + 1] = "  MISSING"
    end
    lines[#lines + 1] = ""

    local votv = parentOf(parentOf(win64))
    local logicMods = votv and (votv .. "\\Content\\Paks\\LogicMods") or ""

    local batchPath = scratchDir .. "\\FusionFix-report.bat"
    if writeAll(batchPath, REPORT_BATCH) then
        local output = runCapture(
            'cmd.exe /d /s /c ""' .. batchPath .. '" "' .. fusionRoot ..
            '" "' .. pakDir .. '" "' .. logicMods .. '""')
        os.remove(batchPath)
        for _, line in ipairs(splitLines(output or "")) do
            lines[#lines + 1] = line
        end
    end

    lines[#lines + 1] = ""
    lines[#lines + 1] = "[Fusion log.txt tail]"
    local fusionLog = readAll(fusionRoot .. "\\log.txt")
    if fusionLog then
        local tail = splitLines(fusionLog)
        local first = math.max(1, #tail - 60)
        for index = first, #tail do
            lines[#lines + 1] = "  " .. tail[index]
        end
    else
        lines[#lines + 1] = "  MISSING"
    end

    writeAll(reportPath, table.concat(lines, "\r\n") .. "\r\n")
    return reportPath
end

--------------------------------------------------------------------------------
-- main
--------------------------------------------------------------------------------

local function main()
    log(FUSIONFIX.name .. " " .. FUSIONFIX.version .. " starting")

    if not selfRoot then
        log("ERROR could not determine the package folder from: " .. tostring(selfSource))
        return
    end

    local win64 = physicalWorkingDirectory()
    local shimLog = ""
    if win64 ~= "" then
        shimLog = readAll(win64 .. "\\shimloader-log.txt") or ""
    end

    local modDir, modSource = resolveShimloaderPath("SHIMLOADER_MOD_DIR", "--mod-dir", shimLog)
    local pakDir, pakSource = resolveShimloaderPath("SHIMLOADER_PAK_DIR", "--pak-dir", shimLog)
    local cfgDir, cfgSource = resolveShimloaderPath("SHIMLOADER_CFG_DIR", "--cfg-dir", shimLog)
    local overlayDir = normalize(os.getenv("SHIMLOADER_OVERLAY_DIR"))

    -- Direct (non-profile) UE4SS install: derive everything from our own path.
    if modDir == "" and selfRoot ~= "" then
        local candidate = parentOf(selfRoot)
        if candidate and string.lower(leafOf(candidate) or "") == "mods" then
            modDir = candidate
            modSource = "own script path"
            local derivedWin64 = parentOf(modDir)
            if win64 == "" then
                win64 = derivedWin64 or ""
            end
            local binaries = parentOf(derivedWin64)
            local votv = parentOf(binaries)
            if votv then
                if pakDir == "" then
                    pakDir = votv .. "\\Content\\Paks\\LogicMods"
                    pakSource = "derived"
                end
                if cfgDir == "" then
                    cfgDir = votv .. "\\Config"
                    cfgSource = "derived"
                end
            end
        end
    end

    -- Our own physical package root: the profile mod dir plus our folder name.
    local packageRoot = selfRoot
    if modDir ~= "" and selfPackageName then
        local candidate = modDir .. "\\" .. selfPackageName
        if pathExists(candidate) then
            packageRoot = candidate
        end
    end
    logSink = packageRoot .. "\\FusionFix.log"

    loadConfig(cfgDir)

    log("package root : " .. tostring(packageRoot))
    log("win64        : " .. tostring(win64))
    log("mod dir      : " .. tostring(modDir) .. "  (" .. modSource .. ")")
    log("pak dir      : " .. tostring(pakDir) .. "  (" .. pakSource .. ")")
    log("cfg dir      : " .. tostring(cfgDir) .. "  (" .. cfgSource .. ")")

    if not config.enabled then
        log("Disabled by FusionFix.cfg; nothing to do.")
        return
    end

    if modDir == "" then
        log("ERROR the physical shimloader mod directory could not be resolved.")
        log("      SHIMLOADER_MOD_DIR was empty and shimloader-log.txt did not contain --mod-dir.")
        log("      On Linux/Proton make sure the DLL override is dwmapi, not winhttp:")
        log('        WINEDLLOVERRIDES="dwmapi=n,b" %command% --mod-dir ...')
        return
    end
    if pakDir == "" then
        log("WARNING the pak directory could not be resolved; Fusion will be started without a rebuild check.")
    end

    if overlayDir ~= "" then
        log("NOTE this profile uses --overlay-dir (" .. overlayDir .. ").")
        log("     Fusion 0.8108.3 drops --overlay-dir when it restarts the game after a rebuild,")
        log("     so overlay-routed mods disappear on that restart. Route them through mod/ instead.")
    end

    local scratchCandidates = {}
    local function addCandidate(path)
        if path ~= nil and path ~= "" then
            scratchCandidates[#scratchCandidates + 1] = path
        end
    end
    if selfPackageName then
        addCandidate(modDir .. "\\" .. selfPackageName)
    end
    addCandidate(packageRoot)
    addCandidate(cfgDir)
    addCandidate(win64)
    addCandidate(selfRoot)

    local scan, scratchDir = runScan(scratchCandidates, modDir, pakDir)
    if not scan then
        log("ERROR filesystem scan failed: " .. tostring(scratchDir))
        return
    end

    -- Keep the log and the state files next to whichever directory the external
    -- shell could actually reach.
    if scratchDir ~= packageRoot then
        packageRoot = scratchDir
        logSink = packageRoot .. "\\FusionFix.log"
        log("state directory: " .. packageRoot)
    end

    if #scan.mods == 0 and #scan.fusionExe == 0 then
        log("ERROR " .. modDir .. " contains no mods.")
        log("      The path resolved but is empty or does not exist, so shimloader is not")
        log("      loading anything from it. On Linux/Proton check that every argument")
        log("      points at your own profile and that the DLL override is dwmapi:")
        log('        WINEDLLOVERRIDES="dwmapi=n,b" %command% --mod-dir ...')
        return
    end

    local fusionRoot, fusionSource = pickFusionRoot(scan, modDir)
    if not fusionRoot then
        log("ERROR Fusion.exe was not found under " .. modDir)
        log("      Install NynrahGhost-Fusion, or set fusion_dir= in " .. cfgDir .. "\\FusionFix.cfg")
        log("      Without Fusion there is nothing to launch and nothing to conflict with,")
        log("      and the datatable check cannot run either: it reads pak indexes with the")
        log("      repak.exe that ships inside the Fusion package.")
        -- Still leave a report behind, otherwise this bail is the whole story
        -- the user gets and there is nothing to diagnose from.
        log("Wrote " .. writeReport(
            scratchDir, modDir .. "\\NynrahGhost-Fusion", win64, modDir, pakDir, cfgDir,
            { "verdict    : Fusion is not installed in this profile" }))
        return
    end
    log("fusion root  : " .. fusionRoot .. "  (" .. fusionSource .. ")")

    local statePath = packageRoot .. "\\FusionFix-inputs.txt"
    local fusionSelfStarted, fusionVerdict = reportPreviousRun(fusionRoot, statePath, pakDir)
    log(fusionVerdict)

    local shouldLaunch
    if config.launch == "never" then
        shouldLaunch = false
        log("launch = never; not starting Fusion.")
    elseif config.launch == "always" then
        shouldLaunch = true
    else
        shouldLaunch = not fusionSelfStarted
        if not shouldLaunch then
            log("Fusion starts itself correctly here; not starting a competing copy.")
        end
    end

    local notes = { "verdict    : " .. fusionVerdict }

    local fingerprint = buildFingerprint(scan, fusionRoot)
    local previous = readAll(statePath)
    local changed = (previous ~= fingerprint)

    -- Invalidating Fusion's cache only means anything if a Fusion run follows
    -- it. Fusion's own launcher has already gone by at this point, so without a
    -- launch of our own the deletion would never be read by anybody.
    if changed and shouldLaunch then
        if previous == nil then
            log("First run for this profile; forcing a Fusion datatable rebuild.")
        else
            log("Mod/pak set changed since the last launch; forcing a Fusion datatable rebuild.")
        end
        for _, path in ipairs(invalidateFusionCache(fusionRoot, pakDir)) do
            log("  invalidated " .. path)
            notes[#notes + 1] = "invalidated: " .. path
        end
        writeAll(statePath, fingerprint)
    elseif changed then
        log("Mod/pak set changed, but Fusion runs its own rebuild on this profile.")
        writeAll(statePath, fingerprint)
    else
        log("Mod/pak set unchanged.")
    end

    if shouldLaunch then
        -- Debounce so a Fusion-initiated game restart does not immediately ask
        -- for another Fusion run.
        local lockPath = packageRoot .. "\\FusionFix-launch.lock"
        local lastLaunch = tonumber(readAll(lockPath) or "") or 0
        local elapsed = os.time() - lastLaunch
        if lastLaunch > 0 and elapsed >= 0 and elapsed < config.launch_debounce_seconds then
            log("Fusion was already started " .. elapsed .. "s ago; skipping this launch.")
            notes[#notes + 1] = "action     : skipped, debounced"
        else
            writeAll(lockPath, tostring(os.time()))
            local ok, reason = launchFusion(scratchDir, fusionRoot, win64, modDir, pakDir, cfgDir)
            if ok then
                log("Fusion started with the physical profile paths.")
                notes[#notes + 1] = "action     : started Fusion"
            else
                log("ERROR could not start Fusion: " .. tostring(reason))
                notes[#notes + 1] = "action     : FAILED to start Fusion - " .. tostring(reason)
            end
        end
    else
        notes[#notes + 1] = "action     : did not start Fusion"
    end

    handleDatatableConflicts(scratchDir, fusionRoot, packageRoot, pakDir, win64, notes)

    log("Wrote " .. writeReport(scratchDir, fusionRoot, win64, modDir, pakDir, cfgDir, notes))
end

local ok, err = pcall(main)
if not ok then
    log("unhandled error: " .. tostring(err))
end
