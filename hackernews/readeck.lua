--[[
POST /api/bookmarks on a Readeck instance (Bearer token). Used from the link popup when
an API token is configured; the EPUB save link stays a plain https URL for QR use.
]]
local rapidjson = require("rapidjson")

local readeck = {}

local function trim(s)
    return type(s) == "string" and s:match("^%s*(.-)%s*$") or ""
end

--- POST a link bookmark. args: base, token, url, labels (array of strings).
-- `http_request` is called like socket.http (method, url, headers, source, ...).
-- Returns true, or nil and an error string.
function readeck.save(args)
    local base = trim(args.base):gsub("/+$", "")
    local token = trim(args.token)
    local url = trim(args.url)
    if base == "" or token == "" or url == "" then
        return nil, "Readeck is not configured"
    end
    local body = rapidjson.encode({
        url = url,
        labels = args.labels or {},
    })
    local sink = {}
    local request = {
        method = "POST",
        url = base .. "/api/bookmarks",
        headers = {
            ["Content-Type"] = "application/json",
            ["Authorization"] = "Bearer " .. token,
            ["Content-Length"] = #body,
        },
        source = require("ltn12").source.string(body),
        sink = require("ltn12").sink.table(sink),
    }
    local code, headers = require("socket").skip(1, args.http_request(request))
    if not headers then return nil, tostring(code) end
    if code ~= 200 and code ~= 201 then
        return nil, ("HTTP %s"):format(tostring(code))
    end
    return true
end

return readeck