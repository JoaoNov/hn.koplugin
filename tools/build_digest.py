"""Build a test HN digest EPUB in the shape specified by docs/design.md.

The prototype the plugin was ported from, kept for making test digests without
KOReader, e.g. to check rendering on a device. It is laid out like the plugin's modules
(source -> model -> sanitize -> render -> epub) but may lag behind them (design §8).
Unlike the plugin (design D9), it fetches concurrently, to keep iterations quick.

Usage (Python 3.9+, standard library only):
    python3 tools/build_digest.py [--feed top|best|new|ask|show] [--count 30] [--out DIR]
"""
import argparse
import concurrent.futures
import datetime
import html
import json
import re
import ssl
import urllib.parse
import urllib.request
import zipfile
from html.parser import HTMLParser

# --- config -------------------------------------------------------------------------

FIREBASE = "https://hacker-news.firebaseio.com/v0"
ALGOLIA = "https://hn.algolia.com/api/v1"
HN_ITEM = "https://news.ycombinator.com/item?id="
READECK_BASE = ""  # set to e.g. https://readeck.example.com
KARAKEEP_BASE = ""  # set to e.g. https://karakeep.example.com
FEEDS = {"top": "Top", "best": "Best", "new": "New", "ask": "Ask", "show": "Show"}
MAX_INDENT = 6
TOC_EXCERPT_CHARS = 60


# --- source: the only place that knows endpoints ----------------------------------

class Source:
    def __init__(self, cafile, timeout=30):
        self.ssl = ssl.create_default_context(cafile=cafile)
        self.timeout = timeout

    def _get(self, url):
        with urllib.request.urlopen(url, timeout=self.timeout, context=self.ssl) as response:
            return json.load(response)

    def feed_ids(self, feed):
        return self._get(f"{FIREBASE}/{feed}stories.json")

    def item(self, item_id):
        return self._get(f"{FIREBASE}/item/{item_id}.json")

    def thread(self, item_id):
        return self._get(f"{ALGOLIA}/items/{item_id}")


# --- model: the only place that knows response field names --------------------------

def build_story(item, tree, thread_failed):
    if not item or item.get("deleted") or item.get("dead"):
        return None
    author = item.get("by")
    kids = item.get("kids") or []
    roots = (tree or {}).get("children") or []
    by_id = {node.get("id"): node for node in roots}
    ordered = [by_id[k] for k in kids if k in by_id]
    ordered += [node for node in roots if node.get("id") not in set(kids)]
    comments = [c for c in (build_comment(node, author) for node in ordered) if c]
    rendered = sum(1 + c["reply_count"] for c in comments)
    url = http_url(item.get("url"))
    return {
        "id": item.get("id"),
        "title": item.get("title") or "(untitled)",
        "url": url,
        "domain": domain_of(url),
        "by": author,
        "time": item.get("time"),
        "score": item.get("score"),
        "comment_count": item.get("descendants"),
        "text_html": item.get("text"),
        "comments": comments,
        "missing_count": 0 if thread_failed else max(0, (item.get("descendants") or 0) - rendered),
        "thread_failed": thread_failed,
    }


def build_comment(node, story_author):
    replies = [c for c in (build_comment(child, story_author) for child in node.get("children") or []) if c]
    text = node.get("text")
    if not text and not replies:
        return None
    author = node.get("author")
    return {
        "id": node.get("id"),
        "by": author,
        "time": node.get("created_at_i"),
        "text_html": text,
        "is_op": author is not None and author == story_author,
        "replies": replies,
        "reply_count": sum(1 + r["reply_count"] for r in replies),
    }


def domain_of(url):
    host = urllib.parse.urlsplit(url).hostname if url else None
    return host[4:] if host and host.startswith("www.") else host


# --- sanitize: arbitrary HTML -> well-formed XHTML (allowlist) ----------------------

BLOCK = {"p", "pre"}
INLINE = {"i", "em", "b", "strong", "code", "a"}
DROP_CONTENT = {"script", "style"}


