# Design: hn.koplugin v1

Agreed design, 2026-10-11; updated to match the implementation, 2026-10-12. Builds on [research.md](research.md).

**Status**
- **Implemented** in Lua as designed (§3). Deviations from the original contracts are folded into this document; open questions from implementation are in §12.
- **Verified:**
  - 69 unit tests pass (busted under LuaJIT), and luacheck reports nothing (§8).
  - Run inside KOReader: nightly v2026.07.2-238 (Linux x86_64) under Xvfb, against the live APIs through a local relay (§8). The full flow works there. §10 lists what that run covered.
  - Output fidelity: built from the same recorded responses, the Lua digest matches `tools/build_digest.py`'s after XML normalization. The one difference is a prototype bug: it adds spaces around inline tags in TOC excerpts.
- **Not verified:** anything on an e-ink device (§10).
- **Waiting on:** the user's device check (§10) and a decision on §12.1.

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
| D6 | **Article:** links only, to the article, the HN thread and "Save to Instapaper" (`instapaper.com/hello2?url=…`). QR codes come from KOReader's own link popup. | No extraction service, no key, no plugin code (research §4, §5.4). See §12.1 for a limitation found in implementation. |
| D7 | **One feed per digest**, chosen in settings: Top (default), Best, New, Ask, Show. | Each file stays a manageable size. |
| D8 | **Every refresh writes a new dated file; keep the newest N digests, across all feeds, by fetch time.** | Reading position and highlights in older digests survive; one simple limit on what accumulates. |
| D9 | **Requests run one at a time, each in a cancellable background process** (`Trapper:dismissableRunInSubprocess`), with progress shown between requests. All file writing happens in the main process. | Uses only APIs that are in stable KOReader. The UI stays responsive and a cancel takes effect immediately. A cancel kills the background process with no chance to clean up, so it must never be the one writing files. |
| D10 | **When done, ask "Open now?"** | Never yanks the user out of a book they're reading. |
| D11 | **Table of contents:** level 1 = stories with HN stats, level 2 = top-level comments. | Jump list per story; "next chapter" can step through stories or comments. |
| D12 | **Files go in `<KOReader data dir>/hackernews/`.** | Same convention as newsdownloader; on Kobo, kept out of the device's own library. |
| D13 | **Target KOReader v2026.07.2 or later. No master-only APIs** (e.g. `httpasync`). | Stability. |

## 2. User experience

### 2.1 Menu (Tools → Hacker News)

- **Refresh: HN Top.** The label shows the selected feed.
- **Open latest.** Opens the newest digest of the selected feed; greyed out when there is none.
- **Settings:** Feed (Top · Best · New · Ask · Show) · Stories per digest (30; 1–100) · Digests to keep (10, across all feeds; 1–20).

The menu is available both in the file browser and in the reader.

### 2.2 Refresh flow

1. `NetworkMgr:runWhenOnline` brings up Wi-Fi if needed.
2. Progress: "HN Top: loading the story list…", then "HN Top: story 7 of 30…", each with "Tap to cancel."
3. **Success:** "HN Top: 30 stories ready. Open now?" (or "29 of 30 stories") with [Later] [Open].
4. **Cancel:** "HN Top: refresh cancelled." for 2 seconds. **Failure:** "HN Top: refresh failed." and the reason. Nothing is written in either case, and earlier digests are untouched.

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

- Times are local. Ages are relative to the fetch time, which appears in the title.
- "OP" marks the story's author.
- These match what Harmonic shows: rank, title, site, points, comments, age, author; and on comments, author, age and OP.

### 2.4 How Harmonic's interactions map

| Harmonic | Digest in KOReader |
|---|---|
| Story list | Front-page chapter, or the table of contents |
| Open a thread / go back | Tap the title link / "Go back to previous location" (Back key, menu, or optional swipe) |
| Next top-level comment | "Next chapter" (default gesture: multi-swipe down-up-down) steps through every contents entry, i.e. comment by comment. To step story by story: in the Table of contents settings, limit "Progress bars: N ticks" to level 1 and turn on "Bind chapter navigation to ticks". |
| Open the article, save it for later | Link popup → built-in "Show QR code" button |
| Collapse threads, vote, reply | Not available (snapshot, read-only) |

## 3. Architecture

