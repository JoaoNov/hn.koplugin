# Design: hn.koplugin v1

Agreed design, 2026-10-11. Builds on [research.md](research.md).

**Status**
- The design is agreed.
- `tools/build_digest.py` builds a digest in exactly this shape. Its output passes `epubcheck` and renders correctly in MuPDF.
- **Waiting on:** the user's on-device check of a test digest (§10).
- **Next:** implement the plugin in Lua, following §3, with `tools/build_digest.py` as the reference for the exact output.

**Principles**
- Simplicity, robustness and clean architecture.
- Depend only on documented, long-standing APIs.
- Keep knowledge of external formats in one place, and never assume more than they guarantee.
- Ask the user before any decision that would bend these principles, and before any taste-based choice.

## 1. Decisions

| # | Decision | Why |
|---|---|---|
| D1 | **Refresh builds one EPUB digest of an HN feed; all reading happens in KOReader's reader.** No custom viewer. | KOReader's reader already provides the navigation and reading features. No return-to-list logic, no per-story clutter. |
| D2 | **Read-only.** No login, voting or replying. | There's no API for writes, captchas block them, and `robots.txt` disallows them (research §2.4). |
| D3 | **Story lists:** Firebase `<feed>stories.json`. | Official API; matches HN's own order; covers every feed. |
| D4 | **Story metadata:** Firebase `item/<id>.json` (title, url, score, by, time, descendants, kids, text). | Official and authoritative. `kids` gives HN's ranking of top-level comments. |
| D5 | **Comments:** Algolia `items/<id>`, one request per story. Top-level comments ordered by Firebase `kids`; replies in Algolia's order (posting order). | One request per thread. Algolia's gaps aren't hidden: the digest states how many comments are missing (§4.1). |
| D6 | **Article:** links only, to the article, the HN thread and "Save to Instapaper" (`instapaper.com/hello2?url=…`). QR codes come from KOReader's own link popup. | No extraction service, no key, no plugin code (research §4, §5.4). |
| D7 | **One feed per digest**, chosen in settings: Top (default), Best, New, Ask, Show. | Each file stays a manageable size. |
| D8 | **Every refresh writes a new dated file; keep the newest N per feed.** | Reading position and highlights in older digests survive. |
| D9 | **Requests run one at a time, each in a cancellable background process** (`Trapper:dismissableRunInSubprocess`), with progress shown between requests. All file writing happens in the main process. | Uses only APIs that are in stable KOReader. The UI stays responsive and a cancel takes effect immediately. A cancel kills the background process with no chance to clean up, so it must never be the one writing files. |
| D10 | **When done, ask "Open now?"** | Never yanks the user out of a book they're reading. |
| D11 | **Table of contents:** level 1 = stories with HN stats, level 2 = top-level comments. | Jump list per story; "next chapter" can step through stories or comments. |
| D12 | **Files go in `<KOReader data dir>/hackernews/`.** | Same convention as newsdownloader; on Kobo, kept out of the device's own library. |
| D13 | **Target KOReader v2026.07.2 or later. No master-only APIs** (e.g. `httpasync`). | Stability. |

## 2. User experience

### 2.1 Menu (Tools → Hacker News)

- **Refresh: HN Top.** The label shows the selected feed.
- **Open latest.** Opens the newest digest of the selected feed.
- **Settings:** Feed · Stories per digest (30) · Digests to keep (5).

### 2.2 Refresh flow

1. `NetworkMgr:runWhenOnline` brings up Wi-Fi if needed.
2. Progress: "HN Top: story 7 of 30… (tap to cancel)".
3. **Success:** "HN Top: 30 stories ready. Open now?" with [Later] [Open].
4. **Failure or cancel:** a short message. Nothing is written, and earlier digests are untouched.

### 2.3 Digest layout

