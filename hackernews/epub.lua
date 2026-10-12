--[[
Packages a rendered book as an EPUB 2 file with an NCX table of contents (design §5):
the same structure as KOReader's Wikipedia "Save as EPUB", which crengine handles well.
]]
local sanitize = require("hackernews/sanitize")

local epub = {}

local escape = sanitize.escape

local CONTAINER = [[
<?xml version="1.0" encoding="utf-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
]]

local function depth_of(entries)
    local depth = 0
    for _, entry in ipairs(entries) do
        depth = math.max(depth, 1 + depth_of(entry.children))
    end
    return depth
end

local function ncx(book)
    local out, play_order = {}, 0
    local function add_points(entries, indent)
        for _, entry in ipairs(entries) do
            play_order = play_order + 1
            out[#out + 1] = string.format(
                '%s<navPoint id="n%d" playOrder="%d"><navLabel><text>%s</text></navLabel><content src="%s"/>',
                indent, play_order, play_order, escape(entry.label), escape(entry.href))
            add_points(entry.children, indent .. "  ")
            out[#out + 1] = indent .. "</navPoint>"
        end
    end
    add_points(book.toc, "    ")
    return table.concat({
        '<?xml version="1.0" encoding="utf-8"?>\n',
        '<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">\n',
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">\n',
        '  <head><meta name="dtb:uid" content="', escape(book.identifier), '"/>',
        '<meta name="dtb:depth" content="', depth_of(book.toc), '"/>',
        '<meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>\n',
        "  <docTitle><text>", escape(book.title), "</text></docTitle>\n",
        "  <navMap>\n", table.concat(out, "\n"), "\n  </navMap>\n</ncx>\n",
    })
end

local function opf(book)
    local manifest = {
        '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
        '<item id="css" href="style.css" media-type="text/css"/>',
    }
    local spine = {}
    for i, page in ipairs(book.pages) do
        manifest[#manifest + 1] = string.format(
            '<item id="p%d" href="%s" media-type="application/xhtml+xml"/>', i, escape(page.href))
        spine[#spine + 1] = string.format('<itemref idref="p%d"/>', i)
    end
    return table.concat({
        '<?xml version="1.0" encoding="utf-8"?>\n',
        '<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="2.0">\n',
        '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">\n',
        "    <dc:title>", escape(book.title), "</dc:title>\n",
        "    <dc:creator>Hacker News</dc:creator>\n",
        "    <dc:language>en</dc:language>\n",
        "    <dc:date>", escape(book.date), "</dc:date>\n",
        '    <dc:identifier id="uid">', escape(book.identifier), "</dc:identifier>\n",
        "  </metadata>\n",
        "  <manifest>\n    ", table.concat(manifest, "\n    "), "\n  </manifest>\n",
        '  <spine toc="ncx">\n    ', table.concat(spine, "\n    "), "\n  </spine>\n",
        "</package>\n",
    })
end

--- Writes `book` (as returned by render.digest) to `path`.
-- `new_zip_writer()` must return an object that works like KOReader's ffi/archiver Writer.
-- Returns true, or nil and an error message.
function epub.write(new_zip_writer, path, book)
    local files = {
        { name = "mimetype", content = "application/epub+zip", stored = true }, -- must come first
        { name = "META-INF/container.xml", content = CONTAINER },
        { name = "OEBPS/content.opf", content = opf(book) },
        { name = "OEBPS/toc.ncx", content = ncx(book) },
        { name = "OEBPS/style.css", content = book.css },
    }
    for _, page in ipairs(book.pages) do
        files[#files + 1] = { name = "OEBPS/" .. page.href, content = page.xhtml }
    end

    local zip = new_zip_writer()
    if not zip:open(path, "epub") then
        return nil, zip.err or "can't create " .. path
    end
    local ok, err = true, nil
    for _, file in ipairs(files) do
        if not (zip:setZipCompression(file.stored and "store" or "deflate")
                and zip:addFileFromMemory(file.name, file.content)) then
            ok, err = nil, zip.err or "can't write " .. file.name
            break
        end
    end
    zip:close()
    return ok, err
end

return epub