```
main.lua            KOReader glue: menu, settings, network, progress, opening and deleting files
  │  injects: fetch(url) → body | nil, err   (subprocess per request; socket.http)
  │           json_decode (rapidjson), new_zip_writer (ffi/archiver), fs (lfs),
  │           delete_file(path), progress(i, n), fetched_at
  ▼
hackernews/digest.lua     refresh use case: build(args) → result | nil, err
  ├─ hackernews/source.lua    HN endpoints → decoded JSON         (the only module that makes requests)
  ├─ hackernews/model.lua     JSON → Story/Comment model          (the only module that knows field names)
  ├─ hackernews/sanitize.lua  untrusted HTML → well-formed XHTML; escaping; http(s) check
  ├─ hackernews/render.lua    model → book: XHTML pages, TOC tree, CSS, metadata
  ├─ hackernews/epub.lua      book → EPUB package (through the injected zip writer)
  └─ hackernews/library.lua   digest files: naming, temp file + rename, list, latest, prune
hackernews/config.lua      endpoints, link templates, feeds, defaults
hackernews/entities.lua    HTML 4.01 named character references (generated data)
```

**Rules:**
- Only `main.lua` touches KOReader. Everything under `hackernews/` is plain Lua, with KOReader's services passed in, and may require other `hackernews/` modules. It is unit-tested with busted on a desktop against recorded responses.
- Data flows one way: fetch → model → render → package → file.
- What we know about external services lives in two places only: URLs in `config.lua`, response field names in `model.lua`. The sanitizer makes **no** assumptions about HN's markup (§4.2).
- Modules live under `hackernews/` because KOReader puts every plugin's folder on one shared module path, so a generic name like `model.lua` could collide with another plugin's.
- KOReader names a plugin after its folder, so the plugin is `hn` (from `hn.koplugin`); `_meta.lua` must not set `name` (deprecated and ignored).

### 3.1 Module contracts

