-- Shared test helpers. The fixtures in spec/fixtures are API responses recorded on 2026-10-12:
--   50039291  Ask HN post with text; HN counts 9 comments, Algolia returned 5 of them.
--             Its top-level comments come in a different order from the item's ranked kids.
--   50048522  Link story with a reply tree; its kids also list comments Algolia leaves out.
--   50042330  Job post: no comment count, no thread.
local cjson = require("cjson")
local lfs = require("lfs")

local helpers = {}

--- JSON decoding with the contract the plugin expects of rapidjson.decode: the value,
-- or nil and an error. Like rapidjson, cjson decodes null as a sentinel value.
function helpers.json_decode(text)
    local ok, value = pcall(cjson.decode, text)
    if ok then return value end
    return nil, value
end

helpers.null = cjson.null

function helpers.read_fixture(name)
    local file = assert(io.open("spec/fixtures/" .. name, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

function helpers.fixture(name)
    return assert(helpers.json_decode(helpers.read_fixture(name)))
end

--- A fresh, empty folder path (not created).
function helpers.temp_dir()
    local path = os.tmpname()
    os.remove(path)
    return path
end

--- Names of the files in `dir`, sorted; empty if it doesn't exist.
function helpers.list_dir(dir)
    local names = {}
    if lfs.attributes(dir, "mode") == "directory" then
        for name in lfs.dir(dir) do
            if name ~= "." and name ~= ".." then names[#names + 1] = name end
        end
    end
    table.sort(names)
    return names
end

function helpers.remove_dir(dir)
    for _, name in ipairs(helpers.list_dir(dir)) do
        os.remove(dir .. "/" .. name)
    end
    lfs.rmdir(dir)
end

function helpers.write_file(path, content)
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
end

--- A stand-in for KOReader's ffi/archiver Writer that writes the entry names to the
-- file and keeps the entries for inspection. Fails on the entry named `fail_on`.
function helpers.fake_zip_writer(fail_on)
    local writer = { entries = {} }
    function writer:open(path, format)
        self.path, self.format = path, format
        self.file = io.open(path, "wb")
        if not self.file then self.err = "can't open " .. path end
        return self.file ~= nil or nil
    end
    function writer:setZipCompression(method)
        self.method = method
        return true
    end
    function writer:addFileFromMemory(name, content)
        if name == fail_on then
            self.err = "disk full"
            return nil
        end
        self.entries[#self.entries + 1] = { name = name, content = content, method = self.method }
        self.file:write(name, "\n")
        return true
    end
    function writer:close()
        if self.file then self.file:close() end
        self.closed = true
    end
    return writer
end

--- The content of `writer`'s entry `name`.
function helpers.entry(writer, name)
    for _, entry in ipairs(writer.entries) do
        if entry.name == name then return entry.content end
    end
end

return helpers
