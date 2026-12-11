--[[
Readeck HTTP API (Bearer token): create bookmarks, poll state, fetch article HTML, delete.
]]
local rapidjson = require("rapidjson")

local readeck = {}

local function trim(s)
    return type(s) == "string" and s:match("^%s*(.-)%s*$") or ""
end

local function percent_decode(s)
    if type(s) ~= "string" then return nil end
    return (s:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

--- URL to send to Readeck API: the link itself, or the `url=` target inside our save-page link.
function readeck.save_target_url(link_url, base)
    if type(link_url) ~= "string" or link_url:match("^https?://") == nil then return nil end
    base = trim(base):gsub("/+$", "")
    local link_lower = link_url:lower()
    local base_lower = base ~= "" and base:lower() or nil
    local is_readeck_page = base_lower
        and #link_lower >= #base_lower
        and link_lower:sub(1, #base_lower) == base_lower
        and link_lower:find("/bookmarks", 1, true)
    if is_readeck_page then
        local query = link_url:match("%?([^#]*)") or ""
        for pair in query:gmatch("[^&]+") do
            local key, value = pair:match("^([^=]+)=(.*)$")
            if key == "url" and value ~= "" then
                return percent_decode(value)
            end
        end
        return nil
    end
    return link_url
end

local function header_value(headers, name)
    if type(headers) ~= "table" then return nil end
    local v = headers[name] or headers[name:lower()]
    if type(v) == "table" then v = v[1] end
    return v
end

local function uid_from_headers(headers)
    local uid = header_value(headers, "bookmark-id")
    if uid and uid ~= "" then return uid end
    local loc = header_value(headers, "location")
    if type(loc) == "string" then
        return loc:match("/api/bookmarks/([^/%?#]+)")
    end
end

--- `http(method, url, body_string?)` → code, headers, response_body, err
function readeck.client(args)
    return {
        base = trim(args.base):gsub("/+$", ""),
        token = trim(args.token),
        http = args.http,
        decode = args.json_decode or rapidjson.decode,
    }
end

local function authed_request(client, method, path, body_tbl, accept)
    if client.base == "" or client.token == "" then
        return nil, nil, nil, "Readeck is not configured"
    end
    local body_str
    local headers = {
        ["Authorization"] = "Bearer " .. client.token,
        ["Accept"] = accept or "application/json",
    }
    if body_tbl ~= nil then
        body_str = rapidjson.encode(body_tbl)
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#body_str)
    end
    return client.http(method, client.base .. path, body_str, headers)
end

--- POST /api/bookmarks → uid, or nil and error.
function readeck.create(client, url, labels)
    url = trim(url)
    if url == "" then return nil, "empty url" end
    local code, headers, _, err = authed_request(client, "POST", "/api/bookmarks", {
        url = url,
        labels = labels or {},
    })
    if err then return nil, err end
    if code ~= 200 and code ~= 201 and code ~= 202 then
        return nil, ("HTTP %s"):format(tostring(code))
    end
    local uid = uid_from_headers(headers)
    if not uid or uid == "" then return nil, "missing bookmark id" end
    return uid
end

local function parse_state(data)
    if type(data) ~= "table" then return nil, "invalid JSON" end
    if data.loaded == true then return "loaded" end
    local state = data.state
    if type(state) == "number" then
        if state == 0 then return "loaded" end
        if state == 1 then return "error" end
        if state == 2 then return "loading" end
    end
    if type(state) == "string" then return state end
    return nil, "unknown state"
end

--- GET /api/bookmarks/{uid} → state name ("loading", "loaded", "error"), or nil, err.
function readeck.state(client, uid)
    local code, _, body, err = authed_request(client, "GET", "/api/bookmarks/" .. uid, nil)
    if err then return nil, err end
    if code ~= 200 then return nil, ("HTTP %s"):format(tostring(code)) end
    return parse_state(client.decode(body))
end

--- GET /api/bookmarks/{uid}/article → HTML body, or nil, err.
function readeck.article(client, uid)
    local code, _, body, err = authed_request(client, "GET", "/api/bookmarks/" .. uid .. "/article", nil, "text/html")
    if err then return nil, err end
    if code ~= 200 then return nil, ("HTTP %s"):format(tostring(code)) end
    if body == "" then return nil, "empty article" end
    return body
end

--- DELETE /api/bookmarks/{uid}
function readeck.delete(client, uid)
    local code, _, _, err = authed_request(client, "DELETE", "/api/bookmarks/" .. uid, nil)
    if err then return nil, err end
    if code ~= 204 and code ~= 200 then
        return nil, ("HTTP %s"):format(tostring(code))
    end
    return true
end

--- POST a link bookmark (link popup). Returns true, or nil and an error string.
function readeck.save(args)
    local client = readeck.client{
        base = args.base,
        token = args.token,
        http = function(method, url, body_str, headers)
            local request = {
                method = method,
                url = url,
                headers = headers or {},
            }
            if body_str then
                request.headers["Content-Length"] = tostring(#body_str)
                request.source = require("ltn12").source.string(body_str)
            end
            local sink = {}
            request.sink = require("ltn12").sink.table(sink)
            local code, resp_headers = require("socket").skip(1, args.http_request(request))
            return code, resp_headers, table.concat(sink), nil
        end,
    }
    local _, err = readeck.create(client, args.url, args.labels)
    if err then return nil, err end
    return true
end

--- Root-relative URLs in Readeck article HTML → absolute; drop script/style blocks.
function readeck.prepare_article_html(html, base)
    base = trim(base):gsub("/+$", "")
    if base == "" or type(html) ~= "string" or html == "" then return nil end
    html = html:gsub("<script[%s>].-</script>", "")
    html = html:gsub("<style[%s>].-</style>", "")
    html = html:gsub('(%s)(src=")/', "%1src=\"" .. base .. "/")
    html = html:gsub("(%s)(src=')/", "%1src='" .. base .. "/")
    html = html:gsub('(%s)(href=")/', "%1href=\"" .. base .. "/")
    html = html:gsub("(%s)(href=')/", "%1href='" .. base .. "/")
    return html
end

return readeck