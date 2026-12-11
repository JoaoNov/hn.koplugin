--[[
The refresh use case (design §4): load a feed's stories and their comments, render them,
and save the digest.
]]
local epub = require("hackernews/epub")
local model = require("hackernews/model")
local render = require("hackernews/render")

local digest = {}

--- The error a cancelled `fetch` returns; it stops the refresh.
digest.CANCELLED = setmetatable({}, { __tostring = function() return "cancelled" end })

-- Loads a story and its comments. Returns the Story; or nil if it's deleted or dead;
-- or nil and an error if its item couldn't be loaded or the user cancelled.
-- Comments that fail to load leave the story in, marked as such.
local function load_story(source, id)
    local item, err = source:item(id)
    if not item then return nil, err end
    local thread, thread_err
    if model.has_comments(item) then
        thread, thread_err = source:thread(id)
        if thread_err == digest.CANCELLED then return nil, thread_err end
    end
    return model.story(item, thread, thread_err ~= nil)
end

--- Builds a digest of a feed and saves it in the library.
-- args:
--   source, library: from source.new and library.new
--   new_zip_writer: passed to epub.write
--   feed: {id, name}; count: number of stories wanted
--   fetched_at: the refresh time, in seconds since the epoch
--   progress(i, n): called before loading story i of n
-- Returns {path, story_count, requested_count}, or nil and an error: digest.CANCELLED if
-- the user cancelled. Nothing is written unless it succeeds.
function digest.build(args)
    local feed, feed_err = args.source:feed(args.feed.id)
    if feed_err == digest.CANCELLED then return nil, feed_err end
    if not feed then return nil, "Couldn't load the story list: " .. tostring(feed_err) end

    local ids = model.story_ids(feed, args.count)
    local stories, last_err = {}, nil
    for i, id in ipairs(ids) do
        args.progress(i, #ids)
        local story, err = load_story(args.source, id)
        if err == digest.CANCELLED then return nil, err end
        if story then
            stories[#stories + 1] = story
        end
        last_err = err or last_err
    end
    if #stories == 0 then
        return nil, "Couldn't load any stories" .. (last_err and ": " .. tostring(last_err) or "")
    end

    local book = render.digest{
        feed = args.feed,
        fetched_at = args.fetched_at,
        stories = stories,
        readeck_base = args.readeck_base,
    }
    local path, save_err = args.library:save(args.feed.name, args.fetched_at, function(temp_path)
        return epub.write(args.new_zip_writer, temp_path, book)
    end)
    if not path then
        return nil, "Couldn't save the digest: " .. tostring(save_err)
    end
    return { path = path, story_count = #stories, requested_count = #ids }
end

return digest
