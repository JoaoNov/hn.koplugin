--[[
Turns decoded API responses into the digest's data model (design §3.1, §4.1).
The only module that knows the responses' field names: Firebase items and Algolia threads.

Every field is optional. A value that's missing or of an unexpected type counts as
absent; that includes JSON null, which decoders return as a sentinel value.

    Story   = {id, title, url, domain, by, time, score, comment_count, text_html,
               comments, missing_count, comments_failed}
    Comment = {id, by, time, text_html, is_op, reply_count, replies}

`url` is an http(s) URL or nil; `time` is in seconds since the epoch.
]]
local sanitize = require("hackernews/sanitize")

local model = {}

local function string_or_nil(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function number_or_nil(value)
    return type(value) == "number" and value or nil
end

local function list(value)
    return type(value) == "table" and value or {}
end

local function domain_of(url)
    local host = url and url:match("^%a[%w+.-]*://([^/?#]*)")
    host = host and host:gsub("^.*@", ""):gsub(":%d*$", ""):lower()
    return string_or_nil(host and host:gsub("^www%.", ""))
end

--- Story ids from a feed list, at most `count` of them.
function model.story_ids(feed, count)
    local ids = {}
    for _, id in ipairs(list(feed)) do
        if #ids == count then break end
        if number_or_nil(id) then ids[#ids + 1] = id end
    end
    return ids
end

--- Whether a story item says it has comments, so its thread is worth loading.
function model.has_comments(item)
    return type(item) == "table" and (number_or_nil(item.descendants) or 0) > 0
end

-- Algolia thread node → Comment, or nil if it has neither text nor replies (or no id).
local function comment(node, story_author)
    if type(node) ~= "table" or not number_or_nil(node.id) then return nil end
    local replies, reply_count = {}, 0
    for _, child in ipairs(list(node.children)) do
        local reply = comment(child, story_author)
        if reply then
            replies[#replies + 1] = reply
            reply_count = reply_count + 1 + reply.reply_count
        end
    end
    local text = string_or_nil(node.text)
    if not text and #replies == 0 then return nil end
    local author = string_or_nil(node.author)
    return {
        id = node.id,
        by = author,
        time = number_or_nil(node.created_at_i),
        text_html = text,
        is_op = author ~= nil and author == story_author,
        reply_count = reply_count,
        replies = replies,
    }
end

-- Top-level comments: those HN ranks (in `kids`) in its order, then any it doesn't
-- list yet (posted after the item was fetched) in the order received.
local function top_level_comments(kids, nodes, story_author)
    local rank = {}
    for i, id in ipairs(kids) do
        rank[id] = rank[id] or i
    end
    local ranked, unranked = {}, {}
    for _, node in ipairs(nodes) do
        local c = comment(node, story_author)
        if c then
            table.insert(rank[c.id] and ranked or unranked, c)
        end
    end
    table.sort(ranked, function(a, b) return rank[a.id] < rank[b.id] end)
    for _, c in ipairs(unranked) do
        ranked[#ranked + 1] = c
    end
    return ranked
end

--- Builds a Story from a Firebase item and its Algolia thread.
-- `thread` is nil when the story has no comments or loading them failed; `thread_failed`
-- tells the two apart. Returns nil for deleted, dead or unusable items.
function model.story(item, thread, thread_failed)
    if type(item) ~= "table" or item.deleted == true or item.dead == true
            or not number_or_nil(item.id) then
        return nil
    end
    local author = string_or_nil(item.by)
    local comments = {}
    if type(thread) == "table" then
        comments = top_level_comments(list(item.kids), list(thread.children), author)
    end
    local rendered = 0
    for _, c in ipairs(comments) do
        rendered = rendered + 1 + c.reply_count
    end
    local comment_count = number_or_nil(item.descendants)
    local url = sanitize.http_url(item.url)
    return {
        id = item.id,
        title = string_or_nil(item.title) or "(untitled)",
        url = url,
        domain = domain_of(url),
        by = author,
        time = number_or_nil(item.time),
        score = number_or_nil(item.score),
        comment_count = comment_count,
        text_html = string_or_nil(item.text),
        comments = comments,
        missing_count = thread_failed and 0 or math.max(0, (comment_count or 0) - rendered),
        comments_failed = thread_failed == true,
    }
end

return model
