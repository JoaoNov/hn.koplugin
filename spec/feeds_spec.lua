local feeds = require("hackernews/feeds")

describe("feeds", function()
    it("defaults to top when nothing is stored", function()
        assert.same({ "top" }, feeds.resolve_enabled_ids(nil, nil))
    end)

    it("migrates the legacy single-feed setting", function()
        assert.same({ "best" }, feeds.resolve_enabled_ids(nil, "best"))
    end)

    it("keeps only known feed ids in menu order", function()
        assert.same({ "top", "new" }, feeds.resolve_enabled_ids({ "bogus", "top", "new" }, nil))
    end)

    it("toggle off leaves other feeds and never empties the set", function()
        assert.same({ "top" }, feeds.set_enabled({ "top", "best" }, nil, "best", false))
        assert.same({ "top" }, feeds.set_enabled({ "top" }, nil, "top", false))
    end)

    it("toggle on adds a feed", function()
        assert.same({ "top", "ask" }, feeds.set_enabled({ "top" }, nil, "ask", true))
    end)
end)