-- The second way into FusionFix, for when ReFusion is installed as well.
--
-- ReFusion hides FusionFix's folder from UE4SS, so its main.lua never starts.
-- The blueprint loader that comes with UE4SS runs the config.lua of every
-- folder in here, and this one starts FusionFix then. FusionFix switches
-- ReFusion off, so this is only needed once. Without ReFusion it does nothing.
local HERE = "..\\..\\Content\\Paks\\LogicMods\\forder-FusionFix"

local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
end

local function start()
    -- The whole path, because shimloader overlooks a plain "Mods\\...".
    local game = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("/", "\\"):match("^(.*)\\Content\\Paks\\")
    local mods = game .. "\\Binaries\\Win64\\Mods"
    if exists(mods .. "\\forder-FusionFix\\Scripts\\main.lua") or not exists(mods .. "\\Moddy-ReFusion\\manifest.json") then return end
    -- The game cannot open the hidden folder, but cmd.exe can.
    local from, to = "%SHIMLOADER_MOD_DIR%\\forder-FusionFix\\Scripts\\", "%SHIMLOADER_PAK_DIR%\\forder-FusionFix\\Scripts\\"
    local pipe = io.popen(('(mkdir "%sff" & copy /y "%s*.lua" "%s" & copy /y "%sff\\*.lua" "%sff") 2>&1'):format(to, from, to, from, to))
    if pipe then
        pipe:read("a")
        pipe:close()
    end
    if not exists(HERE .. "\\Scripts\\main.lua") then return end -- switched off in the mod manager
    FusionFixMods = mods
    package.path = HERE .. "\\Scripts\\?.lua;" .. package.path
    dofile(HERE .. "\\Scripts\\main.lua")
end

-- An error in here would stop the loader, and with it every other mod.
local ok, err = pcall(start)
if not ok then print("[FusionFix] could not start next to ReFusion: " .. tostring(err) .. "\n") end
