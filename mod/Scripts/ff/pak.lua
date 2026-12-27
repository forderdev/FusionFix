-- Reads the list of files out of a .pak, and files that are stored uncompressed.
--
-- Fusion looked for a mod's tables in a folder it guessed from the pak's file
-- name, so renaming a pak broke the mod with no message. Reading the index
-- means the pak can be called anything.
local files = require("ff.files")

local M = {}

local MAGIC = string.pack("<I4", 0x5A6F12E1)

local function readAt(file, offset, size)
    file:seek("set", offset)
    local data = file:read(size)
    if not data or #data < size then error("file is cut short", 0) end
    return data
end

local function readName(data, pos)
    local length
    length, pos = string.unpack("<i4", data, pos)
    if length == 0 then return "", pos end
    if length > 0 then return data:sub(pos, pos + length - 2), pos + length end
    local out = {}
    for i = 0, -length - 2 do
        out[#out + 1] = utf8.char((string.unpack("<I2", data, pos + i * 2)))
    end
    return table.concat(out), pos - length * 2
end

local function join(mount, name)
    local path = (mount .. "/" .. name):gsub("\\", "/"):gsub("/+", "/")
    return (path:gsub("^[%./]+", ""))
end

--- Newer paks squeeze what they know about a file into a few bits.
local function unpackEntry(data, pos)
    local bits
    bits, pos = string.unpack("<I4", data, pos)
    local function size(bit)
        local value
        value, pos = string.unpack((bits >> bit) & 1 == 1 and "<I4" or "<I8", data, pos)
        return value
    end
    if bits & 0x3F == 0x3F then pos = pos + 4 end
    local offset, length = size(31), size(30)
    return {
        offset = offset, header = 53, size = length,
        stored = (bits >> 23) & 0x3F == 0 and (bits >> 22) & 1 == 0,
    }
end

--- The names of all files in a pak, its size, and for the files that wanted(name)
--- picks { [name] = { size, stored } }, to be handed to M.read.
function M.list(relative, wanted)
    local file = files.open(files.PAKS, relative)
    if not file then error("cannot open it", 0) end

    local ok, result = pcall(function()
        local size = file:seek("end")
        local tailSize = math.min(size, 256)
        local tail = readAt(file, size - tailSize, tailSize)
        local at = tail:find(MAGIC, 1, true)
        if not at then error("not an Unreal pak", 0) end

        local version, indexOffset, indexSize = string.unpack("<I4I8I8", tail, at + 4)
        if version >= 4 and at > 1 and tail:byte(at - 1) == 1 then error("its index is encrypted", 0) end
        if indexSize > 64 * 1024 * 1024 then error("its index is damaged", 0) end

        local index = readAt(file, indexOffset, indexSize)
        local mount, pos = readName(index, 1)
        local count
        count, pos = string.unpack("<I4", index, pos)
        local names, entries = {}, {}

        if version >= 10 then
            pos = pos + 8
            local hasHashes
            hasHashes, pos = string.unpack("<I4", index, pos)
            if hasHashes ~= 0 then pos = pos + 36 end
            local hasFolders, offset, length = string.unpack("<I4I8I8", index, pos)
            if hasFolders == 0 then error("it was packed without file names", 0) end
            local packed = pos + 4 + 36 + 4

            local folders = readAt(file, offset, length)
            local folderCount, p = string.unpack("<I4", folders, 1)
            for _ = 1, folderCount do
                local folder, fileCount
                folder, p = readName(folders, p)
                fileCount, p = string.unpack("<I4", folders, p)
                for _ = 1, fileCount do
                    local name
                    name, p = readName(folders, p)
                    local at = string.unpack("<i4", folders, p)
                    p = p + 4
                    name = join(mount, folder .. "/" .. name)
                    names[#names + 1] = name
                    if at >= 0 and wanted and wanted(name) then entries[name] = unpackEntry(index, packed + at) end
                end
            end
        else
            for _ = 1, count do
                local name
                name, pos = readName(index, pos)
                name = join(mount, name)
                names[#names + 1] = name
                local from, offset, _, length = pos, string.unpack("<I8I8I8", index, pos)
                local method
                if version == 8 and #tail - at + 1 < 204 then
                    -- early v8 has room for 4 method names, not 5, and stores the method in one byte
                    method = index:byte(pos + 24)
                    pos = pos + 25
                else
                    method = string.unpack("<I4", index, pos + 24)
                    pos = pos + 28
                end
                if version == 1 then pos = pos + 8 end
                pos = pos + 20
                if version >= 3 then
                    if method ~= 0 then
                        local blocks
                        blocks, pos = string.unpack("<I4", index, pos)
                        pos = pos + blocks * 16
                    end
                    pos = pos + 5
                end
                if wanted and wanted(name) then
                    local encrypted = version >= 3 and index:byte(pos - 5) & 1 == 1
                    entries[name] = { offset = offset, header = pos - from, size = length, stored = method == 0 and not encrypted }
                end
            end
        end
        return { names = names, entries = entries }
    end)
    local size = file:seek("end")
    file:close()
    if not ok then error(result, 0) end
    return result.names, size, result.entries
end

--- The contents of a file, nil when it is compressed or encrypted.
function M.read(relative, entry)
    if not entry.stored then return nil end
    local file = files.open(files.PAKS, relative)
    if not file then return nil end
    local ok, data = pcall(readAt, file, entry.offset + entry.header, entry.size)
    file:close()
    return ok and data or nil
end

return M