| Module | API |
|---|---|
| `source` | `new{fetch, json_decode}` · `:feed(feed_id)` · `:item(id)` · `:thread(id)` → decoded value, or `nil, err` (`fetch`'s error passed on unchanged) |
| `model` | `story_ids(feed, count)` → ids · `has_comments(item)` → bool · `story(item, thread, thread_failed)` → `Story`, or `nil` (deleted, dead or unusable) |
| `sanitize` | `fragment(html)` → XHTML · `plain(html)` → text · `escape(text)` → XML text · `http_url(url)` → URL or `nil` |
| `render` | `digest{feed, fetched_at, stories}` → book `{title, identifier, date, pages = {{href, xhtml}}, toc = {{label, href, children}}, css}` |
| `epub` | `write(new_zip_writer, path, book)` → `true`, or `nil, err` |
| `library` | `new{dir, fs, delete_file}` · `:save(feed_name, time, write)` → path, or `nil, err` · `:list([feed_name])` → paths, newest first · `:latest(feed_name)` · `:prune(keep)` |
| `digest` | `build{source, library, new_zip_writer, feed, count, fetched_at, progress}` → `{path, story_count, requested_count}`, or `nil, err` · `CANCELLED` (the error a cancelled `fetch` returns) |

**Data model:**
- `Story = {id, title, url, domain, by, time, score, comment_count, text_html, comments, missing_count, comments_failed}`; `url` is an http(s) URL or nil.
- `Comment = {id, by, time, text_html, is_op, reply_count, replies}`

## 4. Refresh pipeline

1. `ids = model.story_ids(source:feed(feed), count)`. If the list fails to load, abort.
2. For each id, with `progress(i, n)`:
   - `item = source:item(id)`; on failure the story is left out.
   - `thread = source:thread(id)`, only if `model.has_comments(item)`.
   - `model.story(item, thread, thread_failed)`.
3. If no story loaded, abort.
4. `render.digest`, then `library:save`: removes leftover `*.part` files, has `epub.write` write `<name>.part`, then renames it.
5. Back in `main.lua`: `library:prune` keeps the newest N digests of any feed, never deleting the open document (§6); then "Open now?".

This is at most `1 + 2N` requests: 61 for 30 stories. Each request uses socketutil's file-download timeouts (15 s per block, 60 s total).

### 4.1 Model rules (defensive)

- **Every field is optional and type-checked.** A missing value, a JSON null (which decoders return as a sentinel, not `nil`) or a value of the wrong type counts as absent. A missing title becomes "(untitled)". Unknown item types (job, poll, …) are kept as plain stories.
- **Deleted or dead stories are skipped**, as are items without a numeric id.
- **Top-level order:** by position in `item.kids`. Algolia top-level comments missing from `kids` (too new) go at the end, in the order received.
- **Replies:** in the order received.
- **Comments without text:** shown as "[deleted]" if they have replies; otherwise dropped. A comment node without a numeric id is dropped with its replies.
- **Counts:**
  - `missing_count = max(0, item.descendants − rendered count)`, or 0 if the thread failed to load. The note is factual: "N comments are not included in this snapshot".
  - `reply_count` is the number of rendered replies below a comment.
  - `is_op` is true when the comment's author is the story's author.
- **URLs:** only http(s) story URLs are kept; `domain` is the URL's host without `www.`.

### 4.2 HTML sanitization

- Story and comment text are treated as **untrusted, arbitrary HTML**.
- **Allowlist:**
  - `p pre` (blocks: opening one closes everything open, so blocks never nest), `br`, `i em b strong code`, plus `a` with `href` only, and only for `http(s)` links (checked after decoding the attribute).
  - Any other tag is removed but its text kept; `script` and `style` are removed with their content.
  - `blockquote` was dropped from the original allowlist: in XHTML 1.1 it may only hold blocks, HN never produces it, and the prototype also dropped it.
- **Output is always well-formed XHTML:** tags balanced and closed, no nested links, text escaped, characters XML forbids removed or replaced with U+FFFD.
- **Character references:** numeric ones and HTML 4.01's 252 named ones (plus `&apos;`) are decoded to UTF-8. Anything else stays literal text (`&` escaped).
- Plain Lua, no dependencies. Tested with captured fixtures, malformed and hostile inputs, and 5,000 random inputs checked for well-formedness.

### 4.3 Failure handling

| Failure | Behaviour |
|---|---|
| Feed list fails | Abort with a message; nothing written |
| A story's item fails | Story left out; the summary says "29 of 30 stories" |
| A story's thread fails | Story included, with "Comments couldn't be loaded." |
| No story loads | Abort with the last error; nothing written |
| Cancel | Abort at once; nothing written |
| Writing or renaming fails | Abort; temp file removed |

## 5. EPUB format

- **EPUB 2 with an NCX table of contents**, the same structure as KOReader's Wikipedia "Save as EPUB" (`frontend/ui/wikipedia.lua`), which crengine already handles well.
- **Files:**
  - `mimetype` (uncompressed), `META-INF/container.xml`
  - `OEBPS/content.opf`, `OEBPS/toc.ncx`, `OEBPS/style.css`
  - `OEBPS/front.xhtml`, plus `OEBPS/s<id>.xhtml` per story
- **Anchors:** `c<id>` on every comment; the top-level ones are the targets of the level-2 TOC entries. TOC labels live in the NCX, independent of what the headings say.
- **Markup:**
  - Comments form a flat list in document order: `<div class="c dN" id="c<id>">`, where `N` is the depth capped at 6. Each holds a header `<p class="h">` and a body `<div class="b">`.
  - Comment header: author (bold), "(OP)" if they wrote the story, age; top-level comments also show "N replies".
  - **Table of contents labels:**
    - Level 1: `<rank>. <title> — <points> pts · <n> comments`
    - Level 2: `<author> · <n> replies: <first ~60 characters>…`, cut at a word boundary.
  - **Story header links:** Article (only if the story has a URL), HN thread, Save to Instapaper. The Instapaper link points at the article URL, or at the HN thread for text-only posts.
  - **Notes:** "N comments are not included in this snapshot." or "Comments couldn't be loaded."
- **Metadata:**
  - `dc:title` "HN Top — Sun 11 Oct 2026, 21:00" (local time), `dc:creator` "Hacker News"
  - `dc:date` `2026-10-11`, `dc:identifier` `hn-top-20261011T2100`, `dc:language` `en`
- **CSS is minimal:**
  - Each reply level is indented 0.8em, with a thin grey left rule; capped at 6 levels, so deeper replies keep the last indent.
  - Each top-level comment starts with a thin grey rule above it.
  - Smaller text for the stats lines and comment headers.
  - No first-line indent on structural lines (front-page rows, stats lines, links, notes, comment headers); crengine's default stylesheet would indent them. Comment text keeps the user's paragraph style.
  - No fonts or text colours, so the user's reader settings win.
- No images. Measured: 30 stories with about 2,000 comments make a 320 KB EPUB.
- **epubcheck:** the package is valid except for one error, PKG-005: KOReader's zip writer (libarchive) adds an extra field to the `mimetype` entry. The Wikipedia EPUBs KOReader makes get the same error. crengine ignores it. See §12.3.

## 6. Files on disk

- **Folder:** `DataStorage:getFullDataDir() .. "/hackernews"`, created on demand.
- **File name:** `HN Top 2026-10-11 2100.epub`. Sorts by date and has no colons, so it's safe on FAT filesystems. Two refreshes in the same minute produce the same name; the second replaces the first.
- **Writing:** build into `<name>.part`, rename only on success; leftover `.part` files are removed at the start of each save.
- **Pruning:**
  - Keeps the newest N digests whatever their feed, ordered by the fetch time in their names, and only ever touches files matching our own name pattern.
  - Deletes go through KOReader's `FileManager:deleteFile(path, true)`. That removes the per-book settings folder and any collection entry. It keeps the History entry, dimmed, unless the user has turned on KOReader's "auto-remove deleted items from history"; a manual delete behaves the same way.
  - The document open in the reader is never deleted (compared by real path); a later refresh prunes it.
- After a refresh, the file browser is refreshed if it's open.

## 7. KOReader APIs used (all in v2026.07.2)

| API | Purpose |
|---|---|
| `WidgetContainer` plugin, `ui.menu:registerToMainMenu`, `sorting_hint = "tools"` | menu |
| `G_reader_settings` (`"hackernews"` table) | three settings |
| `SpinWidget` | number settings |
| `NetworkMgr:runWhenOnline` | Wi-Fi |
| `Trapper:wrap`, `:dismissableRunInSubprocess` | background requests, cancelling |
| `InfoMessage`, `ConfirmBox` | progress, messages, "Open now?" |
| `socket.http` (+ LuaSec for https), `socketutil` timeouts and `table_sink` | HTTP |
| `rapidjson.decode` | JSON |
| `ffi/archiver` `Writer` | EPUB zip |
| `DataStorage:getFullDataDir`, `libs/libkoreader-lfs` | files |
| `filemanagerutil.openFile(ui, file, nil, true)` | opening a digest, from the file browser or the reader |
| `FileManager:deleteFile`, `FileManager.instance:onRefresh` | pruning, refreshing the file list |
| `ffi/util` `realpath`, `template`; `gettext`, `logger` | helpers |

Every KOReader file these come from was diffed between v2026.07.2 and the nightly used for testing (commit `0deae50`); none of the differences touch these APIs.

## 8. Testing

- **Unit tests:** `busted` from the repository root; it runs under LuaJIT (`.busted`). Lint: `luacheck .`.
  - Fixtures in `spec/fixtures/` are API responses recorded on 2026-10-12. They cover an Ask HN post whose Algolia thread lacks 4 of its 9 comments, a link story with a reply tree whose `kids` include comments Algolia leaves out, and a job post. Desktop JSON comes from `lua-cjson`, which decodes null as a sentinel, as rapidjson does.
  - Cover: sanitizer (allowlist, references, hostile and malformed input, fuzzing), model (ordering, counts, nulls, mistyped fields), render (markup, links, notes, TOC labels, UTF-8 excerpts), epub (entries, OPF, NCX, failures), library (real files in a temp folder), digest (the failure table, cancelling, nothing left behind).
- **Inside KOReader:**
  - The nightly Linux build ran under Xvfb, driven with `xdotool`.
  - This sandbox can only reach the internet through an HTTP proxy, which LuaSocket can't use. So a local HTTPS relay with a self-signed certificate forwarded to the real APIs, and a test copy of the plugin had its endpoints pointed at it. KOReader's TLS path still ran; LuaSec doesn't verify certificates by default.
  - The digests it built were checked with epubcheck (§5).
- **On a device (manual):** §10.

## 9. Out of scope for v1

- Concurrent fetching (`httpasync`, once it's in stable)
- Scheduled or automatic refresh, gesture actions
- Article extraction
- Login, voting and replying
- Kobo's native Instapaper integration
- Refreshing a single thread, poll options, images
- Rewriting links to other HN threads as internal links

## 10. To validate

**Verified in KOReader's emulator** (nightly build, 600×800, greyscale; not e-ink):
- Menu in the file browser and the reader; settings persist across restarts; "Open latest" greyed out until a digest exists.
- **Refresh:**
  - 30 stories took 56 requests and 21 s through the local relay.
  - One background process at a time; each is reaped within a second of finishing.
  - After a cancel, the killed process is reaped within about 5 s.
  - Cancel and failure messages appear as specified.
- **Digest:** the file browser shows its title and "Hacker News" as author. It opened in 0.28 s (691 pages at that size).
- **Navigation:**
  - Tapping a front-page title jumps to the story, with no footnote popup; "Go back to previous location" returns.
  - TOC: stories expand to their comments, and an entry jumps to its comment. Labels are cut to one line, so long titles lose their stats.
- **Links:** the link popup offers "Show QR code". The Article and Save to Instapaper QR codes were decoded and hold the expected URLs, but see §12.1.
- **Pruning:** keeps the newest N across feeds (4 digests of Top and Ask, keep 2: the two oldest Top digests went), never touches the open digest, and removes `.sdr` folders.
- **Styling:** structural lines are no longer indented; comment paragraphs still follow the reader's style.

**Device check** (pending with the user):
1. Rendering on e-ink: reply indentation and rules, long code blocks, open time, and that the reading position is remembered.
2. Refresh duration on the device (all timings so far are from a server).
3. "Next chapter" by comment, and by story using the settings in §2.4.
4. Scanning the "Save to Instapaper" QR code with a phone signed in to instapaper.com saves the article.

## 11. Defaults (agreed 2026-10-12)

- 30 stories per digest; keep the newest 10 digests across all feeds; Top as the default feed.
- Setting ranges: 1–100 stories, 1–20 digests kept.
- Feeds offered: Top, Best, New, Ask, Show (Jobs left out).
- Ages relative to the fetch time; the fetch time is in the title.
- Reply indentation capped at 6 levels.
- "[deleted]" shown only for deleted comments that still have replies.
- A failed story item is left out ("29 of 30 stories"); a failed thread keeps its story, with a note.

## 12. Questions from implementation

1. **Open: links reach the QR code percent-decoded.** crengine's `ldomXPointer::getHRef` runs every non-`#` link through `DecodeHTMLUrlString`, so the Instapaper link's nested `url=` arrives decoded, as `hello2?url=https://…`.
   - Among 982 recent stories with over 20 points, 7 URLs (0.7%) would reach Instapaper changed. Most changes are harmless: a dropped `#fragment`, dropped tracking parameters, `%27` becoming `'`. One (`?f=true&p=272`) would save the wrong page.
   - **Options:**
     - (a) Accept it, as now.
     - (b) Undo the decoding inside the EPUB by encoding the nested URL twice. It's one line, and exact in today's KOReader. But it relies on crengine decoding exactly once: it breaks if KOReader changes that, and in any other reader.
     - (c) Build the Instapaper link when it's used. The plugin adds a "Save to Instapaper" button to KOReader's link popup through `ReaderLink:addToExternalLinkDialog`, the public hook the Wallabag plugin uses. The button encodes the link itself and shows its QR code.
       - It works for every link, including links inside comments, and it replaces the "Save to Instapaper" link in story headers (D6). It's about 20 lines in `main.lua`.
       - What remains: a URL whose own `%`-escapes carry meaning (e.g. `%26`) is still changed by crengine before the plugin sees it (at most 3 of the 982).
2. **Done: paragraph styling.** Structural lines have `text-indent: 0` (§5). Justified text still spreads a wrapped stats line; left as is.
3. **Accepted: epubcheck PKG-005**, from KOReader's zip writer (§5), as with KOReader's own Wikipedia EPUBs.
4. **Kept: `tools/build_digest.py`**, as a quick way to make test digests without KOReader. It may lag behind the plugin; it already lacks the §5 indentation rule.
