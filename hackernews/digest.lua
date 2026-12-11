--[[
The refresh use case (design §4): load a feed's stories and their comments, render them,
and save the digest.
]]
local embed = require("hackernews/readeck_embed")
local epub = require("hackernews/epub")
local model = require("hackernews/model")
local render = require("hackernews/render")

local digest = {}

--- The error a cancelled `fetch` returns; it stops the refresh.
digest.CANCELLED = setmetatable({}, { __tostring = function() return "cancelled" end })

-- Loads a story and its comments. Returns the Story; or nil if it's deleted or dead;
-- or nil and an error if its item couldn't be loaded or the user cancelled.
local function load_story(source, id, readeck_ctx)
    local item, err = source:item(id)
    if not item then return nil, err end
    local queue_err = embed.queue_from_item(readeck_ctx, item)
    if queue_err == digest.CANCELLED then return nil, queue_err end
    local thread, thread_err
    if model.has_comments(item) then
        thread, thread_err = source:thread(id)
        if thread_err == digest.CANCELLED then return nil, thread_err end
    end
    return model.story(item, thread, thread_err ~= nil)
end

local function cleanup_readeck(readeck_ctx)
    if not readeck_ctx then return end
    embed.delete_all(readeck_ctx.client, readeck_ctx.uid_list)
end

--- Builds a digest of a feed and saves it in the library.
function digest.build(args)
    local readeck_ctx
    if args.readeck_embed then
        readeck_ctx = {
            client = args.readeck_embed.client,
            temp_label = args.readeck_embed.temp_label,
            uid_list = {},
            uid_by_story_id = {},
        }
    end

    local function finish(a, b)
        if args.readeck_embed and args.readeck_embed.before_cleanup then
            args.readeck_embed.before_cleanup()
        end
        cleanup_readeck(readeck_ctx)
        return a, b
    end

    local feed, feed_err = args.source:feed(args.feed.id)
    if feed_err == digest.CANCELLED then return finish(nil, feed_err) end
    if not feed then return finish(nil, "Couldn't load the story list: " .. tostring(feed_err)) end

    local ids = model.story_ids(feed, args.count)
    local stories, last_err = {}, nil
    for i, id in ipairs(ids) do
        args.progress(i, #ids)
        local story, err = load_story(args.source, id, readeck_ctx)
        if err == digest.CANCELLED then return finish(nil, err) end
        if story then
            stories[#stories + 1] = story
        end
        last_err = err or last_err
    end
    if #stories == 0 then
        return finish(nil, "Couldn't load any stories" .. (last_err and ": " .. tostring(last_err) or ""))
    end

    if readeck_ctx and #readeck_ctx.uid_list > 0 then
        local embed_err = embed.fetch_articles(readeck_ctx.client, stories, readeck_ctx, {
            now = args.fetched_at,
            article_timeout_sec = args.readeck_embed.article_timeout_sec,
            global_timeout_sec = args.readeck_embed.global_timeout_sec,
            poll_interval_sec = args.readeck_embed.poll_interval_sec,
            cancelled = digest.CANCELLED,
            wait = args.readeck_embed.wait,
            progress = args.readeck_embed.progress_waiting,
        })
        if embed_err == digest.CANCELLED then return finish(nil, embed_err) end
    end

    local book = render.digest{
        feed = args.feed,
        fetched_at = args.fetched_at,
        stories = stories,
    }
    local path, save_err = args.library:save(args.feed.name, args.fetched_at, function(temp_path)
        return epub.write(args.new_zip_writer, temp_path, book)
    end)
    if not path then
        return finish(nil, "Couldn't save the digest: " .. tostring(save_err))
    end
    local article_count = 0
    for _, story in ipairs(stories) do
        if story.article_html then article_count = article_count + 1 end
    end
    return finish({
        path = path,
        story_count = #stories,
        requested_count = #ids,
        article_count = article_count,
    })
end

return digest