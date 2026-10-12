-- External endpoints, the feeds on offer and setting defaults.
-- The only place that names external services.
return {
    -- API requests (design D3–D5)
    endpoints = {
        feed = "https://hacker-news.firebaseio.com/v0/%sstories.json", -- %s: feed id
        item = "https://hacker-news.firebaseio.com/v0/item/%d.json",
        thread = "https://hn.algolia.com/api/v1/items/%d",
    },
    -- Links written into the digest (design D6)
    links = {
        hn_item = "https://news.ycombinator.com/item?id=%d",
        instapaper_save = "https://www.instapaper.com/hello2?url=%s", -- %s: percent-encoded URL
    },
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
    },
}