```
Title (metadata)  HN Top — Sun 11 Oct 2026, 21:00

Front page        1. A Cray-1 replica from 30 Mac Minis
                     arstechnica.com · 514 points · 618 comments · 13h · nickindge
                  2. …                                   (each title links to its chapter)

Story chapter     A Cray-1 replica from 30 Mac Minis
                  arstechnica.com · 514 points · 618 comments · 13h · nickindge
                  Article · HN thread · Save to Instapaper            (external links)
                  <Ask/Show HN text, if any>
                  148 comments are not included in this snapshot.     (only if > 0)

                  alice · 12h · 23 replies
                  <comment>
                  │ bob (OP) · 11h
                  │ <reply>
```

**Table of contents:**

```
Front page
1. A Cray-1 replica from 30 Mac Minis — 514 pts · 618 comments
   alice · 23 replies: The original design had planned…
   …
2. …
```

- Ages are relative to the fetch time, which appears in the title.
- "OP" marks the story's author.
- These match what Harmonic shows: rank, title, site, points, comments, age, author; and on comments, author, age and OP.

### 2.4 How Harmonic's interactions map

| Harmonic | Digest in KOReader |
|---|---|
| Story list | Front-page chapter, or the table of contents |
| Open a thread / go back | Tap the title link / "Go back to previous location" (Back key, menu, or optional swipe) |
| Next top-level comment | "Next chapter" (default gesture: multi-swipe down-up-down) steps through every contents entry, i.e. comment by comment. To step story by story: in the Table of contents settings, limit "Progress bars: N ticks" to level 1 and turn on "Bind chapter navigation to ticks". |
| Open the article, save it for later | Link popup → built-in "QR code" button |
| Collapse threads, vote, reply | Not available (snapshot, read-only) |

## 3. Architecture

```
main.lua            KOReader glue: menu, settings, network, progress, opening and deleting files
  │  injects: fetch(url) → body | nil, err   (Trapper background process + socket.http)
  │           json_decode, zip_writer, now(), progress(i, n), delete_file(path)
  ▼
hackernews/digest.lua     refresh use case: build(opts) → path | nil, err
  ├─ hackernews/source.lua    HN endpoints → decoded JSON         (only module that knows URLs)
  ├─ hackernews/model.lua     JSON → Story/Comment model          (only module that knows field names)
  ├─ hackernews/sanitize.lua  HN HTML → well-formed XHTML fragment
  ├─ hackernews/render.lua    model → XHTML pages + TOC tree
  ├─ hackernews/epub.lua      pages + TOC → EPUB package (through the injected zip writer)
  └─ hackernews/library.lua   digest files: naming, temp file + rename, latest, prune
hackernews/config.lua      endpoints, feeds, defaults
```

**Rules:**
- Only `main.lua` touches KOReader. Everything under `hackernews/` is plain Lua with its dependencies passed in, so it can be unit-tested with busted on a desktop against recorded responses.
- Data flows one way: fetch → model → render → package → file.
- What we know about external services lives in two places only: endpoints in `config.lua`, response field names in `model.lua`. The sanitizer makes **no** assumptions about HN's markup (§4.2).
- Modules live under `hackernews/` because KOReader puts every plugin's folder on one shared module path, so a generic name like `model.lua` could collide with another plugin's.

### 3.1 Module contracts

| Module | API |
|---|---|
| `source` | `new{fetch, json_decode, endpoints}` · `:feed_ids(feed)` · `:item(id)` · `:thread(id)` → table, or `nil, err` |
| `model` | `story(item, tree, fetched_at)` → `Story` or `nil` (deleted or dead) |
| `sanitize` | `fragment(html)` → XHTML string |
| `render` | `digest{title, fetched_at, stories}` → `{pages = {{href, xhtml}}, toc = {{label, href, children}}}` |
| `epub` | `write(zip_writer, path, {title, id, date, pages, toc, css})` → `ok, err` |
| `library` | `new{dir, fs, delete_file}` · `:temp_path(name)` · `:commit(temp, name)` · `:latest(feed)` · `:prune(feed, keep)` · `:clean_temp()` |
| `digest` | `build{source, feed, count, now, progress, library, zip_writer}` → `path` or `nil, err` |

**Data model:**
- `Story = {id, title, url, domain, by, time, score, comment_count, text_html, comments, missing_count}`
- `Comment = {id, by, time, text_html, is_op, reply_count, replies}`

## 4. Refresh pipeline

