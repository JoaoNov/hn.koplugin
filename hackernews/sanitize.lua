--[[
Makes untrusted HTML (story and comment text) safe to put in an XHTML document.

It makes no assumptions about the markup it is given. An allowlist decides what survives:
paragraphs, line breaks, preformatted text, emphasis, code, and links to http(s) URLs.
Other tags are dropped but their text is kept; script and style elements are dropped
with their content. Character references are decoded and the text escaped again, so the
output uses XML's own entities only and is always well-formed.
]]
local entities = require("hackernews/entities")

local sanitize = {}

-- Opening one of these closes every open element first, so blocks never nest.
local BLOCKS = { p = true, pre = true }
local INLINES = { i = true, em = true, b = true, strong = true, code = true }
-- Not markup: skipped together with their content.
local RAW_TEXT = { script = true, style = true }

local function is_xml_char(code)
    return code == 0x9 or code == 0xA or code == 0xD
        or (code >= 0x20 and code <= 0xD7FF)
        or (code >= 0xE000 and code <= 0xFFFD)
        or (code >= 0x10000 and code <= 0x10FFFF)
end

-- UTF-8 encoding of a code point; U+FFFD for anything XML can't contain.
local function utf8_char(code)
    if not is_xml_char(code) then code = 0xFFFD end
    local floor = math.floor
    if code < 0x80 then
        return string.char(code)
    elseif code < 0x800 then
        return string.char(0xC0 + floor(code / 0x40), 0x80 + code % 0x40)
    elseif code < 0x10000 then
        return string.char(0xE0 + floor(code / 0x1000), 0x80 + floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
    end
    return string.char(0xF0 + floor(code / 0x40000), 0x80 + floor(code / 0x1000) % 0x40,
        0x80 + floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

-- Character reference "&<ref><semicolon>" → text, or nil to leave it as written.
local function decode_reference(ref, semicolon)
    local hex, decimal = ref:match("^#[xX](%x+)$"), ref:match("^#(%d+)$")
    local code = hex and tonumber(hex, 16) or decimal and tonumber(decimal)
    if not code and semicolon == ";" then
        code = entities[ref]
    end
    return code and utf8_char(code)
end

local function decode(text)
    return (text:gsub("&(#?%w+)(;?)", decode_reference))
end

-- Reads a start tag's attributes, from just after its name. Returns them (names in lower
-- case, values decoded) and the position after the closing ">", or nil if the input ends first.
local function read_attributes(html, pos)
    local attributes = {}
    while true do
        pos = html:match("^[%s/]*()", pos)
        local c = html:sub(pos, pos)
        if c == "" then return nil end
        if c == ">" then return attributes, pos + 1 end
        local name
        name, pos = html:match("^([^%s/>][^%s/>=]*)()", pos)
        local value = ""
        local equals = html:match("^%s*()", pos)
        if html:sub(equals, equals) == "=" then
            pos = html:match("^%s*()", equals + 1)
            local quote = html:sub(pos, pos)
            if quote == '"' or quote == "'" then
                local close = html:find(quote, pos + 1, true)
                if not close then return nil end
                value, pos = html:sub(pos + 1, close - 1), close + 1
            else
                value, pos = html:match("^([^%s>]*)()", pos)
            end
        end
        name = name:lower()
        if attributes[name] == nil then -- the first one wins, as in browsers
            attributes[name] = decode(value)
        end
    end
end

-- Walks through `html`, calling on.text(text), on.start_tag(name, attributes) and
-- on.end_tag(name). Text comes with character references decoded. Comments, doctypes,
-- processing instructions and a tag cut off by the end of the input are skipped.
local function tokenize(html, on)
    local pos, lower = 1, nil
    while pos <= #html do
        local lt = html:find("<", pos, true)
        if not lt then
            on.text(decode(html:sub(pos)))
            return
        end
        if lt > pos then
            on.text(decode(html:sub(pos, lt - 1)))
        end
        local start_name = html:match("^%a[^%s/>]*", lt + 1)
        local end_name = html:match("^/(%a[^%s/>]*)", lt + 1)
        if start_name then
            local attributes, after = read_attributes(html, lt + 1 + #start_name)
            if not attributes then return end
            local name = start_name:lower()
            if RAW_TEXT[name] then
                lower = lower or html:lower()
                local close = lower:find("</" .. name, after, true)
                local close_end = close and html:find(">", close, true)
                if not close_end then return end
                pos = close_end + 1
            else
                on.start_tag(name, attributes)
                pos = after
            end
        elseif end_name or html:match("^[/!?]", lt + 1) then
            -- End tag, or a comment, doctype or similar: nothing but an end tag's name matters.
            local close
            if html:sub(lt + 1, lt + 3) == "!--" then
                close = select(2, html:find("-->", lt + 4, true))
            else
                close = html:find(">", lt + 1, true)
            end
            if not close then return end
            if end_name then on.end_tag(end_name:lower()) end
            pos = close + 1
        else
            on.text("<")
            pos = lt + 1
        end
    end
end

--- Returns `url` without surrounding spaces if it's an http(s) URL, otherwise nil.
function sanitize.http_url(url)
    url = type(url) == "string" and url:match("^%s*(.-)%s*$")
    return url and url:lower():match("^https?://") and url or nil
end

local ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }

--- Escapes plain text for XHTML content or a double-quoted attribute value, and drops
-- the characters XML forbids.
function sanitize.escape(text)
    return (tostring(text)
        :gsub("[%z\1-\8\11\12\14-\31]", "")
        :gsub("\239\191[\190\191]", "\239\191\189") -- U+FFFE, U+FFFF
        :gsub('[&<>"]', ESCAPES))
end

--- Untrusted HTML → well-formed XHTML fragment, keeping only allowlisted markup.
function sanitize.fragment(html)
    local out, open = {}, {} -- output pieces; names of the open elements, innermost last
    local function emit(piece) out[#out + 1] = piece end
    local function is_open(name)
        for _, open_name in ipairs(open) do
            if open_name == name then return true end
        end
        return false
    end
    -- Closes open elements, innermost first, down to `name` (or all of them if nil).
    local function close_through(name)
        while #open > 0 do
            local top = table.remove(open)
            emit("</" .. top .. ">")
            if top == name then return end
        end
    end
    local function open_element(name, attributes)
        emit("<" .. name .. (attributes or "") .. ">")
        open[#open + 1] = name
    end

    tokenize(html or "", {
        text = function(text) emit(sanitize.escape(text)) end,
        start_tag = function(name, attributes)
            if name == "br" then
                emit("<br/>")
            elseif BLOCKS[name] then
                close_through(nil)
                open_element(name)
            elseif name == "a" then
                local href = sanitize.http_url(attributes.href)
                if href then
                    if is_open("a") then close_through("a") end
                    open_element("a", ' href="' .. sanitize.escape(href) .. '"')
                end
            elseif INLINES[name] then
                open_element(name)
            end
        end,
        end_tag = function(name)
            if is_open(name) then close_through(name) end
        end,
    })
    close_through(nil)
    return table.concat(out)
end

--- Untrusted HTML → its text alone, unescaped, with whitespace collapsed.
function sanitize.plain(html)
    local out = {}
    tokenize(html or "", {
        text = function(text) out[#out + 1] = text end,
        start_tag = function(name)
            if BLOCKS[name] or name == "br" then out[#out + 1] = " " end
        end,
        end_tag = function() end,
    })
    return (table.concat(out):gsub("%s+", " "):match("^ ?(.-) ?$"))
end

return sanitize
