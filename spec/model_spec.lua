local helpers = require("spec/helpers")
local model = require("hackernews/model")

local null = helpers.null

-- An Algolia thread node.
local function node(id, author, text, children)
    return { id = id, author = author, text = text, created_at_i = 1000 + id, children = children or {} }
end

local function story_item(fields)
    local item = { id = 1, type = "story", by = "op", title = "T", time = 100, score = 5 }
    for k, v in pairs(fields or {}) do item[k] = v end
    return item
end

local function ids(comments)
    local list = {}
    for i, comment in ipairs(comments) do list[i] = comment.id end
    return list
end

describe("model.story", function()
    it("reads a story item", function()
        local story = model.story(story_item{
            url = "https://www.example.com/a", descendants = 0, text = "<p>hi",
        })
        assert.same({
            id = 1, title = "T", url = "https://www.example.com/a", domain = "example.com", by = "op",
            time = 100, score = 5, comment_count = 0, text_html = "<p>hi", comments = {},
            missing_count = 0, comments_failed = false,
        }, story)
    end)

    it("orders top-level comments by the item's kids, then the rest as received", function()
        local thread = { children = { node(11, "a", "x"), node(12, "b", "x"), node(13, "c", "x"), node(14, "d", "x") } }
        local story = model.story(story_item{ kids = { 13, 99, 11, 12 }, descendants = 4 }, thread)
        assert.same({ 13, 11, 12, 14 }, ids(story.comments))
    end)

    it("keeps replies in the order received and counts them", function()
        local thread = { children = {
            node(11, "a", "x", { node(21, "b", "x", { node(31, "c", "x") }), node(22, "d", "x") }),
        } }
        local story = model.story(story_item{ kids = { 11 }, descendants = 4 }, thread)
        local top = story.comments[1]
        assert.same({ 21, 22 }, ids(top.replies))
        assert.equal(3, top.reply_count)
        assert.equal(1, top.replies[1].reply_count)
        assert.equal(0, story.missing_count)
    end)

    it("counts the comments that HN has and the thread doesn't", function()
        local thread = { children = { node(11, "a", "x", { node(21, "b", "x") }) } }
        assert.equal(3, model.story(story_item{ descendants = 5 }, thread).missing_count)
        assert.equal(0, model.story(story_item{ descendants = 1 }, thread).missing_count) -- never negative
        assert.equal(4, model.story(story_item{ descendants = 4 }, nil).missing_count) -- thread not loaded
    end)

    it("marks comments that failed to load, and counts none as missing", function()
        local story = model.story(story_item{ descendants = 7 }, nil, true)
        assert.is_true(story.comments_failed)
        assert.equal(0, story.missing_count)
        assert.same({}, story.comments)
    end)

    it("keeps text-less comments only if they have replies", function()
        local thread = { children = {
            node(11, null, null, { node(21, "b", "reply") }),
            node(12, null, null),
            node(13, "c", ""),
        } }
        local story = model.story(story_item{ descendants = 2 }, thread)
        assert.same({ 11 }, ids(story.comments))
        assert.is_nil(story.comments[1].by)
        assert.is_nil(story.comments[1].text_html)
    end)

    it("drops comment nodes that aren't usable", function()
        local thread = { children = {
            { id = null, author = "a", text = "null id" }, { author = "b", text = "no id" }, "junk", node(11, "c", "x"),
        } }
        assert.same({ 11 }, ids(model.story(story_item{ descendants = 1 }, thread).comments))
    end)

    it("marks the story author's comments", function()
        local thread = { children = { node(11, "op", "x", { node(21, "other", "x") }) } }
        local top = model.story(story_item{ descendants = 2 }, thread).comments[1]
        assert.is_true(top.is_op)
        assert.is_false(top.replies[1].is_op)
        local no_author = model.story(story_item{ by = null }, { children = { node(11, null, "x") } })
        assert.is_false(no_author.comments[1].is_op)
    end)

    it("skips deleted and dead stories, and items it can't use", function()
        assert.is_nil(model.story(story_item{ deleted = true }))
        assert.is_nil(model.story(story_item{ dead = true }))
        assert.is_nil(model.story(story_item{ id = null }))
        assert.is_nil(model.story(null))
        assert.is_nil(model.story("not an item"))
        assert.is_nil(model.story(nil))
    end)

    it("treats missing, null and mistyped fields as absent", function()
        local story = model.story({ id = 1, title = null, url = null, by = 7, time = "x", score = null,
            descendants = null, text = null, kids = null }, { children = null })
        assert.same({
            id = 1, title = "(untitled)", comments = {}, missing_count = 0, comments_failed = false,
        }, story)
    end)

    it("keeps only http(s) story URLs, and derives their domain", function()
        local function domain(url) return model.story(story_item{ url = url }).domain end
        assert.equal("example.com", domain("https://www.example.com:8080/x?y#z"))
        assert.equal("sub.example.org", domain("HTTP://user@Sub.Example.org"))
        assert.equal("example.com", domain("http://example.com"))
        assert.is_nil(model.story(story_item{ url = "javascript:alert(1)" }).url)
        assert.is_nil(domain("javascript:alert(1)"))
    end)
end)

describe("model.story_ids", function()
    it("returns up to `count` ids, skipping anything that isn't one", function()
        assert.same({ 1, 2, 3 }, model.story_ids({ 1, 2, 3, 4 }, 3))
        assert.same({ 1, 3 }, model.story_ids({ 1, null, "2", 3 }, 5))
        assert.same({}, model.story_ids(null, 5))
        assert.same({}, model.story_ids({ 1 }, 0))
    end)
end)

describe("model.has_comments", function()
    it("is true when the item counts comments", function()
        assert.is_true(model.has_comments({ descendants = 3 }))
        assert.is_false(model.has_comments({ descendants = 0 }))
        assert.is_false(model.has_comments({ descendants = null }))
        assert.is_false(model.has_comments({}))
        assert.is_false(model.has_comments(null))
    end)
end)

describe("model with recorded responses", function()
    it("reads an Ask HN post whose thread is missing comments", function()
        local item = helpers.fixture("item_50039291.json")
        local story = model.story(item, helpers.fixture("thread_50039291.json"))
        assert.is_nil(story.url)
        assert.is_nil(story.domain)
        assert.truthy(story.text_html:find("DD-WRT", 1, true))
        assert.equal(9, story.comment_count)
        assert.equal(4, story.missing_count) -- Algolia has 5 of the 9
        -- HN's ranking, not Algolia's posting order
        assert.same({ 50049526, 50039560, 50049527, 50040384, 50039389 }, ids(story.comments))
    end)

    it("reads a link story with replies", function()
        local story = model.story(helpers.fixture("item_50048522.json"), helpers.fixture("thread_50048522.json"))
        assert.equal("https://pub.sakana.ai/mass/", story.url)
        assert.equal("pub.sakana.ai", story.domain)
        assert.equal(0, story.missing_count) -- kids also lists comments that don't count
        assert.same({ 50049492, 50049429, 50049316, 50049143 }, ids(story.comments))
        assert.equal(3, story.comments[3].reply_count)
    end)

    it("keeps a job post as a story", function()
        local item = helpers.fixture("item_50042330.json")
        assert.is_false(model.has_comments(item))
        local story = model.story(item)
        assert.equal("Weave (YC W25) is hiring ML, AI, product, & design engineers", story.title)
        assert.is_nil(story.comment_count)
        assert.equal(0, story.missing_count)
    end)
end)