1. `library:clean_temp()` removes leftovers from earlier cancelled runs.
2. `ids = source:feed_ids(feed)`, then keep the first `count`. If this fails, abort.
3. For each id, with progress `i/n`:
   - `item = source:item(id)`
   - `tree = source:thread(id)`, skipped when `item.descendants` is 0 or missing.
4. Run `model.story` on each, then `render.digest`, then `epub.write` to a temp path, then `library:commit` (rename), then `library:prune`.

This is `1 + 2N` requests: 61 for 30 stories. Each request uses socketutil's standard timeouts.

### 4.1 Model rules (defensive)

- **Every field is optional.** A missing title becomes "(untitled)". Unknown item types (job, poll, …) are kept as plain stories.
- **Deleted or dead stories are skipped.**
- **Top-level order:** by position in `item.kids`. Algolia top-level comments missing from `kids` (too new) go at the end, in the order received.
- **Replies:** in the order received.
- **Comments without text:** shown as "[deleted]" if they have replies; otherwise dropped.
- **Counts:**
  - `missing_count = max(0, item.descendants − rendered count)`. The note is factual: "N comments are not included in this snapshot".
  - `reply_count` is the number of rendered replies below a comment.
  - `is_op` is true when the comment's author is the story's author.

### 4.2 HTML sanitization

- Story and comment text are treated as **untrusted, arbitrary HTML**.
- **Allowlist:**
  - `p br i em b strong code pre blockquote`, plus `a` with `href` only, and only for `http(s)` links.
  - Any other tag is removed but its text kept.
- **Output is always well-formed XHTML:** tags balanced and closed, text escaped, named HTML entities converted to UTF-8 (EPUB XHTML only knows the five XML entities).
- Plain Lua, no dependencies. Tested with captured fixtures plus malformed and hostile inputs.

### 4.3 Failure handling

| Failure | Behaviour |
|---|---|
| Feed list fails | Abort with a message; nothing written |
| A story's item fails | Story left out; the summary says "29 of 30 stories" |
| A story's thread fails | Story included, with "Comments couldn't be loaded" |
| Cancel | Abort; temp file removed; nothing written |
| Writing or renaming fails | Abort; temp file removed |

## 5. EPUB format

- **EPUB 2 with an NCX table of contents**, the same structure as KOReader's Wikipedia "Save as EPUB" (`frontend/ui/wikipedia.lua`), which crengine already handles well.
- **Files:**
  - `mimetype` (uncompressed), `META-INF/container.xml`
  - `OEBPS/content.opf`, `OEBPS/toc.ncx`, `OEBPS/style.css`
  - `OEBPS/front.xhtml`, plus `OEBPS/s<id>.xhtml` per story
- **Anchors:** `c<id>` on every comment; the top-level ones are the targets of the level-2 TOC entries. TOC labels live in the NCX, independent of what the headings say.
- **Markup** (as produced by `tools/build_digest.py`):
  - Comments form a flat list in document order: `<div class="c dN" id="c<id>">`, where `N` is the depth capped at 6. Each holds a header `<p class="h">` and a body `<div class="b">`.
  - Comment header: author (bold), "(OP)" if they wrote the story, age; top-level comments also show "N replies".
  - **Table of contents labels:**
    - Level 1: `<rank>. <title> — <points> pts · <n> comments`
    - Level 2: `<author> · <n> replies: <first ~60 characters>…`
  - **Story header links:** Article (only if the story has a URL), HN thread, Save to Instapaper. The Instapaper link points at the article URL, or at the HN thread for text-only posts.
  - **Notes:** "N comments are not included in this snapshot." or "Comments couldn't be loaded."
- **Metadata:**
  - `dc:title` "HN Top — 2026-10-11 21:00", `dc:creator` "Hacker News"
  - `dc:date`, `dc:identifier` `hn-top-20261011T2100`, `dc:language` `en`
- **CSS is minimal:**
  - Each reply level is indented 0.8em, with a thin grey left rule; capped at 6 levels, so deeper replies keep the last indent.
  - Each top-level comment starts with a thin grey rule above it.
  - Smaller text for the stats lines and comment headers.
  - No fonts or text colours, so the user's reader settings win.
