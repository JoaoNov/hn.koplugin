--[[
The digest files on disk (design §6): naming, saving through a temporary file, finding
the latest digest of a feed and pruning old ones. Only touches files that match its own
naming pattern, "HN <feed> <YYYY-MM-DD HHMM>.epub".
]]
local library = {}

local Library = {}
Library.__index = Library

--- `dir`: the folder holding the digests, created when first needed.
-- `fs`: an lfs-compatible module (dir, attributes, mkdir).
-- `delete_file(path)`: deletes a digest along with whatever the app keeps about it.
function library.new(args)
    return setmetatable({ dir = args.dir, fs = args.fs, delete_file = args.delete_file }, Library)
end

local function folder_exists(self)
    return self.fs.attributes(self.dir, "mode") == "directory"
end

-- Names of the folder's files that match `pattern`.
local function file_names(self, pattern)
    local names = {}
    if folder_exists(self) then
        for name in self.fs.dir(self.dir) do
            if name:match(pattern) then names[#names + 1] = name end
        end
    end
    return names
end

--- Paths of a feed's digests, newest first.
function Library:list(feed_name)
    local pattern = "^HN " .. feed_name:gsub("%p", "%%%0") .. " %d%d%d%d%-%d%d%-%d%d %d%d%d%d%.epub$"
    local names = file_names(self, pattern)
    table.sort(names, function(a, b) return a > b end) -- the date in the name sorts as text
    for i, name in ipairs(names) do
        names[i] = self.dir .. "/" .. name
    end
    return names
end

--- Path of a feed's newest digest, or nil.
function Library:latest(feed_name)
    return self:list(feed_name)[1]
end

--- Deletes all but a feed's newest `keep` digests.
function Library:prune(feed_name, keep)
    for i, path in ipairs(self:list(feed_name)) do
        if i > keep then
            self.delete_file(path)
        end
    end
end

--- Saves a new digest of `feed_name`, made at `time`. `write(temp_path)` writes the file
-- and returns true, or nil and an error; only then does the file take its final name,
-- replacing any digest of the same name. Returns the digest's path, or nil and an error.
function Library:save(feed_name, time, write)
    if not folder_exists(self) then
        local ok, err = self.fs.mkdir(self.dir)
        if not ok then return nil, err end
    end
    for _, name in ipairs(file_names(self, "^HN .+%.epub%.part$")) do -- left by an interrupted save
        os.remove(self.dir .. "/" .. name)
    end
    local path = string.format("%s/HN %s %s.epub", self.dir, feed_name, os.date("%Y-%m-%d %H%M", time))
    local temp = path .. ".part"
    local ok, err = write(temp)
    if ok then
        ok, err = os.rename(temp, path)
    end
    if not ok then
        os.remove(temp)
        return nil, err
    end
    return path
end

return library
