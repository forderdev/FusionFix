-- The "fusion" console command, mostly for people making mods.
local UEHelpers = require("UEHelpers")
local engine = require("ff.engine")
local json = require("ff.json")
local merge = require("ff.merge")

local M = {}

local HELP = {
    "fusion status                    what was merged, and every problem",
    "fusion reload                    read the .fusion.json and .fusion.lua files again",
    "fusion find <text>               search row names and display names in list_props",
    "fusion columns <table>           column names and types",
    "fusion dump <table> [row]        write rows as JSON, ready to paste into a .fusion.json",
    "fusion spawn <prop> [amount]     put a prop in front of you",
}

local function open(name)
    return engine.load(engine.objectPath(name)) or error("the game has no table " .. name, 0)
end

local function rowToJson(base, row)
    local out = json.object()
    for _, column in ipairs(engine.columns(base).order) do
        local value = engine.read(row, column)
        if value ~= nil then out[column.short] = value end
    end
    return out
end

local commands = {}

function commands.status(say, _, context)
    for _, line in ipairs(context.report()) do say(line) end
end

function commands.reload(say, _, context)
    context.reload()
    for _, problem in ipairs(merge.problems) do say(problem) end
    say(("data files read again, %d problem(s)"):format(#merge.problems))
end

function commands.find(say, args)
    local wanted = (args[1] or error("fusion find <text>", 0)):lower()
    local base = open("list_props")
    local display, hits = engine.column(base, "displayName"), 0
    for _, name in ipairs(engine.rowNames(base)) do
        local label = engine.read(base:FindRow(name), display) or ""
        if name:lower():find(wanted, 1, true) or label:lower():find(wanted, 1, true) then
            hits = hits + 1
            if hits <= 40 then say(("%-28s %s"):format(name, label)) end
        end
    end
    say(hits .. " found" .. (hits > 40 and ", first 40 shown" or ""))
end

function commands.columns(say, args)
    for _, column in ipairs(engine.columns(open(args[1] or error("fusion columns <table>", 0))).order) do
        say(("%-28s %s%s"):format(column.short, column.type, column.inner and " of " .. column.inner or ""))
    end
end

function commands.dump(say, args, context)
    local tableName = args[1] or error("fusion dump <table> [row]", 0)
    local base = open(tableName)
    local rows = json.object()
    if args[2] then
        local row = base:FindRow(args[2])
        if row == nil then error(tableName .. " has no row " .. args[2], 0) end
        rows[args[2]] = rowToJson(base, row)
    else
        for _, name in ipairs(engine.rowNames(base)) do rows[name] = rowToJson(base, base:FindRow(name)) end
    end
    local tables, root = json.object(), json.object()
    tables[tableName] = rows
    root.add = tables
    local text = json.encode(root)
    if args[2] then for line in text:gmatch("[^\n]+") do say(line) end end

    local fileName = "dump-" .. tableName:gsub("[^%w_]", "_") .. (args[2] and "-" .. args[2] or "") .. ".json"
    local file = io.open(context.folder .. "\\" .. fileName, "wb")
    if not file then error("could not write " .. fileName, 0) end
    file:write(text, "\n")
    file:close()
    say("written to " .. fileName .. " in the FusionFix mod folder")
end

function commands.spawn(say, args)
    local prop = args[1] or error("fusion spawn <prop> [amount]", 0)
    if open("list_props"):FindRow(prop) == nil then error("there is no prop " .. prop .. ", try: fusion find " .. prop, 0) end
    local mode, player = UEHelpers.GetGameModeBase(), UEHelpers.GetPlayer()
    if not (mode:IsValid() and player:IsValid() and mode.spawnPropThroughGamemode:IsValid()) then
        error("load a save first", 0)
    end
    local at, forward = player:K2_GetActorLocation(), player:GetActorForwardVector()
    local out = {}
    mode:spawnPropThroughGamemode(FName(prop), {
        Translation = { X = at.X + forward.X * 200, Y = at.Y + forward.Y * 200, Z = at.Z + 40 },
        Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }, math.max(1, math.min(50, math.tointeger(tonumber(args[2])) or 1)), out)
    say("spawned " .. prop)
end

function M.register(context)
    RegisterConsoleCommandHandler("fusion", function(_, parameters, device)
        local function say(text)
            print("[FusionFix] " .. text .. "\n")
            pcall(function() device:Log(text) end)
        end
        local args = {}
        for i, value in ipairs(parameters) do args[i] = value end
        local command = commands[(table.remove(args, 1) or ""):lower()]
        if not command then
            for _, line in ipairs(HELP) do say(line) end
        else
            local ok, err = pcall(command, say, args, context)
            if not ok then say(tostring(err)) end
        end
        return true
    end)
end

return M
