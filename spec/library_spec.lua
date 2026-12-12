local helpers = require("spec/helpers")
local library = require("hackernews/library")
local lfs = require("lfs")

local function time(day, hour, min)
    return os.time{ year = 2026, month = 10, day = day, hour = hour, min = min }
end

describe("resolve_digest_dir", function()
    it("uses the default under the data dir when unset", function()
        assert.equal("/data/_hackernews", library.resolve_digest_dir(nil, "/data"))
        assert.equal("/data/_hackernews", library.resolve_digest_dir("", "/data"))
        assert.equal("/data/_hackernews", library.resolve_digest_dir("  ", "/data"))
    end)

    it("uses a trimmed custom path", function()
        assert.equal("/books/hn", library.resolve_digest_dir("  /books/hn  ", "/data"))
    end)
end)

describe("library", function()
    local dir, deleted, lib

    before_each(function()
        dir, deleted = helpers.temp_dir(), {}
        lib = library.new{ dir = dir, fs = lfs, delete_file = function(path)
            deleted[#deleted + 1] = path:match("[^/]+$")
            os.remove(path)
        end }
    end)

    after_each(function()
        helpers.remove_dir(dir)
    end)

    local function add(...)
        lfs.mkdir(dir)
        for _, name in ipairs({ ... }) do helpers.write_file(dir .. "/" .. name, "x") end
    end

    describe("save", function()
        it("writes to a temporary file, then gives it the digest's name", function()
            local written
            local path = lib:save("Top", time(11, 21, 0), function(temp)
                written = temp
                helpers.write_file(temp, "epub")
                return true
            end)
            assert.equal(dir .. "/HN Top 2026-10-11 2100.epub", path)
            assert.equal(path .. ".part", written)
            assert.same({ "HN Top 2026-10-11 2100.epub" }, helpers.list_dir(dir))
        end)

        it("leaves nothing behind when writing fails", function()
            local path, err = lib:save("Top", time(11, 21, 0), function(temp)
                helpers.write_file(temp, "half")
                return nil, "disk full"
            end)
            assert.is_nil(path)
            assert.equal("disk full", err)
            assert.same({}, helpers.list_dir(dir))
        end)

        it("replaces a digest of the same name", function()
            add("HN Top 2026-10-11 2100.epub")
            lib:save("Top", time(11, 21, 0), function(temp)
                helpers.write_file(temp, "new")
                return true
            end)
            local file = io.open(dir .. "/HN Top 2026-10-11 2100.epub")
            assert.equal("new", file:read("*a"))
            file:close()
        end)

        it("removes what interrupted saves left, and nothing else", function()
            add("HN Top 2026-10-10 0800.epub.part", "HN Best 2026-10-09 0800.epub.part", "notes.part", "book.epub")
            lib:save("Top", time(11, 21, 0), function(temp)
                helpers.write_file(temp, "epub")
                return true
            end)
            assert.same({ "HN Top 2026-10-11 2100.epub", "book.epub", "notes.part" }, helpers.list_dir(dir))
        end)

        it("reports a folder it can't create", function()
            local nowhere = library.new{ dir = "/nonexistent/hackernews", fs = lfs }
            local path, err = nowhere:save("Top", time(11, 21, 0), function() return true end)
            assert.is_nil(path)
            assert.truthy(err)
        end)
    end)

    describe("list and latest", function()
        it("find the digests, newest first, of one feed or of all", function()
            add("HN Top 2026-10-11 0900.epub", "HN Top 2026-10-11 2100.epub", "HN Top 2026-10-09 2300.epub",
                "HN Best 2026-10-12 0100.epub", "HN Show 2026-10-11 0900.epub",
                "HN Top 2026-10-12 0100.epub.part", "HN Top notes.epub", "other.epub")
            assert.same({
                dir .. "/HN Top 2026-10-11 2100.epub",
                dir .. "/HN Top 2026-10-11 0900.epub",
                dir .. "/HN Top 2026-10-09 2300.epub",
            }, lib:list("Top"))
            assert.same({ -- by fetch time, whatever the feed
                dir .. "/HN Best 2026-10-12 0100.epub",
                dir .. "/HN Top 2026-10-11 2100.epub",
                dir .. "/HN Top 2026-10-11 0900.epub",
                dir .. "/HN Show 2026-10-11 0900.epub",
                dir .. "/HN Top 2026-10-09 2300.epub",
            }, lib:list())
            assert.equal(dir .. "/HN Top 2026-10-11 2100.epub", lib:latest("Top"))
            assert.equal(dir .. "/HN Best 2026-10-12 0100.epub", lib:latest("Best"))
            assert.is_nil(lib:latest("Ask"))
        end)

        it("find nothing before the folder exists", function()
            assert.same({}, lib:list())
            assert.is_nil(lib:latest("Top"))
        end)
    end)

    describe("prune", function()
        it("deletes all but the newest digests, whatever their feed", function()
            add("HN Top 2026-10-11 0900.epub", "HN Best 2026-10-11 2100.epub", "HN Top 2026-10-09 2300.epub",
                "HN Ask 2026-10-08 2300.epub", "HN Top 2026-10-12 0100.epub", "other.epub")
            lib:prune(2)
            assert.same({ "HN Top 2026-10-11 0900.epub", "HN Top 2026-10-09 2300.epub",
                "HN Ask 2026-10-08 2300.epub" }, deleted)
            assert.same({ "HN Best 2026-10-11 2100.epub", "HN Top 2026-10-12 0100.epub", "other.epub" },
                helpers.list_dir(dir))
        end)

        it("does nothing when there are no more than `keep`", function()
            add("HN Top 2026-10-11 0900.epub", "HN Ask 2026-10-11 0800.epub")
            lib:prune(2)
            assert.same({}, deleted)
        end)

        it("keeps digests that have a .sdr sidecar even past the keep limit", function()
            add("HN Top 2026-10-11 0900.epub", "HN Best 2026-10-11 2100.epub", "HN Top 2026-10-09 2300.epub",
                "HN Ask 2026-10-08 2300.epub", "HN Top 2026-10-12 0100.epub")
            lfs.mkdir(dir .. "/HN Ask 2026-10-08 2300.epub.sdr")
            lib:prune(2)
            assert.same({ "HN Top 2026-10-11 0900.epub", "HN Top 2026-10-09 2300.epub" }, deleted)
            assert.truthy(lfs.attributes(dir .. "/HN Ask 2026-10-08 2300.epub"))
            assert.truthy(lfs.attributes(dir .. "/HN Ask 2026-10-08 2300.epub.sdr"))
        end)
    end)
end)
