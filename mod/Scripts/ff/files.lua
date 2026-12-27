-- Opens the mods' files for reading, whatever they are called.
--
-- Lua cannot open a file with, say, Cyrillic letters in its name. A second name
-- for it, a hard link, solves that. It takes no space and is gone right after.
local shell = require("ff.shell")

local M = {
    PAKS = "..\\..\\Content\\Paks\\LogicMods\\",
    CFG = "..\\..\\Config\\",
}

local REAL = { [M.PAKS] = "%SHIMLOADER_PAK_DIR%\\", [M.CFG] = "%SHIMLOADER_CFG_DIR%\\" }

local links = 0

--- root is M.PAKS or M.CFG.
function M.open(root, relative)
    local file = io.open(root .. relative, "rb")
    if file or not relative:find("[\x80-\xff]") then return file end
    -- cmd.exe would not get these letters right either, but "?" stands for any.
    local pattern = relative:gsub(utf8.charpattern, function(letter)
        return #letter == 1 and letter or #letter == 4 and "??" or "?"
    end)
    links = links + 1
    local link = ("fusionfix-%d.tmp"):format(links)
    local real = REAL[root] .. link
    shell(('for %%i in ("%s%s") do (del /q "%s" & mklink /h "%s" "%%~fi")'):format(REAL[root], pattern, real, real))
    return io.open(root .. link, "rb")
end

--- Removes the second names again.
function M.cleanUp()
    if links == 0 then return end
    links = 0
    shell(('del /q "%sfusionfix-*.tmp" "%sfusionfix-*.tmp"'):format(REAL[M.PAKS], REAL[M.CFG]))
end

return M