def http_url(url):
    """`url` if it's an http(s) URL, otherwise None."""
    return url if isinstance(url, str) and re.match(r"https?://", url, re.I) else None


class Sanitizer(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out, self.open, self.dropping = [], [], 0

    def handle_starttag(self, tag, attrs):
        if tag in DROP_CONTENT:
            self.dropping += 1
        elif tag == "br":
            self.out.append("<br/>")
        elif tag in BLOCK:
            self._close_all()  # blocks never nest; also ends HN's unclosed <p>
            self._open(tag, "")
        elif tag == "a":
            href = http_url(dict(attrs).get("href"))
            if href:
                if "a" in self.open:
                    self._close_through("a")
                self._open("a", f' href="{html.escape(href, quote=True)}"')
        elif tag in INLINE:
            self._open(tag, "")

    def handle_endtag(self, tag):
        if tag in DROP_CONTENT:
            self.dropping = max(0, self.dropping - 1)
        elif tag in self.open:
            self._close_through(tag)

    def handle_data(self, data):
        if not self.dropping:
            self.out.append(html.escape(data, quote=False))

    def _open(self, tag, attrs):
        self.out.append(f"<{tag}{attrs}>")
        self.open.append(tag)

    def _close_through(self, tag):
        while self.open:
            top = self.open.pop()
            self.out.append(f"</{top}>")
            if top == tag:
                return

    def _close_all(self):
        while self.open:
            self.out.append(f"</{self.open.pop()}>")

    def result(self):
        self.close()
        self._close_all()
        return "".join(self.out)


def sanitize(fragment):
    if not fragment:
        return ""
    parser = Sanitizer()
    parser.feed(fragment)
    return parser.result()


def plain_text(fragment):
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", html.unescape(sanitize(fragment)))).strip()


# --- render: model -> XHTML pages + TOC tree ----------------------------------------

def esc(text):
    return html.escape(str(text), quote=True)


def age(then, now):
    if not then:
        return None
    minutes = max(0, int(now - then) // 60)
    if minutes < 60:
        return f"{minutes}m"
    if minutes < 24 * 60:
        return f"{minutes // 60}h"
    return f"{minutes // (24 * 60)}d"


def plural(n, word, words=None):
    return f"{n} {word}" if n == 1 else f"{n} {words or word + 's'}"


def story_meta(story, now):
    parts = [
        story["domain"],
        story["score"] is not None and plural(story["score"], "point"),
        story["comment_count"] is not None and plural(story["comment_count"], "comment"),
        age(story["time"], now),
        story["by"],
    ]
    return " · ".join(esc(p) for p in parts if p)


def xhtml_page(title, body):
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">\n'
        '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en">\n'
        f'<head><title>{esc(title)}</title>'
        '<link rel="stylesheet" type="text/css" href="style.css"/></head>\n'
        f"<body>\n{body}\n</body>\n</html>\n"
    )


def render_front(digest_title, subtitle, stories, now):
    rows = [f'<h1 class="title">{esc(digest_title)}</h1>', f'<p class="m">{esc(subtitle)}</p>']
    for rank, story in enumerate(stories, 1):
        rows.append(
            f'<div class="row"><p class="t">{rank}. '
            f'<a href="s{story["id"]}.xhtml">{esc(story["title"])}</a></p>'
            f'<p class="m">{story_meta(story, now)}</p></div>'
        )
    return xhtml_page(digest_title, "\n".join(rows))


def render_comment(comment, depth, now, out):
    header = [f'<b>{esc(comment["by"] or "[deleted]")}</b>' + (" (OP)" if comment["is_op"] else "")]
    header += [a for a in [age(comment["time"], now)] if a]
    if depth == 0 and comment["reply_count"]:
        header.append(plural(comment["reply_count"], "reply", "replies"))
    body = sanitize(comment["text_html"]) if comment["text_html"] else "<p>[deleted]</p>"
    out.append(
        f'<div class="c d{min(depth, MAX_INDENT)}" id="c{comment["id"]}">'
        f'<p class="h">{" · ".join(header)}</p><div class="b">{body}</div></div>'
    )
    for reply in comment["replies"]:
        render_comment(reply, depth + 1, now, out)


def render_story(story, now):
    target = story["url"] or HN_ITEM + str(story["id"])
    links = [f'<a href="{esc(story["url"])}">Article</a>'] if story["url"] else []
    links.append(f'<a href="{HN_ITEM}{story["id"]}">HN thread</a>')
    quoted = esc(urllib.parse.quote(target, safe=""))
    if READECK_BASE:
        base = READECK_BASE.rstrip("/")
        links.append(f'<a href="{base}/bookmarks/unread?url={quoted}">Save to Readeck</a>')
    if KARAKEEP_BASE:
        base = KARAKEEP_BASE.rstrip("/")
        links.append(f'<a href="{base}/dashboard/bookmarks?url={quoted}">Save to Karakeep</a>')
    out = [
        f'<h1 class="title">{esc(story["title"])}</h1>',
        f'<p class="m">{story_meta(story, now)}</p>',
        f'<p class="links">{" · ".join(links)}</p>',
    ]
    if story["text_html"]:
        out.append(f'<div class="text">{sanitize(story["text_html"])}</div>')
    if story["thread_failed"]:
        out.append('<p class="note">Comments couldn\'t be loaded.</p>')
    elif story["missing_count"]:
        out.append(f'<p class="note">{plural(story["missing_count"], "comment")} '
                   f'{"is" if story["missing_count"] == 1 else "are"} not included in this snapshot.</p>')
    for comment in story["comments"]:
        render_comment(comment, 0, now, out)
    return xhtml_page(story["title"], "\n".join(out))


def toc_tree(stories):
    toc = [{"label": "Front page", "href": "front.xhtml", "children": []}]
    for rank, story in enumerate(stories, 1):
        stats = [s for s in [
            story["score"] is not None and f'{story["score"]} pts',
            story["comment_count"] is not None and plural(story["comment_count"], "comment"),
        ] if s]
        children = []
        for comment in story["comments"]:
            excerpt = plain_text(comment["text_html"]) or "[deleted]"
            if len(excerpt) > TOC_EXCERPT_CHARS:
                excerpt = excerpt[:TOC_EXCERPT_CHARS].rsplit(" ", 1)[0] + "…"
            replies = f' · {plural(comment["reply_count"], "reply", "replies")}' if comment["reply_count"] else ""
            children.append({"label": f'{comment["by"] or "[deleted]"}{replies}: {excerpt}',
                             "href": f's{story["id"]}.xhtml#c{comment["id"]}', "children": []})
        toc.append({"label": f'{rank}. {story["title"]} — {" · ".join(stats)}',
                    "href": f's{story["id"]}.xhtml', "children": children})
    return toc


CSS = """\
h1.title { font-size: 1.3em; margin: 0 0 0.3em 0; }
p { margin: 0.3em 0; }
.m, .h { font-size: 0.85em; }
.links { font-size: 0.9em; }
.note { font-size: 0.9em; font-style: italic; }
.row { margin: 0 0 0.8em 0; }
.row p { margin: 0; }
.c { margin-top: 0.8em; }
.c p.h { margin: 0 0 0.1em 0; }
.d0 { margin-top: 1.4em; padding-top: 0.4em; border-top: 1px solid #999; }
""" + "".join(
    f".d{d} {{ margin-left: {0.8 * d:.1f}em; padding-left: 0.4em; border-left: 1px solid #999; }}\n"
    for d in range(1, MAX_INDENT + 1)
) + "pre { white-space: pre-wrap; font-size: 0.85em; }\n"


# --- epub: pages + TOC -> EPUB 2 package --------------------------------------------

def write_epub(path, title, uid, date, pages, toc):
    nav_points, order = [], [0]

    def nav(entries, indent):
        for entry in entries:
            order[0] += 1
            nav_points.append(f'{indent}<navPoint id="n{order[0]}" playOrder="{order[0]}">'
                              f'<navLabel><text>{esc(entry["label"])}</text></navLabel>'
                              f'<content src="{esc(entry["href"])}"/>')
            nav(entry["children"], indent + "  ")
            nav_points.append(f"{indent}</navPoint>")

    nav(toc, "    ")
    ncx = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">\n'
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">\n'
        f'  <head><meta name="dtb:uid" content="{esc(uid)}"/><meta name="dtb:depth" content="2"/>'
        '<meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>\n'
        f'  <docTitle><text>{esc(title)}</text></docTitle>\n  <navMap>\n'
        + "\n".join(nav_points) + "\n  </navMap>\n</ncx>\n"
    )
    manifest = ['<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
                '<item id="css" href="style.css" media-type="text/css"/>']
    spine = []
    for i, (href, _) in enumerate(pages):
        manifest.append(f'<item id="p{i}" href="{href}" media-type="application/xhtml+xml"/>')
        spine.append(f'<itemref idref="p{i}"/>')
    opf = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="2.0">\n'
        '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">\n'
        f'    <dc:title>{esc(title)}</dc:title>\n    <dc:creator>Hacker News</dc:creator>\n'
        f'    <dc:language>en</dc:language>\n    <dc:date>{date}</dc:date>\n'
        f'    <dc:identifier id="uid">{esc(uid)}</dc:identifier>\n  </metadata>\n'
        f'  <manifest>\n    ' + "\n    ".join(manifest) + '\n  </manifest>\n'
        f'  <spine toc="ncx">\n    ' + "\n    ".join(spine) + '\n  </spine>\n</package>\n'
    )
    container = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
        '  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
        '</rootfiles>\n</container>\n'
    )
    with zipfile.ZipFile(path, "w") as epub:
        epub.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
        deflate = {"compress_type": zipfile.ZIP_DEFLATED}
        epub.writestr("META-INF/container.xml", container, **deflate)
        epub.writestr("OEBPS/content.opf", opf, **deflate)
        epub.writestr("OEBPS/toc.ncx", ncx, **deflate)
        epub.writestr("OEBPS/style.css", CSS, **deflate)
        for href, xhtml in pages:
            epub.writestr(f"OEBPS/{href}", xhtml, **deflate)


