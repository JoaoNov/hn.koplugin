--[[
The digest files on disk (design §6): naming, saving through a temporary file, finding
the latest digest of a feed and pruning old ones. Only touches files that match its own
naming pattern, "HN <feed> <YYYY-MM-DD HHMM>.epub", where the time is the fetch time.
]]
local config = require("hackernews/config")

local library = {}

--- User-chosen folder, or `<data_dir>/<default_digest_subdir>` when unset.
function library.resolve_digest_dir(user_path, data_dir)
    local trimmed = (user_path or ""):match("^%s*(.-)%s*$") or ""
    if trimmed == "" then
        return data_dir .. "/" .. config.default_digest_subdir
    end
    return trimmed
end

local DIGEST_NAME = "^HN (.+) (%d%d%d%d%-%d%d%-%d%d %d%d%d%d)%.epub$" -- captures: feed name, time
local PART_NAME = "^HN .+%.epub%.part$" -- left by an interrupted save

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

-- Names of the folder's files; none before the folder exists.
local function file_names(self)
    local names = {}
    if folder_exists(self) then
        for name in self.fs.dir(self.dir) do
            names[#names + 1] = name
        end
    end
    return names
end

--- Paths of the digests, newest first: all of them, or only those of `feed_name`.
function Library:list(feed_name)
    local digests = {}
    for _, name in ipairs(file_names(self)) do
        local feed, time = name:match(DIGEST_NAME)
        if feed and (feed_name == nil or feed == feed_name) then
            digests[#digests + 1] = { path = self.dir .. "/" .. name, time = time }
        end
    end
    table.sort(digests, function(a, b) -- the time sorts as text
        if a.time ~= b.time then return a.time > b.time end
        return a.path > b.path
    end)
    for i, digest in ipairs(digests) do
        digests[i] = digest.path
    end
    return digests
end

--- Path of a feed's newest digest, or nil.
function Library:latest(feed_name)
    return self:list(feed_name)[1]
end

local function has_sidecar(self, epub_path)
    local mode = self.fs.attributes(epub_path .. ".sdr", "mode")
    return mode == "directory" or mode == "file"
end

--- Deletes old digests past the newest `keep`, whatever their feed. Digests with a
-- KOReader sidecar (`<name>.epub.sdr`, from highlights or other reader data) are kept.
function Library:prune(keep)
    for i, path in ipairs(self:list()) do
        if i > keep and not has_sidecar(self, path) then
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
    for _, name in ipairs(file_names(self)) do
        if name:match(PART_NAME) then
            os.remove(self.dir .. "/" .. name)
        end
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
