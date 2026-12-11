--[[
During a digest refresh: batch-submit article URLs to Readeck, wait for extraction,
attach HTML to stories, delete temporary bookmarks.
]]
local logger = require("logger")
local readeck = require("hackernews/readeck")
local sanitize = require("hackernews/sanitize")

local embed = {}

--- Poll Readeck; set story.article_html where extraction succeeds.
function embed.fetch_articles(client, stories, ctx, args)
    local jobs = {}
    for _, story in ipairs(stories) do
        local uid = ctx.uid_by_story_id[story.id]
        if uid then
            jobs[#jobs + 1] = { story = story, uid = uid, started = os.time() }
        end
    end
    if #jobs == 0 then return end

    local global_deadline = args.now + args.global_timeout_sec
    while #jobs > 0 and os.time() < global_deadline do
        if args.progress then
            args.progress(#jobs)
        end
        local pending = {}
        for _, job in ipairs(jobs) do
            if os.time() - job.started > args.article_timeout_sec then
                -- timed out; drop job
            else
                local state, err = readeck.state(client, job.uid)
                if err == args.cancelled then return args.cancelled end
                if state == "loaded" then
                    local html, aerr = readeck.article(client, job.uid)
                    if aerr == args.cancelled then return args.cancelled end
                    if html then
                        job.story.article_html = readeck.prepare_article_html(html, client.base)
                    end
                elseif state == "error" then
                    -- skip
                else
                    pending[#pending + 1] = job
                end
            end
        end
        jobs = pending
        if #jobs > 0 then
            if args.wait then
                local waited = args.wait(args.poll_interval_sec or 2)
                if waited == args.cancelled then return args.cancelled end
            else
                require("socket").sleep(args.poll_interval_sec or 2)
            end
        end
    end
end

function embed.delete_all(client, uid_list)
    for _, uid in ipairs(uid_list or {}) do
        readeck.delete(client, uid)
    end
end

--- On item load: queue a Readeck job for link posts (called before the Algolia thread fetch).
function embed.queue_from_item(ctx, item)
    if not ctx or type(item) ~= "table" then return end
    local url = sanitize.http_url(item.url)
    local id = item.id
    if not url or type(id) ~= "number" then return end
    if ctx.uid_by_story_id[id] then return end
    local uid, err = readeck.create(ctx.client, url, { ctx.temp_label })
    if not uid then
        logger.warn("HackerNews: Readeck create failed for", url, err)
        return err
    end
    if uid then
        ctx.uid_list[#ctx.uid_list + 1] = uid
        ctx.uid_by_story_id[id] = uid
    end
end

return embed