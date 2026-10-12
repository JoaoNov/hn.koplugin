local epub = require("hackernews/epub")
local helpers = require("spec/helpers")

local BOOK = {
    title = "HN Top — Sun 11 Oct 2026, 21:00",
    identifier = "hn-top-20261011T2100",
    date = "2026-10-11",
    css = "p { margin: 0; }",
    pages = {
        { href = "front.xhtml", xhtml = "<front/>" },
        { href = "s1.xhtml", xhtml = "<one/>" },
    },
    toc = {
        { label = "Front page", href = "front.xhtml", children = {} },
        { label = "1. Q&A <now>", href = "s1.xhtml", children = {
            { label = "alice: hi", href = "s1.xhtml#c5", children = {} },
        } },
    },
}

local function write(book, fail_on)
    local writer = helpers.fake_zip_writer(fail_on)
    local path = os.tmpname()
    local ok, err = epub.write(function() return writer end, path, book or BOOK)
    os.remove(path)
    return writer, ok, err
end

describe("epub.write", function()
    it("writes the package files, mimetype first and uncompressed", function()
        local writer, ok = write()
        assert.is_true(ok)
        assert.equal("epub", writer.format)
        assert.is_true(writer.closed)
        local names, methods = {}, {}
        for i, entry in ipairs(writer.entries) do
            names[i], methods[i] = entry.name, entry.method
        end
        assert.same({ "mimetype", "META-INF/container.xml", "OEBPS/content.opf", "OEBPS/toc.ncx",
            "OEBPS/style.css", "OEBPS/front.xhtml", "OEBPS/s1.xhtml" }, names)
        assert.same({ "store", "deflate", "deflate", "deflate", "deflate", "deflate", "deflate" }, methods)
        assert.equal("application/epub+zip", helpers.entry(writer, "mimetype"))
        assert.equal("p { margin: 0; }", helpers.entry(writer, "OEBPS/style.css"))
        assert.equal("<one/>", helpers.entry(writer, "OEBPS/s1.xhtml"))
        assert.truthy(helpers.entry(writer, "META-INF/container.xml"):find('full-path="OEBPS/content.opf"', 1, true))
    end)

    it("lists the pages in reading order and the metadata in the package", function()
        local opf = helpers.entry(write(), "OEBPS/content.opf")
        assert.truthy(opf:find("<dc:title>HN Top — Sun 11 Oct 2026, 21:00</dc:title>", 1, true))
        assert.truthy(opf:find('<dc:identifier id="uid">hn-top-20261011T2100</dc:identifier>', 1, true))
        assert.truthy(opf:find("<dc:date>2026-10-11</dc:date>", 1, true))
        assert.truthy(opf:find('<item id="p1" href="front.xhtml" media-type="application/xhtml+xml"/>', 1, true))
        assert.truthy(opf:find('<item id="p2" href="s1.xhtml" media-type="application/xhtml+xml"/>', 1, true))
        assert.truthy(opf:find('<spine toc="ncx">\n    <itemref idref="p1"/>\n    <itemref idref="p2"/>\n  </spine>', 1, true))
    end)

    it("nests the table of contents, numbered in reading order", function()
        local ncx = helpers.entry(write(), "OEBPS/toc.ncx")
        assert.truthy(ncx:find('<meta name="dtb:depth" content="2"/>', 1, true))
        assert.truthy(ncx:find("<docTitle><text>HN Top — Sun 11 Oct 2026, 21:00</text></docTitle>", 1, true))
        assert.truthy(ncx:find(table.concat({
            '    <navPoint id="n1" playOrder="1"><navLabel><text>Front page</text></navLabel><content src="front.xhtml"/>',
            "    </navPoint>",
            '    <navPoint id="n2" playOrder="2"><navLabel><text>1. Q&amp;A &lt;now&gt;</text></navLabel><content src="s1.xhtml"/>',
            '      <navPoint id="n3" playOrder="3"><navLabel><text>alice: hi</text></navLabel><content src="s1.xhtml#c5"/>',
            "      </navPoint>",
            "    </navPoint>",
        }, "\n"), 1, true))
    end)

    it("reports a failed write, and still closes the file", function()
        local writer, ok, err = write(nil, "OEBPS/toc.ncx")
        assert.is_nil(ok)
        assert.equal("disk full", err)
        assert.is_true(writer.closed)
        assert.equal(3, #writer.entries)
    end)

    it("reports a file it can't create", function()
        local ok, err = epub.write(helpers.fake_zip_writer, "/nonexistent/dir/x.epub", BOOK)
        assert.is_nil(ok)
        assert.equal("can't open /nonexistent/dir/x.epub", err)
    end)
end)
