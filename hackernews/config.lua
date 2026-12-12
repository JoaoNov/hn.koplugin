-- External endpoints, the feeds on offer and setting defaults.
-- The only place that names external services.
return {
    default_digest_subdir = "_hackernews",
    -- API requests (design D3–D5)
    endpoints = {
        feed = "https://hacker-news.firebaseio.com/v0/%sstories.json", -- %s: feed id
        item = "https://hacker-news.firebaseio.com/v0/item/%d.json",
        thread = "https://hn.algolia.com/api/v1/items/%d",
    },
    -- Links written into the digest (design D6)
    links = {
        hn_item = "https://news.ycombinator.com/item?id=%d",
    },
    readeck_tag = "hacker-news",
    readeck_temp_tag = "hn-temp",
    readeck_article_timeout_sec = 45,
    readeck_refresh_timeout_sec = 15 * 60,
    readeck_poll_interval_sec = 2,
    -- In menu order (design D7)
    feeds = {
        { id = "top", name = "Top" },
        { id = "best", name = "Best" },
        { id = "new", name = "New" },
        { id = "ask", name = "Ask" },
        { id = "show", name = "Show" },
    },
    defaults = {
        feed = "top",
        count = 30, -- stories per digest
        keep = 10, -- digests kept, across all feeds
        digest_dir = "", -- empty: DataStorage/.../_hackernews
        readeck_base = "", -- e.g. https://readeck.example.com
        readeck_api_token = "", -- optional: label-aware save from the link popup on the device
        readeck_embed = true, -- fetch articles via Readeck during refresh (needs API token)
    },
}
