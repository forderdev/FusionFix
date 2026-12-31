-- Repeats something on the game thread.
--
-- There is one loop for everything. It starts while the mod loads and never
-- ends, on purpose: the loader keeps the loops of all mods in one list, and one
-- that starts another while the list is being gone through can end the game.
--
-- LoopAsync with ExecuteInGameThread inside does the same at first sight, but
-- it runs Lua on a second thread. When that meets other Lua code of the mod,
-- the loader's list of waiting functions can break, with the same result.
local log = require("ff.log")

local M = {}

local TICK = 100 -- milliseconds, nothing is repeated more often than that

local jobs = {}

--- Runs step() every so many milliseconds until it returns true.
function M.every(milliseconds, step)
    local wait = milliseconds / 1000
    jobs[#jobs + 1] = { wait = wait, due = os.clock() + wait, step = step }
end

--- Whether the job goes on.
local function run(job, now)
    if now < job.due then return true end
    job.due = now + job.wait
    local ok, result = pcall(job.step)
    if not ok then log.warn("stopped: %s", tostring(result)) end
    return ok and result ~= true
end

LoopInGameThreadWithDelay(TICK, function()
    if #jobs == 0 then return end
    -- A step may add jobs. They go into the new list.
    local now, list = os.clock(), jobs
    jobs = {}
    for _, job in ipairs(list) do
        if run(job, now) then jobs[#jobs + 1] = job end
    end
end)

return M
