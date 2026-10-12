local sanitize = require("hackernews/sanitize")

-- Checks that `xhtml` uses only the markup sanitize.fragment may produce, well-formed:
-- balanced tags, blocks only at the top level, no link inside a link, text escaped,
-- no characters XML forbids. Returns true, or false and the reason.
local function check_fragment(xhtml)
    if xhtml:find("[%z\1-\8\11\12\14-\31]") then return false, "forbidden character" end
    local open, pos = {}, 1
    while true do
        local lt = xhtml:find("<", pos, true)
        local text = xhtml:sub(pos, (lt or #xhtml + 1) - 1)
        if text:gsub("&amp;", ""):gsub("&lt;", ""):gsub("&gt;", ""):gsub("&quot;", ""):find("[&>]") then
            return false, "unescaped text: " .. text
        end
        if not lt then break end
        local gt = xhtml:find(">", lt, true)
        if not gt then return false, "unterminated tag" end
        local tag = xhtml:sub(lt, gt)
        local closing = tag:match("^</(%a+)>$")
        local opening = tag:match("^<(%a+)>$") or tag:match('^<(a) href="https?://[^"<>]*">$')
        if closing then
            if table.remove(open) ~= closing then return false, "unbalanced " .. tag end
        elseif opening then
            if (opening == "p" or opening == "pre") and #open > 0 then return false, "nested block" end
            for _, name in ipairs(open) do
                if opening == "a" and name == "a" then return false, "nested link" end
            end
            open[#open + 1] = opening
        elseif tag ~= "<br/>" then
            return false, "unexpected tag " .. tag
        end
        pos = gt + 1
    end
    if #open > 0 then return false, "unclosed " .. open[#open] end
    return true
end

describe("sanitize.fragment", function()
    local fragment = sanitize.fragment

    it("keeps the allowlisted inline markup", function()
        local html = "a<i>b</i><b>c</b><em>d</em><strong>e</strong><code>f</code>g<br>h"
        assert.equal("a<i>b</i><b>c</b><em>d</em><strong>e</strong><code>f</code>g<br/>h", fragment(html))
    end)

    it("closes HN's unclosed paragraphs and never nests blocks", function()
        assert.equal("one<p>two</p><p>three</p>", fragment("one<p>two<p>three"))
        assert.equal("<pre><code>x &lt; y\n</code></pre><p>z</p>", fragment("<pre><code>x &lt; y\n</code></pre><p>z"))
        assert.equal("<i>a</i><p>b</p>", fragment("<i>a<p>b</i>"))
    end)

    it("drops other tags but keeps their text", function()
        assert.equal("xquoteitem", fragment('<div class="c"><span>x</span><blockquote>quote</blockquote><ul><li>item</li></ul></div>'))
        assert.equal("img:", fragment('img:<img src="http://x/y.png">'))
    end)

    it("drops script and style elements with their content", function()
        assert.equal("ab", fragment("a<script>alert('<b>')</script>b<STYLE>p { color: red }</Style>"))
        assert.equal("a", fragment("a<script>never closed"))
    end)

    it("keeps links to http(s) URLs only, with their href alone", function()
        assert.equal('<a href="https://example.com/">x</a>',
            fragment('<a href="https://example.com/" rel="nofollow" onclick="evil()">x</a>'))
        assert.equal('<a href="HTTP://EXAMPLE.COM">x</a>', fragment("<A HREF=HTTP://EXAMPLE.COM>x</A>"))
        assert.equal("xyz", fragment('<a href="javascript:alert(1)">x</a><a href="/relative">y</a><a>z</a>'))
        assert.equal("x", fragment('<a href=" javascript:alert(1)">x</a>'))
    end)

    it("decodes attribute values before checking and escaping them", function()
        assert.equal('<a href="https://example.com/?a=1&amp;b=&quot;2&quot;">l</a>',
            fragment('<a href="https:&#x2F;&#x2F;example.com&#x2F;?a=1&amp;b=&quot;2&quot;">l</a>'))
        assert.equal("x", fragment('<a href="&#106;avascript:alert(1)">x</a>'))
    end)

    it("reads quoted attribute values containing > and the other quote", function()
        assert.equal('<a href="http://x/?q=a&gt;b">t</a>', fragment([[<a title='say "hi" > bye' href="http://x/?q=a>b">t</a>]]))
    end)

    it("never nests links", function()
        assert.equal('<a href="http://a/">x</a><a href="http://b/">y</a>z',
            fragment('<a href="http://a/">x<a href="http://b/">y</a>z</a>'))
    end)

    it("decodes character references and escapes the text again", function()
        assert.equal("it's &quot;x&quot; &lt;b&gt; &amp; …/é", fragment("it&#x27;s &quot;x&quot; &lt;b&gt; &amp; &hellip;&#x2F;&#233;"))
        assert.equal("&amp;unknown; &amp; &amp;hellip &amp;", fragment("&unknown; & &hellip &"))
        assert.equal("\194\160<i>x</i>", fragment("&nbsp;<i>x</i>"))
    end)

    it("replaces or drops the characters XML forbids", function()
        assert.equal("�–�–ab", fragment("&#0;–&#x110000;–a\1\27b"))
        assert.equal("�", fragment("&#xD800;"))
        assert.equal("x\239\191\189", fragment("x\239\191\191"))
    end)

    it("balances unclosed and stray tags", function()
        assert.equal("<i>a <b>b</b></i>", fragment("<i>a <b>b"))
        assert.equal("a<b>b</b>c", fragment("</i>a<b>b</i></b>c</b>"))
    end)

    it("skips comments, doctypes and processing instructions", function()
        assert.equal("abcd", fragment("<!-- <i>no</i> -->a<!DOCTYPE html>b<?xml x?>c<![CDATA[x]]>d"))
    end)

    it("keeps a < that doesn't start a tag as text", function()
        assert.equal("a &lt; b &lt;3 &lt;", fragment("a < b <3 <"))
    end)

    it("drops a tag cut off by the end of the input", function()
        assert.equal("x", fragment('x<a href="http://y'))
        assert.equal("x", fragment("x</i"))
        assert.equal("x", fragment("x<!-- never closed"))
    end)

    it("returns an empty string for nothing", function()
        assert.equal("", fragment(nil))
        assert.equal("", fragment(""))
    end)

    it("always produces well-formed output, whatever the input", function()
        local pieces = {
            "<p>", "</p>", "<pre>", "</pre>", "<i>", "</i>", "<b>", "</b>", "<code>", "<br>", "<br/>",
            '<a href="http://x/?a=1&amp;b">', "<a href='https://y'>", '<a href="javascript:x">', "</a>",
            "<script>", "</script>", "<style>", "<div class=\"x>y\">", "</div>", "<!--", "-->", "<!x>",
            "<", ">", "</", "/>", "&", "&amp;", "&#x27;", "&#0;", "&bogus;", "&lt;", "\"", "'", "=",
            "text", " ", "\n", "\1", "é", "<A HREF=http://z>", "<p/>", "<?", "</p ", "<a href=",
        }
        math.randomseed(42)
        for _ = 1, 5000 do
            local parts = {}
            for i = 1, math.random(0, 25) do
                parts[i] = pieces[math.random(#pieces)]
            end
            local html = table.concat(parts)
            local ok, reason = check_fragment(fragment(html))
            assert(ok, ("%s\ninput: %q\noutput: %q"):format(tostring(reason), html, fragment(html)))
        end
    end)
end)

describe("sanitize.plain", function()
    it("returns the text alone, unescaped, with whitespace collapsed", function()
        assert.equal([[First para Second "it's" <b> & Third]],
            sanitize.plain("First para<p>Second &quot;it&#x27;s&quot; &lt;b&gt; &amp;<p>  Third\n"))
    end)

    it("doesn't add spaces at inline tags", function()
        assert.equal("see example.com, then", sanitize.plain('see <a href="http://example.com">example.com</a>, then'))
    end)

    it("separates lines and drops scripts", function()
        assert.equal("a b", sanitize.plain("a<br>b<script>c</script>"))
        assert.equal("", sanitize.plain(nil))
    end)
end)

describe("sanitize.http_url", function()
    it("accepts http(s) URLs, trimmed", function()
        assert.equal("https://example.com/x", sanitize.http_url("  https://example.com/x \n"))
        assert.equal("HTTP://X", sanitize.http_url("HTTP://X"))
    end)

    it("rejects anything else", function()
        for _, url in ipairs({ "javascript:alert(1)", "ftp://x", "//x", "/path", "", "http:/x" }) do
            assert.is_nil(sanitize.http_url(url), url)
        end
        assert.is_nil(sanitize.http_url(nil))
        assert.is_nil(sanitize.http_url(42))
    end)
end)

describe("sanitize.escape", function()
    it("escapes markup characters and drops those XML forbids", function()
        assert.equal("a &amp; b &lt;c&gt; &quot;d&quot; 'e'", sanitize.escape([[a & b <c> "d" 'e']]))
        assert.equal("ab", sanitize.escape("a\0\8b"))
        assert.equal("42", sanitize.escape(42))
    end)
end)
