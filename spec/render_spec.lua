local render = require("hackernews/render")

local NOW = os.time{ year = 2026, month = 10, day = 11, hour = 21, min = 0 }
local FEED = { id = "top", name = "Top" }
local SAVE_BASES = { readeck = "https://readeck.example", karakeep = "https://karakeep.example" }

local function comment(fields)
    local c = { id = 1, by = "alice", time = NOW - 2 * 3600, text_html = "Hi", is_op = false,
        reply_count = 0, replies = {} }
    for k, v in pairs(fields) do c[k] = v end
    return c
end

local function story(fields)
    local s = { id = 42, title = "A title", url = "https://example.com/a?b=1&c=2", domain = "example.com",
        by = "bob", time = NOW - 13 * 3600, score = 514, comment_count = 0, comments = {},
        missing_count = 0, comments_failed = false }
    for k, v in pairs(fields) do s[k] = v end
    return s
end

local function digest(stories)
    return render.digest{
        feed = FEED,
        fetched_at = NOW,
        stories = stories,
        save_bases = SAVE_BASES,
    }
end

local function page(book, href)
    for _, p in ipairs(book.pages) do
        if p.href == href then return p.xhtml end
    end
end

local function contains(text, part)
    assert(text:find(part, 1, true), ("expected to find:\n%s\nin:\n%s"):format(part, text))
end

