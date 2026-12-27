-- JSON reader and writer. The reader also takes // comments and trailing
-- commas, because these files are written by hand.
local M = {}

local ESCAPES = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

function M.decode(text)
    local pos = text:sub(1, 3) == "\239\187\191" and 4 or 1

    local function fail(message)
        local line = 1
        for _ in text:sub(1, pos - 1):gmatch("\n") do line = line + 1 end
        error("line " .. line .. ": " .. message, 0)
    end

    local function skip()
        while true do
            pos = text:find("[^ \t\r\n]", pos) or #text + 1
            if text:sub(pos, pos + 1) ~= "//" then return end
            pos = text:find("\n", pos, true) or #text + 1
        end
    end

    local function readString()
        local out = {}
        pos = pos + 1
        while true do
            local stop = text:find('["\\\n]', pos)
            if not stop or text:sub(stop, stop) == "\n" then fail("text is missing its closing quote") end
            out[#out + 1] = text:sub(pos, stop - 1)
            pos = stop + 1
            if text:sub(stop, stop) == '"' then return table.concat(out) end
            local code = text:sub(pos, pos)
            pos = pos + 1
            if code == "u" then
                local point = tonumber(text:match("^%x%x%x%x", pos) or fail("bad \\u escape"), 16)
                pos = pos + 4
                local low = point >= 0xD800 and point < 0xDC00 and text:match("^\\u(%x%x%x%x)", pos)
                if low then
                    point = 0x10000 + (point - 0xD800) * 0x400 + (tonumber(low, 16) - 0xDC00)
                    pos = pos + 6
                end
                out[#out + 1] = utf8.char(point)
            else
                out[#out + 1] = ESCAPES[code] or fail("unknown escape \\" .. code)
            end
        end
    end

    local readValue

    local function readItems(close, readItem)
        pos = pos + 1
        while true do
            skip()
            if text:sub(pos, pos) == close then
                pos = pos + 1
                return
            end
            readItem()
            skip()
            local char = text:sub(pos, pos)
            if char == "," then
                pos = pos + 1
            elseif char ~= close then
                fail("expected , or " .. close)
            end
        end
    end

    function readValue()
        skip()
        local char = text:sub(pos, pos)
        if char == "{" then
            -- order keeps rows in the order the author wrote them
            local object, order = {}, {}
            readItems("}", function()
                if text:sub(pos, pos) ~= '"' then fail("expected a quoted name") end
                local key = readString()
                skip()
                if text:sub(pos, pos) ~= ":" then fail("expected : after \"" .. key .. '"') end
                pos = pos + 1
                if object[key] ~= nil then fail('"' .. key .. '" is written twice') end
                object[key] = readValue()
                order[#order + 1] = key
            end)
            return setmetatable(object, { order = order })
        elseif char == "[" then
            local list = {}
            readItems("]", function() list[#list + 1] = readValue() end)
            return list
        elseif char == '"' then
            return readString()
        end
        local word = text:match("^[%w%.%+%-]+", pos)
        if not word then fail("expected a value") end
        local value
        if word == "true" then value = true
        elseif word == "false" then value = false
        elseif word == "null" then fail("null is not supported, leave the column out instead")
        else value = tonumber(word) or fail("'" .. word .. "' is not a value, text needs quotes") end
        pos = pos + #word
        return value
    end

    local result = readValue()
    skip()
    if pos <= #text then fail("unexpected text after the end") end
    return result
end

--- Keys of a decoded object in file order; plain Lua tables come out sorted.
function M.keys(object)
    local meta = getmetatable(object)
    if meta and meta.order then return meta.order end
    local keys = {}
    for key in pairs(object) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function quote(text)
    return '"' .. text:gsub('[%c"\\]', function(c)
        return c == '"' and '\\"' or c == "\\" and "\\\\" or c == "\n" and "\\n" or ("\\u%04x"):format(c:byte())
    end) .. '"'
end

function M.encode(value, indent)
    indent = indent or ""
    if type(value) == "string" then return quote(value) end
    if type(value) ~= "table" then
        if math.type(value) == "float" then return (("%.6g"):format(value)) end
        return tostring(value)
    end
    local inner, parts = indent .. "  ", {}
    if getmetatable(value) == nil and (value[1] ~= nil or next(value) == nil) then
        for _, item in ipairs(value) do parts[#parts + 1] = M.encode(item, inner) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    for _, key in ipairs(M.keys(value)) do
        parts[#parts + 1] = inner .. quote(key) .. ": " .. M.encode(value[key], inner)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

--- An object that encodes its keys in the order they were set through this.
function M.object()
    local order = {}
    return setmetatable({}, {
        order = order,
        __newindex = function(self, key, value)
            order[#order + 1] = key
            rawset(self, key, value)
        end,
    })
end

return M