# --- digest: the refresh use case ---------------------------------------------------

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--feed", default="top", choices=FEEDS)
    parser.add_argument("--count", type=int, default=30)
    parser.add_argument("--cafile", default=None, help="CA bundle, if HTTPS goes through a custom proxy")
    parser.add_argument("--out", default=".", help="output directory")
    args = parser.parse_args()

    source = Source(args.cafile)
    fetched = datetime.datetime.now(datetime.timezone.utc)
    now = fetched.timestamp()
    ids = source.feed_ids(args.feed)[: args.count]

    def load(story_id):
        item = source.item(story_id)
        tree, failed = None, False
        if item and (item.get("descendants") or 0) > 0:
            try:
                tree = source.thread(story_id)
            except Exception:
                failed = True
        return build_story(item, tree, failed)

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        stories = [s for s in pool.map(load, ids) if s]

    feed_name = FEEDS[args.feed]
    title = f"HN {feed_name} — {fetched:%a %d %b %Y, %H:%M} UTC"
    subtitle = f"{len(stories)} stories · fetched {fetched:%a %d %b %Y, %H:%M} UTC"
    pages = [("front.xhtml", render_front(f"HN {feed_name}", subtitle, stories, now))]
    pages += [(f's{s["id"]}.xhtml', render_story(s, now)) for s in stories]
    path = f"{args.out}/HN {feed_name} {fetched:%Y-%m-%d %H%M}.epub"
    write_epub(path, title, f"hn-{args.feed}-{fetched:%Y%m%dT%H%M}", f"{fetched:%Y-%m-%d}",
               pages, toc_tree(stories))
    total = sum(1 + c["reply_count"] for s in stories for c in s["comments"])
    missing = sum(s["missing_count"] for s in stories)
    print(f"{path}\n{len(stories)} stories, {total} comments rendered, {missing} not included")


if __name__ == "__main__":
    main()
