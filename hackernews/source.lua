--[[
Requests to the HN APIs (design D3–D5). Each method returns the decoded JSON value, or
nil and the error from `fetch` (passed on unchanged) or from decoding.
]]
local config = require("hackernews/config")

local source = {}

local Source = {}
Source.__index = Source

--- `fetch(url)` returns the response body, or nil and an error.
-- `json_decode(text)` returns the decoded value, or nil and an error.
function source.new(args)
    return setmetatable({ fetch = args.fetch, json_decode = args.json_decode }, Source)
end

local function get(self, url)
    local body, err = self.fetch(url)
    if not body then return nil, err end
    local value, decode_err = self.json_decode(body)
    if value == nil then return nil, "invalid JSON: " .. tostring(decode_err) end
    return value
end

--- Ids of a feed's stories, in HN's order (Firebase).
function Source:feed(feed_id)
    return get(self, config.endpoints.feed:format(feed_id))
end

--- A story's item: metadata and the ranked ids of its top-level comments (Firebase).
function Source:item(id)
    return get(self, config.endpoints.item:format(id))
end

--- A story's whole comment tree in one response (Algolia).
function Source:thread(id)
    return get(self, config.endpoints.thread:format(id))
end

return source
