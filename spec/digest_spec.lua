local config = require("hackernews/config")
local digest = require("hackernews/digest")
local helpers = require("spec/helpers")
local lfs = require("lfs")
local library = require("hackernews/library")
local source = require("hackernews/source")

local NOW = os.time{ year = 2026, month = 10, day = 11, hour = 21, min = 0 }
local FEED = { id = "top", name = "Top" }

local function url(kind, id)
    return config.endpoints[kind]:format(id)
end

local function failing(err)
    return { error = err }
end

-- The responses `fetch` gives, by URL: the recorded fixtures and a feed list.
local function recorded_responses()
    return {
        [url("feed", "top")] = "[50048522, 50039291, 50042330, 1, 2]",
        [url("item", 50048522)] = helpers.read_fixture("item_50048522.json"),
        [url("thread", 50048522)] = helpers.read_fixture("thread_50048522.json"),
        [url("item", 50039291)] = helpers.read_fixture("item_50039291.json"),
        [url("thread", 50039291)] = helpers.read_fixture("thread_50039291.json"),
        [url("item", 50042330)] = helpers.read_fixture("item_50042330.json"),
    }
end

describe("digest.build", function()
    local dir, requests, progress, writer

    before_each(function()
        dir, requests, progress, writer = helpers.temp_dir(), {}, {}, nil
    end)

    after_each(function()
        helpers.remove_dir(dir)
    end)

    -- Builds a digest of 3 stories; `changes` replaces responses (a body, or failing(err)).
    local function build(changes, fail_writing_on)
        local responses = recorded_responses()
        for k, v in pairs(changes or {}) do responses[k] = v end
        return digest.build{
            source = source.new{
                fetch = function(u)
                    requests[#requests + 1] = u
                    local response = responses[u]
                    if type(response) == "string" then return response end
                    return nil, response and response.error or "HTTP/1.1 404 Not Found"
                end,
                json_decode = helpers.json_decode,
            },
            library = library.new{ dir = dir, fs = lfs, delete_file = os.remove },
            new_zip_writer = function()
                writer = helpers.fake_zip_writer(fail_writing_on)
                return writer
            end,
            feed = FEED,
            count = 3,
            fetched_at = NOW,
            progress = function(i, n) progress[#progress + 1] = i .. "/" .. n end,
        }
    end

    local function story_page(id)
        return helpers.entry(writer, "OEBPS/s" .. id .. ".xhtml")
    end

    it("builds a digest of the feed's first stories", function()
        local result = build()
        assert.same({ path = dir .. "/HN Top 2026-10-11 2100.epub", story_count = 3, requested_count = 3 }, result)
        assert.same({ "HN Top 2026-10-11 2100.epub" }, helpers.list_dir(dir))
        assert.same({ "1/3", "2/3", "3/3" }, progress)
        assert.same({ -- no thread for the job post, which has no comments
            url("feed", "top"),
            url("item", 50048522), url("thread", 50048522),
            url("item", 50039291), url("thread", 50039291),
            url("item", 50042330),
        }, requests)
        local front = helpers.entry(writer, "OEBPS/front.xhtml")
        assert.truthy(front:find('1. <a href="s50048522.xhtml">Recursive self%-improvement'))
        assert.truthy(front:find('3. <a href="s50042330.xhtml">Weave'))
        assert.truthy(story_page(50039291):find("4 comments are not included in this snapshot.", 1, true))
    end)

    it("leaves out a story whose item fails to load", function()
        local result = build{ [url("item", 50039291)] = failing("HTTP/1.1 500 Internal Server Error") }
        assert.equal(2, result.story_count)
        assert.equal(3, result.requested_count)
        assert.is_nil(story_page(50039291))
        assert.is_nil(helpers.entry(writer, "OEBPS/front.xhtml"):find("DD-WRT", 1, true))
    end)

    it("leaves out a dead story", function()
        local result = build{ [url("item", 50039291)] = '{"id": 50039291, "dead": true, "descendants": 3}' }
        assert.equal(2, result.story_count)
    end)

    it("keeps a story whose comments fail to load, saying so", function()
        local result = build{ [url("thread", 50048522)] = "<html>not JSON</html>" }
        assert.equal(3, result.story_count)
        assert.truthy(story_page(50048522):find("Comments couldn't be loaded.", 1, true))
    end)

    it("fails, writing nothing, when the story list doesn't load", function()
        local result, err = build{ [url("feed", "top")] = failing("timeout") }
        assert.is_nil(result)
        assert.equal("Couldn't load the story list: timeout", err)
        assert.same({}, helpers.list_dir(dir))
    end)

    it("fails, writing nothing, when no story loads", function()
        local result, err = build{
            [url("item", 50048522)] = failing("closed"),
            [url("item", 50039291)] = failing("closed"),
            [url("item", 50042330)] = failing("closed"),
        }
        assert.is_nil(result)
        assert.equal("Couldn't load any stories: closed", err)
        assert.same({}, helpers.list_dir(dir))
    end)

    it("stops at once when cancelled, writing nothing", function()
        for _, cancelled_url in ipairs({ url("feed", "top"), url("item", 50039291), url("thread", 50039291) }) do
            requests = {}
            local result, err = build{ [cancelled_url] = failing(digest.CANCELLED) }
            assert.is_nil(result)
            assert.equal(digest.CANCELLED, err)
            assert.equal(cancelled_url, requests[#requests])
            assert.same({}, helpers.list_dir(dir))
        end
    end)

    it("reports a digest it can't save, leaving nothing behind", function()
        local result, err = build(nil, "OEBPS/toc.ncx")
        assert.is_nil(result)
        assert.equal("Couldn't save the digest: disk full", err)
        assert.same({}, helpers.list_dir(dir))
    end)
end)
