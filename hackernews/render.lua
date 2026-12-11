--[[
Renders the data model as the digest's XHTML pages, table of contents and stylesheet
(design §2.3, §5). The output is the book that epub.write packages.
]]
local config = require("hackernews/config")
local sanitize = require("hackernews/sanitize")

local render = {}

local MAX_INDENT = 6 -- reply depths with their own indentation; deeper replies share the last
local TOC_EXCERPT_CHARS = 60 -- length of the comment excerpts in the table of contents

local escape = sanitize.escape

local function plural(n, word, words)
    return n .. " " .. (n == 1 and word or words or word .. "s")
end

-- Age of `time` at `now`, e.g. "5m", "13h", "2d".
local function age(time, now)
    if not time then return nil end
    local minutes = math.max(0, math.floor((now - time) / 60))
    if minutes < 60 then return minutes .. "m" end
    if minutes < 24 * 60 then return math.floor(minutes / 60) .. "h" end
    return math.floor(minutes / (24 * 60)) .. "d"
end

-- Joins the parts that are present (neither nil nor false).
local function join(parts, separator)
    local present = {}
    for i = 1, table.maxn(parts) do
        if parts[i] then present[#present + 1] = parts[i] end
    end
    return table.concat(present, separator)
end

-- First characters of `text`, cut back to a word boundary, with an ellipsis if shortened.
local function excerpt(text, max_chars)
    local count = 0
    for start in text:gmatch("()[^\128-\191]") do -- first byte of each UTF-8 character
        count = count + 1
        if count > max_chars then
            -- Looks one byte past the cut, to keep a last word that ends right there.
            local words = text:sub(1, start):match("^(.*%S)%s")
            return (words or text:sub(1, start - 1)) .. "…"
        end
    end
    return text
end

local function percent_encode(text)
    return (text:gsub("[^%w%-._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function trim_base_url(base)
    if type(base) ~= "string" then return nil end
    base = base:match("^%s*(.-)%s*$")
    if base == "" then return nil end
    return (base:gsub("/+$", ""))
end

local function add_readeck_save_link(links, base, target_url)
    base = trim_base_url(base)
    if not base then return end
    local href = config.links.readeck_save:format(
        base,
        percent_encode(target_url),
        percent_encode(config.readeck_tag))
    links[#links + 1] = '<a href="' .. escape(href) .. '">Save to Readeck</a>'
end

-- "arstechnica.com · 514 points · 618 comments · 13h · nickindge", escaped.
local function story_stats(story, now)
    return escape(join({
        story.domain,
        story.score and plural(story.score, "point"),
        story.comment_count and plural(story.comment_count, "comment"),
        age(story.time, now),
        story.by,
    }, " · "))
end

local function page(title, body)
    return table.concat({
        '<?xml version="1.0" encoding="utf-8"?>\n',
        '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">\n',
        '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en">\n',
        "<head><title>", escape(title), "</title>",
        '<link rel="stylesheet" type="text/css" href="style.css"/></head>\n',
        "<body>\n", body, "\n</body>\n</html>\n",
    })
end

local function story_href(story)
    return "s" .. story.id .. ".xhtml"
end

local function front_page(heading, subtitle, stories, now)
    local rows = {
        '<h1 class="title">' .. escape(heading) .. "</h1>",
        '<p class="m">' .. escape(subtitle) .. "</p>",
    }
    for rank, story in ipairs(stories) do
        rows[#rows + 1] = table.concat({
            '<div class="row"><p class="t">', rank, '. <a href="', story_href(story), '">',
            escape(story.title), '</a></p><p class="m">', story_stats(story, now), "</p></div>",
        })
    end
    return page(heading, table.concat(rows, "\n"))
end

-- Appends a comment and its replies to `out`, as a flat list in reading order.
local function render_comment(comment, depth, now, out)
    local header = join({
        "<b>" .. escape(comment.by or "[deleted]") .. "</b>" .. (comment.is_op and " (OP)" or ""),
        age(comment.time, now),
        depth == 0 and comment.reply_count > 0 and plural(comment.reply_count, "reply", "replies"),
    }, " · ")
    local body = comment.text_html and sanitize.fragment(comment.text_html) or "<p>[deleted]</p>"
    out[#out + 1] = table.concat({
        '<div class="c d', math.min(depth, MAX_INDENT), '" id="c', comment.id, '">',
        '<p class="h">', header, '</p><div class="b">', body, "</div></div>",
    })
    for _, reply in ipairs(comment.replies) do
        render_comment(reply, depth + 1, now, out)
    end
end

local function story_page(story, now, readeck_base)
    local links = {}
    if story.url then
        links[#links + 1] = '<a href="' .. escape(story.url) .. '">Article</a>'
    end
    local thread_url = config.links.hn_item:format(story.id)
    links[#links + 1] = '<a href="' .. escape(thread_url) .. '">HN thread</a>'
    add_readeck_save_link(links, readeck_base, story.url or thread_url)

    local out = {
        '<h1 class="title">' .. escape(story.title) .. "</h1>",
        '<p class="m">' .. story_stats(story, now) .. "</p>",
        '<p class="links">' .. table.concat(links, " · ") .. "</p>",
    }
    if story.article_html then
        out[#out + 1] = '<div class="article">' .. story.article_html .. "</div>"
    end
    if story.text_html then
        out[#out + 1] = '<div class="text">' .. sanitize.fragment(story.text_html) .. "</div>"
    end
    if story.comments_failed then
        out[#out + 1] = [[<p class="note">Comments couldn't be loaded.</p>]]
    elseif story.missing_count > 0 then
        out[#out + 1] = '<p class="note">' .. plural(story.missing_count, "comment")
            .. (story.missing_count == 1 and " is" or " are") .. " not included in this snapshot.</p>"
    end
    for _, comment in ipairs(story.comments) do
        render_comment(comment, 0, now, out)
    end
    return page(story.title, table.concat(out, "\n"))
end

-- Level 1: the front page and the stories; level 2: each story's top-level comments.
local function table_of_contents(stories)
    local toc = { { label = "Front page", href = "front.xhtml", children = {} } }
    for rank, story in ipairs(stories) do
        local children = {}
        for _, comment in ipairs(story.comments) do
            local text = comment.text_html and sanitize.plain(comment.text_html) or ""
            children[#children + 1] = {
                label = join({
                    comment.by or "[deleted]",
                    comment.reply_count > 0 and plural(comment.reply_count, "reply", "replies"),
                }, " · ") .. ": " .. excerpt(text ~= "" and text or "[deleted]", TOC_EXCERPT_CHARS),
                href = story_href(story) .. "#c" .. comment.id,
                children = {},
            }
        end
        local stats = join({
            story.score and story.score .. " pts",
            story.comment_count and plural(story.comment_count, "comment"),
        }, " · ")
        toc[#toc + 1] = {
            label = rank .. ". " .. story.title .. (stats ~= "" and " — " .. stats or ""),
            href = story_href(story),
            children = children,
        }
    end
    return toc
end

-- Reply levels: each indented a step further, with a line on its left.
local function reply_indents()
    local rules = {}
    for depth = 1, MAX_INDENT do
        rules[depth] = string.format(
            ".d%d { margin-left: %.1fem; padding-left: 0.4em; border-left: 1px solid #999; }\n", depth, 0.8 * depth)
    end
    return table.concat(rules)
end

local CSS = [[
h1.title { font-size: 1.3em; margin: 0 0 0.3em 0; }
p { margin: 0.3em 0; }
.t, .m, .h, .links, .note, .article { text-indent: 0; }
.article { margin: 0.8em 0 1.2em 0; }
.m, .h { font-size: 0.85em; }
.links { font-size: 0.9em; }
.note { font-size: 0.9em; font-style: italic; }
.row { margin: 0 0 0.8em 0; }
.row p { margin: 0; }
.c { margin-top: 0.8em; }
.c p.h { margin: 0 0 0.1em 0; }
.d0 { margin-top: 1.4em; padding-top: 0.4em; border-top: 1px solid #999; }
]] .. reply_indents() .. [[
pre { white-space: pre-wrap; font-size: 0.85em; }
]]

--- Renders a digest of `stories` (Story list) from `feed` ({id, name}) fetched at
-- `fetched_at` (seconds since the epoch; shown in local time).
-- Returns the book: {title, identifier, date, pages = {{href, xhtml}}, toc, css},
-- where toc entries are {label, href, children}.
function render.digest(args)
    local feed, fetched_at, stories = args.feed, args.fetched_at, args.stories
    local readeck_base = args.readeck_base
    local heading = "HN " .. feed.name
    local when = os.date("%a %d %b %Y, %H:%M", fetched_at)
    local pages = { {
        href = "front.xhtml",
        xhtml = front_page(heading, plural(#stories, "story", "stories") .. " · fetched " .. when,
            stories, fetched_at),
    } }
    for _, story in ipairs(stories) do
        pages[#pages + 1] = { href = story_href(story), xhtml = story_page(story, fetched_at, readeck_base) }
    end
    return {
        title = heading .. " — " .. when,
        identifier = "hn-" .. feed.id .. "-" .. os.date("%Y%m%dT%H%M", fetched_at),
        date = os.date("%Y-%m-%d", fetched_at),
        pages = pages,
        toc = table_of_contents(stories),
        css = CSS,
    }
end

return render
