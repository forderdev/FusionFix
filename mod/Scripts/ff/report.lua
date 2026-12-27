-- FusionFix-report.txt: one file that answers "why is my prop missing".
local merge = require("ff.merge")
local off = require("ff.off")
local log = require("ff.log")

local M = {}

function M.lines(version, found)
    local out = { "FusionFix " .. version, "" }
    local function add(fmt, ...) out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt end

    add("%d pak(s) read, %d table(s) and %d data file(s) from mods", found.paks, #found.deltas, #found.packs)
    add("")
    for _, entry in ipairs(merge.order) do
        add("%s: %d added, %d changed, %d removed", entry.name, entry.added, entry.patched, entry.removed)
        local bySource, sources = {}, {}
        for row, source in pairs(entry.owners) do
            if not bySource[source] then
                bySource[source] = {}
                sources[#sources + 1] = source
            end
            table.insert(bySource[source], row)
        end
        table.sort(sources)
        for _, source in ipairs(sources) do
            table.sort(bySource[source])
            add("    %s: %s", source, table.concat(bySource[source], ", "))
        end
    end
    if #merge.order == 0 then add("No installed mod adds anything to the game's tables.") end

    local replaced = {}
    for name, sources in pairs(found.replaced) do
        replaced[#replaced + 1] = ("    %s: %s%s"):format(name, table.concat(sources, ", "),
            #sources > 1 and "   (only one of these can be active)" or "")
    end
    if #replaced > 0 then
        table.sort(replaced)
        add("")
        add("Mods that replace a whole table with their own copy:")
        for _, line in ipairs(replaced) do add(line) end
    end

    if off.count > 0 then
        local lines = {}
        for source, why in pairs(off.mods) do lines[#lines + 1] = ("    %s: %s"):format(source, why.long) end
        table.sort(lines)
        add("")
        add("Switched off, because they would crash the game: %d", off.count)
        for _, line in ipairs(lines) do add("%s", line) end
    end

    add("")
    add("Problems: %d", #merge.problems)
    for _, problem in ipairs(merge.problems) do add("    " .. problem) end
    return out
end

function M.write(folder, lines)
    local file = io.open(folder .. "\\FusionFix-report.txt", "wb")
    if not file then
        log.warn("could not write the report")
        return
    end
    file:write(table.concat(lines, "\r\n"), "\r\n")
    file:close()
end

return M
