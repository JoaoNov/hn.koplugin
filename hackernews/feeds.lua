-- Which HN feeds are enabled for refresh (settings + legacy single-feed migration).
local config = require("hackernews/config")

local feeds = {}

function feeds.find(id)
    for _, feed in ipairs(config.feeds) do
        if feed.id == id then return feed end
    end
end

--- Feed ids to refresh, in menu order. Falls back to legacy `feed` or default top.
function feeds.resolve_enabled_ids(feeds_enabled, legacy_feed_id)
    local ids = {}
    if type(feeds_enabled) == "table" then
        for _, id in ipairs(feeds_enabled) do
            if feeds.find(id) then
                ids[#ids + 1] = id
            end
        end
    end
    if #ids == 0 and legacy_feed_id and feeds.find(legacy_feed_id) then
        return { legacy_feed_id }
    end
    if #ids == 0 then
        return { config.defaults.feed }
    end
    return ids
end

function feeds.enabled_list(feeds_enabled, legacy_feed_id)
    local out = {}
    for _, id in ipairs(feeds.resolve_enabled_ids(feeds_enabled, legacy_feed_id)) do
        out[#out + 1] = feeds.find(id)
    end
    return out
end

function feeds.is_enabled(feeds_enabled, legacy_feed_id, feed_id)
    for _, id in ipairs(feeds.resolve_enabled_ids(feeds_enabled, legacy_feed_id)) do
        if id == feed_id then return true end
    end
    return false
end

--- Toggle one feed; always keeps at least one feed enabled.
function feeds.set_enabled(feeds_enabled, legacy_feed_id, feed_id, enabled)
    if not feeds.find(feed_id) then
        return feeds.resolve_enabled_ids(feeds_enabled, legacy_feed_id)
    end
    local on = {}
    for _, id in ipairs(feeds.resolve_enabled_ids(feeds_enabled, legacy_feed_id)) do
        on[id] = true
    end
    if enabled then
        on[feed_id] = true
    else
        on[feed_id] = nil
    end
    local ids = {}
    for _, feed in ipairs(config.feeds) do
        if on[feed.id] then
            ids[#ids + 1] = feed.id
        end
    end
    if #ids == 0 then
        ids[1] = feed_id
    end
    return ids
end

function feeds.summary_names(feed_objects)
    local names = {}
    for _, feed in ipairs(feed_objects) do
        names[#names + 1] = feed.name
    end
    return table.concat(names, ", ")
end

return feeds