describe("render.digest", function()
    it("describes the book", function()
        local book = digest({ story{} })
        local when = os.date("%a %d %b %Y, %H:%M", NOW)
        assert.equal("HN Top — " .. when, book.title)
        assert.equal("hn-top-20261011T2100", book.identifier)
        assert.equal("2026-10-11", book.date)
        assert.truthy(book.css:find(".d6 { margin-left: 4.8em;", 1, true))
        assert.truthy(book.css:find(".t, .m, .h, .links, .note { text-indent: 0; }", 1, true))
    end)

    it("makes a front page, then a page per story in order", function()
        local book = digest({ story{ id = 7 }, story{ id = 3 } })
        assert.same({ "front.xhtml", "s7.xhtml", "s3.xhtml" }, {
            book.pages[1].href, book.pages[2].href, book.pages[3].href })
        for _, p in ipairs(book.pages) do
            assert.equal('<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE html', p.xhtml:sub(1, 53))
            contains(p.xhtml, '<link rel="stylesheet" type="text/css" href="style.css"/>')
        end
    end)

    it("lists the stories on the front page, with their stats", function()
        local front = page(digest({ story{ title = "Ben & Jerry's <3>" }, story{ id = 43, score = 1,
            comment_count = 1, domain = false, by = false, time = NOW - 120 } }), "front.xhtml")
        contains(front, '<h1 class="title">HN Top</h1>')
        contains(front, "2 stories · fetched " .. os.date("%a %d %b %Y, %H:%M", NOW))
        contains(front, '<p class="t">1. <a href="s42.xhtml">Ben &amp; Jerry\'s &lt;3&gt;</a></p>'
            .. '<p class="m">example.com · 514 points · 0 comments · 13h · bob</p>')
        contains(front, '<p class="t">2. <a href="s43.xhtml">A title</a></p><p class="m">1 point · 1 comment · 2m</p>')
    end)

    it("links a story to its article, its HN thread, Readeck and Karakeep", function()
        local s = page(digest({ story{} }), "s42.xhtml")
        contains(s, '<p class="links"><a href="https://example.com/a?b=1&amp;c=2">Article</a> · '
            .. '<a href="https://news.ycombinator.com/item?id=42">HN thread</a> · '
            .. '<a href="https://readeck.example/bookmarks/unread?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1%26c%3D2">'
            .. "Save to Readeck</a> · "
            .. '<a href="https://karakeep.example/dashboard/bookmarks?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1%26c%3D2">'
            .. "Save to Karakeep</a></p>")
    end)

    it("saves a text post's HN thread to Readeck and Karakeep, and shows its text", function()
        local s = page(digest({ story{ url = false, domain = false, text_html = "Ask<p>me" } }), "s42.xhtml")
        contains(s, '<p class="links"><a href="https://news.ycombinator.com/item?id=42">HN thread</a> · '
            .. '<a href="https://readeck.example/bookmarks/unread?url=https%3A%2F%2Fnews.ycombinator.com%2Fitem%3Fid%3D42">'
            .. "Save to Readeck</a> · "
            .. '<a href="https://karakeep.example/dashboard/bookmarks?url=https%3A%2F%2Fnews.ycombinator.com%2Fitem%3Fid%3D42">')
        contains(s, '<div class="text">Ask<p>me</p></div>')
    end)

    it("omits save links when instance URLs are not set", function()
        local book = render.digest{ feed = FEED, fetched_at = NOW, stories = { story{} } }
        local s = page(book, "s42.xhtml")
        assert.is_nil(s:match("Save to Readeck"))
        assert.is_nil(s:match("Save to Karakeep"))
    end)

    it("notes comments that are missing or failed to load", function()
        local function note(fields) return page(digest({ story(fields) }), "s42.xhtml"):match('<p class="note">(.-)</p>') end
        assert.equal("1 comment is not included in this snapshot.", note{ missing_count = 1 })
        assert.equal("148 comments are not included in this snapshot.", note{ missing_count = 148 })
        assert.equal("Comments couldn't be loaded.", note{ comments_failed = true })
        assert.is_nil(note{})
    end)

    it("renders comments as a flat list, indented by depth", function()
        local deep = comment{ id = 9, by = "z" }
        for id = 8, 3, -1 do deep = comment{ id = id, by = "z", reply_count = 1, replies = { deep } } end
        local top = comment{ id = 1, is_op = true, text_html = "<i>Hi", reply_count = 8, replies = {
            comment{ id = 2, by = false, text_html = false, time = NOW - 3 * 86400 }, deep } }
        local s = page(digest({ story{ comments = { top } } }), "s42.xhtml")
        contains(s, '<div class="c d0" id="c1"><p class="h"><b>alice</b> (OP) · 2h · 8 replies</p>'
            .. '<div class="b"><i>Hi</i></div></div>\n'
            .. '<div class="c d1" id="c2"><p class="h"><b>[deleted]</b> · 3d</p><div class="b"><p>[deleted]</p></div></div>\n'
            .. '<div class="c d1" id="c3"><p class="h"><b>z</b> · 2h</p>')
        contains(s, '<div class="c d6" id="c8">')
        contains(s, '<div class="c d6" id="c9">') -- depth 7 shares the last indent
        assert.equal(9, select(2, s:gsub('<div class="c ', "")))
    end)

    it("builds the table of contents: stories, then their top-level comments", function()
        local text = "Löwe " .. string.rep("wörd ", 20)
        local book = digest({
            story{ title = "First", comment_count = 2, comments = {
                comment{ id = 1, text_html = "<p>" .. text, reply_count = 1, replies = { comment{ id = 2 } } },
                comment{ id = 3, by = false, text_html = false, replies = { comment{ id = 4 } } },
            } },
            story{ id = 43, title = "Second", score = false, comment_count = false },
        })
        local first = book.toc[2]
        assert.same({ label = "Front page", href = "front.xhtml", children = {} }, book.toc[1])
        assert.equal("1. First — 514 pts · 2 comments", first.label)
        assert.equal("s42.xhtml", first.href)
        assert.same({ label = "alice · 1 reply: Löwe " .. string.rep("wörd ", 10) .. "wörd…", href = "s42.xhtml#c1",
            children = {} }, first.children[1])
        assert.equal("[deleted]: [deleted]", first.children[2].label)
        assert.same({ label = "2. Second", href = "s43.xhtml", children = {} }, book.toc[3])
    end)

    it("keeps short excerpts whole", function()
        local book = digest({ story{ comments = { comment{ text_html = "Short &amp; sweet" } } } })
        assert.equal("alice: Short & sweet", book.toc[2].children[1].label)
    end)

    it("cuts long excerpts back to the last whole word", function()
        local function excerpt(text)
            local book = digest({ story{ comments = { comment{ text_html = text } } } })
            return book.toc[2].children[1].label:match("^alice: (.*)$")
        end
        local sixty = "Löwen" .. string.rep(" wörd", 11)
        assert.equal(sixty .. "…", excerpt(sixty .. " more"))
        assert.equal("Löwen" .. string.rep(" wörd", 10) .. "…", excerpt(sixty .. "s more"))
        assert.equal(string.rep("x", 60) .. "…", excerpt(string.rep("x", 70)))
    end)
end)
