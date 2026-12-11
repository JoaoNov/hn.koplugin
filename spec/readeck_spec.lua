local digest = require("hackernews/digest")
local helpers = require("spec/helpers")
local readeck = require("hackernews/readeck")

describe("readeck", function()
    it("save_target_url extracts the article from a Readeck save-page link", function()
        local base = "https://rd.example"
        local article = "https://blog.test/post?id=1"
        local encoded = "https%3A%2F%2Fblog.test%2Fpost%3Fid%3D1"
        local save_page = ("https://rd.example/bookmarks/unread?url=%s&labels=hacker-news"):format(encoded)
        assert.equal(article, readeck.save_target_url(save_page, base))
        assert.equal("https://news.ycombinator.com/item?id=1", readeck.save_target_url(
            "https://news.ycombinator.com/item?id=1", base))
        assert.is_nil(readeck.save_target_url(save_page:gsub("url=" .. encoded, "url="), base))
    end)

    it("prepare_article_html absolutizes root-relative URLs and drops script tags", function()
        local html = readeck.prepare_article_html(
            '<p>Hi</p><script>alert(1)</script><img src="/bm/x/img.png"/>',
            "https://rd.example")
        assert.truthy(html:find('<p>Hi</p>', 1, true))
        assert.is_nil(html:find("script", 1, true))
        assert.truthy(html:find('src="https://rd.example/bm/x/img.png"', 1, true))
    end)

    it("create reads uid from Location when bookmark-id is absent", function()
        local client = readeck.client{
            base = "https://rd.example",
            token = "tok",
            http = function()
                return 202, { location = "https://rd.example/api/bookmarks/xyzuid99" }, "", nil
            end,
        }
        assert.equal("xyzuid99", readeck.create(client, "https://article.test", { "hn-temp" }))
    end)

    it("create reads bookmark-id from response headers", function()
        local client = readeck.client{
            base = "https://rd.example",
            token = "tok",
            json_decode = helpers.json_decode,
            http = function(method, url, body_str)
                assert.equal("POST", method)
                assert.equal("https://rd.example/api/bookmarks", url)
                assert.truthy(body_str:find("https://article.test", 1, true))
                return 202, { ["bookmark-id"] = "abc123uid" }, "", nil
            end,
        }
        assert.equal("abc123uid", readeck.create(client, "https://article.test", { "hn-temp" }))
    end)

    it("state and article parse loaded bookmarks", function()
        local calls = 0
        local client = readeck.client{
            base = "https://rd.example",
            token = "tok",
            json_decode = helpers.json_decode,
            http = function(method, url)
                calls = calls + 1
                if url:find("/article", 1, true) then
                    return 200, {}, "<p>Body</p>", nil
                end
                return 200, {}, '{"state":"loaded"}', nil
            end,
        }
        assert.equal("loaded", readeck.state(client, "u1"))
        assert.equal("<p>Body</p>", readeck.article(client, "u1"))
        assert.equal(2, calls)
    end)

    it("delete expects HTTP 204", function()
        local client = readeck.client{
            base = "https://rd.example",
            token = "tok",
            http = function(method, url)
                assert.equal("DELETE", method)
                assert.equal("https://rd.example/api/bookmarks/u1", url)
                return 204, {}, "", nil
            end,
        }
        assert.is_true(readeck.delete(client, "u1"))
    end)
end)

describe("readeck embed cleanup", function()
    it("deletes temporary bookmarks and embeds article HTML in the digest", function()
        local deleted = {}
        local dir, writer = helpers.temp_dir(), nil
        local client = readeck.client{
            base = "https://rd.example",
            token = "tok",
            json_decode = helpers.json_decode,
            http = function(method, url)
                if method == "POST" then
                    return 202, { ["bookmark-id"] = "temp1" }, "", nil
                end
                if method == "GET" and url:find("/article", 1, true) then
                    return 200, {}, "<p>Article</p>", nil
                end
                if method == "GET" then
                    return 200, {}, '{"state":"loaded"}', nil
                end
                if method == "DELETE" then
                    deleted[#deleted + 1] = url
                    return 204, {}, "", nil
                end
            end,
        }
        local config = require("hackernews/config")
        local responses = {
            [config.endpoints.feed:format("top")] = "[50048522]",
            [config.endpoints.item:format(50048522)] = helpers.read_fixture("item_50048522.json"),
            [config.endpoints.thread:format(50048522)] = helpers.read_fixture("thread_50048522.json"),
        }
        local library = require("hackernews/library")
        local source = require("hackernews/source")
        local result = digest.build{
            source = source.new{
                fetch = function(u)
                    local b = responses[u]
                    return b, b and nil or "404"
                end,
                json_decode = helpers.json_decode,
            },
            library = library.new{ dir = dir, fs = require("lfs"), delete_file = os.remove },
            new_zip_writer = function()
                writer = helpers.fake_zip_writer()
                return writer
            end,
            feed = { id = "top", name = "Top" },
            count = 1,
            fetched_at = os.time(),
            progress = function() end,
            readeck_embed = {
                client = client,
                temp_label = "hn-temp",
                article_timeout_sec = 45,
                global_timeout_sec = 900,
                poll_interval_sec = 0,
                progress_waiting = function() end,
            },
        }
        assert.truthy(result)
        assert.same({ "https://rd.example/api/bookmarks/temp1" }, deleted)
        local page = helpers.entry(writer, "OEBPS/s50048522.xhtml")
        assert.truthy(page:find('<div class="article"><p>Article</p></div>', 1, true))
        helpers.remove_dir(dir)
    end)
end)