- No images. Expected size: about 1 MB of XHTML for 30 stories, compressed in the EPUB.

## 6. Files on disk

- **Folder:** `DataStorage:getFullDataDir() .. "/hackernews"`, created on demand.
- **File name:** `HN Top 2026-10-11 2100.epub`. Sorts by date and has no colons, so it's safe on FAT filesystems.
- **Writing:** build into `<name>.part`, rename only on success; leftover `.part` files are removed at the start of each refresh.
- **Pruning:**
  - Keeps the newest N digests of the feed, and only ever touches files matching our own name pattern.
  - Deletes go through KOReader's `FileManager:deleteFile(path, true)`, which also removes the per-book settings folder, the History entry and any collection entry.

## 7. KOReader APIs used (all in v2026.07.2)

| API | Purpose |
|---|---|
| `WidgetContainer` plugin, `ui.menu:registerToMainMenu` | menu |
| `G_reader_settings` | three settings |
| `NetworkMgr:runWhenOnline` | Wi-Fi |
| `Trapper:wrap`, `:info`, `:dismissableRunInSubprocess` | progress, cancelling, background requests |
| `socket.http`, `ssl.https`, `socketutil`, `ltn12` | HTTP |
| `rapidjson` | JSON |
| `ffi/archiver` `Writer` | EPUB zip |
| `DataStorage`, `lfs` | files |
| `ConfirmBox`, `InfoMessage` | dialogs |
| `ReaderUI:showReader` (or the file browser's own way of opening files) | opening a digest |
| `FileManager:deleteFile` | pruning |

## 8. Testing

- **Unit tests** (busted, desktop, no KOReader), using recorded API responses.
  - The responses captured during research were **not** committed: they lived in session scratch space.
  - Capture fresh ones when the tests are written. They should include a thread whose Algolia tree is missing replies under flagged comments, a job post and an Ask HN post.
  - `model`: ordering by `kids`, appended new comments, `missing_count`, deleted-with-replies, unknown types.
  - `sanitize`: allowlist, entities, unbalanced tags, script/style, `javascript:` links.
  - `render`/`epub`: golden XHTML snippets; the package passes `epubcheck` in CI.
  - `digest`: fake `fetch` returning errors, timeouts and cancellation; checks that nothing is left behind.
- **On a device (manual):** refresh time, first-open time, TOC with ~1,500 entries, chapter-level navigation, link popup and QR codes.

## 9. Out of scope for v1

- Concurrent fetching (`httpasync`, once it's in stable)
- Scheduled or automatic refresh, gesture actions
- Article extraction
- Login, voting and replying
- Kobo's native Instapaper integration
- Refreshing a single thread, poll options, images
- Rewriting links to other HN threads as internal links

## 10. To validate

**Device check of a test digest** (pending with the user; generate one with `python3 tools/build_digest.py`):
1. The file browser shows the digest's title. The prototype uses UTC; the plugin will use local time.
2. Tapping a title on the front page jumps to the story (not a footnote popup). "Go back to previous location" returns to the front page.
3. Table of contents: how long labels are truncated or wrapped, and how expand/collapse feels with ~470 entries.
4. "Next chapter" by comment, and by story using the settings in §2.4.
5. The link popup's "QR code" button for Article, HN thread and Save to Instapaper. Scanning the Instapaper link with a phone signed in to instapaper.com should save the article.
6. On e-ink: reply indentation and rules, long code blocks, open time, and that the reading position is remembered.

**During implementation:**
- Refresh duration on a real device (all timings so far are from a server).

## 11. Defaults awaiting the user's review

Chosen by Claude and not yet confirmed; all easy to change:
- 30 stories per digest; keep 5 digests per feed; Top as the default feed.
- Feeds offered: Top, Best, New, Ask, Show (Jobs left out).
- Ages relative to the fetch time; the fetch time is in the title.
- Reply indentation capped at 6 levels.
- "[deleted]" shown only for deleted comments that still have replies.
- A failed story item is left out ("29 of 30 stories"); a failed thread keeps its story, with a note.
