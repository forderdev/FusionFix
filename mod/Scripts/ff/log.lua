-- Console output plus FusionFix.log next to the mod.
local M = { lines = {}, warnings = 0 }

local path

function M.open(folder)
    path = folder .. "\\FusionFix.log"
    local file = io.open(path, "wb")
    if file then file:close() else path = nil end
end

local function write(text)
    print("[FusionFix] " .. text .. "\n")
    M.lines[#M.lines + 1] = text
    if not path then return end
    local file = io.open(path, "ab")
    if file then
        file:write(os.date("%H:%M:%S  "), text, "\r\n")
        file:close()
    end
end

function M.info(fmt, ...)
    write(select("#", ...) > 0 and fmt:format(...) or fmt)
end

function M.warn(fmt, ...)
    M.warnings = M.warnings + 1
    write("WARNING  " .. (select("#", ...) > 0 and fmt:format(...) or fmt))
end

return M
