-- Repeats something on the game thread.
--
-- LoopAsync with ExecuteInGameThread inside does the same at first sight, but
-- it runs Lua on a second thread. When that meets other Lua code of the mod,
-- the loader's list of waiting functions can break, which ends the game.
local log = require("ff.log")

local M = {}

--- Runs step() every so many milliseconds until it returns true.
function M.every(milliseconds, step)
    local handle
    handle = LoopInGameThreadWithDelay(milliseconds, function()
        local ok, result = pcall(step)
        if not ok then log.warn("stopped: %s", tostring(result)) end
        if not ok or result == true then CancelDelayedAction(handle) end
    end)
end

return M
