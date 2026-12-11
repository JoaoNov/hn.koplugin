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
        -- %s: instance base URL (no trailing slash), %s: percent-encoded article URL
        readeck_save = "%s/bookmarks/unread?url=%s",
        -- Karakeep has no official hello2-style URL yet; ?url= prefills when your instance supports it
        karakeep_save = "%s/dashboard/bookmarks?url=%s",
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
        readeck_base = "", -- e.g. https://readeck.example.com
        karakeep_base = "", -- e.g. https://karakeep.example.com
    },
}
