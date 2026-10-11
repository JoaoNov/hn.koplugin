# HN plugin for KOReader: research

Research notes feeding the design step. Collected 2026-10-11.

- **Sources** are pinned to the commits listed in [References](#8-references).
- **Timings** come from a cloud container, not an e-reader. Expect devices on Wi-Fi to be slower.
- Story and comment IDs are from that day's front page.

## 0. Status

> **The decisions now live in [design.md](design.md) §1.** This table records the recommendations made during research. Several were later changed by explicit choices:
> - comments come from **Algolia**, ordered with Firebase `kids`, and the digest notes how many are missing (design D5);
> - story details come from Firebase items, not an Algolia batch search (D4);
> - articles get links only (D6).

| Topic | Recommendation at research time |
|---|---|
| Feasibility | Feasible. A read-only client is moderate work, about 1–1.5k lines of Lua (the size of `kagi-news.koplugin`). |
| Scope v1 | **Read-only.** No login, voting or replying (§2.4). Adopted as design D2. |
| Story lists | Firebase for the IDs in rank order, plus one Algolia search for the story details (§2.2). *Changed: see design D3–D4.* |
| Comment threads | Parse the HN item page HTML, falling back to walking the Firebase tree (§2.3). *Changed: see design D5.* |
| Reader mode | No free extractor gives clean output on every site (§4). *Decided: links only, design D6.* |
| Instapaper | **QR-code handoff** to `instapaper.com/hello2?url=…` (§5.4). Adopted as a plain link in the digest, design D6. |

## 1. Prior art

- **No dedicated HN reader plugin exists** in KOReader core, in the 127 `koreader/contrib` entries, or on the web.
  - The nearest is [morningpaper.koplugin](https://github.com/fiksr/morningpaper.koplugin), which has an "HN Top" preset in a daily EPUB. Its README doesn't mention comment threads.
  - "The Hacker News" in `technews.koplugin` and `zhifou.koplugin` is the security news site, not HN.
- **Templates in contrib:**
  - `kagi-news.koplugin` (~1.4k lines): API → `Menu` list → `ScrollHtmlWidget` viewer.
  - `quickrss.koplugin` and `rssreader.koplugin` (22k lines, too large to copy from) follow the same pattern.
  - `instapaper.koplugin` handles Instapaper login and adds a link-dialog button (§5.2).
- **Templates in core:**
  - `frontend/ui/wikipedia.lua`: HTML → EPUB with concurrent image downloads, opened in the reader.
  - `newsdownloader.koplugin`: URL → EPUB.
  - `wallabag.koplugin`: adds a button to the reader's external-link dialog.
- **[Harmonic-HN](https://github.com/SimonHalvdansson/Harmonic-HN)** (Kotlin Multiplatform, Apache-2.0, which can be used in AGPL-3.0 KOReader code):
  - Story lists from Firebase.
  - Comments from Algolia, plus a partial repair (§2.3).
  - Login, voting and replying by scraping HN's HTML forms, including a captcha flow.
  - Reader mode via Mozilla Readability.js in a WebView. KOReader has no JS engine.

## 2. HN data

### 2.1 Endpoints

| Source | Endpoint | Returns |
|---|---|---|
| Firebase (official) | `hacker-news.firebaseio.com/v0/{top,new,best,ask,show,job}stories.json` | ID lists of 500 / 500 / 200 / 33 / 163 / 31 (snapshot) |
| Firebase | `/v0/item/{id}.json` | One item. `kids` lists child IDs **in HN's ranked order**. |
| Algolia | `hn.algolia.com/api/v1/items/{id}` | A whole comment tree in one request, but incomplete (§2.3) |
| Algolia | `hn.algolia.com/api/v1/search?tags=…` | Story metadata in bulk |
| HN website | `news.ycombinator.com/item?id={id}` | The thread exactly as HN shows it: ranked, with `indent="N"` depth markers |

### 2.2 Story lists (measured)

- **One request per item:** about 170 ms each. The 30 front-page items took **5.1 s** one after another and **0.85 s** at 10 concurrent requests.
- **Two requests are enough:**
  1. Firebase `topstories.json` for the rank order.
  2. Algolia `search?tags=story,(story_<id1>,story_<id2>,…)&hitsPerPage=50` for title, URL, points and comment count. This took 0.5 s and 26 KB, and returned 29 of 30; the missing one was a **job** post, which can be fetched from Firebase.
- **Pitfall:** the `story,` prefix is required. Without it, the `story_<id>` tag also matches every comment in those threads (2,935 hits).
- Algolia's `tags=front_page` returns the same 30 stories, but **not in HN's rank order**.

### 2.3 Comment threads (measured on story 50040547, which had 618 comments)

**Algolia's tree is incomplete.**

| | Count |
|---|---|
| Live comments in Firebase | 617 (plus 33 flagged and 18 deleted) |
| Live comments in Algolia's tree | 470 |
| **Missing** | **147 (24%)** |
| …sitting under 9 flagged ("dead") comments | 144 |
| …less than 5 minutes old (indexing delay) | 3 |

Algolia drops a flagged comment **together with all of its live replies**. HN's own page shows those replies under a `[flagged]` placeholder.

- **Ordering:** Algolia returns top-level comments in posting order. Firebase `kids` matched the order on the HN page, apart from ranking that shifted between the two fetches. Algolia's ordering of nested replies wasn't checked.
- **Harmonic's repair:** `MissingTopLevelComments.kt` re-adds at most 8 missing **top-level, live** comments, without their replies. Flagged branches stay lost there too.

| Way to load a thread | Requests | Complete | HN order | Measured |
|---|---|---|---|---|
| Algolia `items/{id}` | 1 | No | No | 240 KB, 1.5 s |
| Algolia + the story's Firebase `kids` (Harmonic's approach) | 2 | No | Top level only | about 2 s |
| Walk the whole Firebase tree | 668 | Yes | Yes | 18.8 s at 10 concurrent requests, 12 levels deep |
| **HN item page HTML** | 1 | Yes | Yes | 929 KB, 1.8 s, 634 rows, not split into pages at this size |

### 2.4 Writing to HN (out of scope for v1)

- There is no API. Login, voting and replying mean scraping HTML forms (`fnid`, auth tokens) and keeping cookies; see Harmonic's `HackerNewsActionRepository.kt`.
- HN can demand a captcha, which can't be solved without a browser.
- `robots.txt` sets `Crawl-delay: 30` and disallows `/login`, `/vote`, `/reply`, `/fave`, `/flag`, `/hide`, among others. Reading `/item` and `/news` is allowed, but should be throttled.

## 3. KOReader platform

Paths are from `koreader/koreader` master. The latest stable release is **v2026.07.2**.

| Need | Building block | In stable? |
|---|---|---|
| Plugin skeleton | `plugins/hello.koplugin` (`_meta.lua`, `main.lua`, registers itself in the main menu) | yes |
| Simple HTTP(S) | LuaSocket / LuaSec, `frontend/socketutil.lua` | yes |
| Network on demand | `NetworkMgr:runWhenOnline` / `willRerunWhenOnline` | yes |
| Fetches the user can cancel | `Trapper:wrap`, `Trapper:dismissableRunInSubprocess` (`frontend/ui/trapper.lua`) | yes |
| Concurrent fetching | `frontend/httpasync.lua`: `fetch_url` and `fetch_many` (10 at a time by default), based on coroutines and `socket.select` | **master only** |
| JSON | `rapidjson` (C), `json` | yes |
| HTML parsing | `htmlparser` (used by newsdownloader) | yes |
| Markdown → HTML | `frontend/apps/filemanager/lib/md.lua` | yes |
| Building an EPUB | `ffi/archiver` (used by `wikipedia.lua`) | yes |
| List UI | `ui/widget/menu` (OPDS, kagi-news) | yes |
| Showing HTML | Full reader: `ReaderUI:showReader(file)` (crengine). In-plugin view: `ScrollHtmlWidget` / `HtmlBoxWidget` (MuPDF, can report link taps). | yes |
| Button in the link popup | `ReaderLink:addToExternalLinkDialog(id, fn)` (`readerlink.lua:1629`; used at `wallabag.koplugin/main.lua:143`) | yes |
| QR code | `ui/widget/qrmessage` (`QRMessage:new{ text, width, height }`) | yes |

**Constraints:**
- The UI is single-threaded. Every fetch must go through Trapper/subprocess or `httpasync`, or the screen freezes.
- `httpasync` is master-only, so a plugin targeting stable needs a sequential fallback, or must carry its own copy of the file.
- `httpasync` opens a new connection per request (`Connection: close`) and does not verify TLS certificates (`verify = "none"`).

**Displaying threads, two options:**
- **Open a generated HTML/EPUB file in the full reader.** Pagination, fonts, table of contents, highlights, saved position and in-document links all come for free.
  - Collapsing and expanding threads is impossible, so navigation would rely on the table of contents and anchor links.
- **Show it in `ScrollHtmlWidget`.** Simpler, but MuPDF lays out the whole document at once, so it is likely slow on large threads. Not measured.

## 4. Reader mode (article extraction)

Tested on 8 links from that day's front page:
- an [anderegg.ca blog post](https://anderegg.ca/2026/10/08/i-guess-im-using-webp-now)
- The Verge
- Ars Technica
- Medium
- MIT News
- Terence Eden's blog (shkspr.mobi)
- a GitHub repo
- a PDF

| Option | Access | Result | Notes |
|---|---|---|---|
| Raw page HTML → crengine | none | not measured | newsdownloader's approach. Fine for blogs, poor for JavaScript-heavy sites. |
| **r.jina.ai** | 20 requests/min without a key. A free key gives 500/min and 10M free tokens. | Default mode: 5 of 8 returned text.<br>Clean: blog, MIT News, PDF (as Markdown).<br>Full of site menus and footers: Ars, Terence Eden.<br>Failed: Verge and GitHub (keyless access blocked per domain), Medium (Cloudflare challenge). | Clean output is Markdown only; HTML output is the raw page. Keyless requests that miss Jina's cache also got a "bad IP reputation" 401 from this server. |
| **Instaparser** (Instapaper's parser as an API) | API key required. Free plan: 1,000 credits/month, 1 request/s. | **8 of 8 clean**, with title, author and date, including Verge, Medium, GitHub and the PDF. Small leftovers on Ars and Verge. | Tested through its public preview page. Its parser is "built on the same engine" as Instapaper. |
| Diffbot | Token required. Free plan: 10k credits/month, 5 requests/min. | untested | The rate limit is tight. |
| FiveFilters | The free service is **discontinued** (HTTP 410) | n/a | Paid options (RapidAPI, Feed Control) or self-hosting. `quickrss`'s default endpoint is dead. |

**Jina's cleaning options** (from [`jina-ai/reader`](https://github.com/jina-ai/reader) source):
- **Default mode (`content`):** runs Mozilla Readability, but **only keeps the result if it is at least 30% of the full page's text**. Otherwise it returns the whole page (`src/services/snapshot-formatter.ts`).
- **Explicit `markdown` format** skips Readability entirely.
- **There is no switch to force Readability.**
- **Selector options** (`X-Target-Selector` / `X-Remove-Selector`):
  - Generic rules such as `article, main` or `header, nav, footer, aside, …` cleaned Terence Eden's blog.
  - They **cut Ars off mid-article** (it lost the "Mission control" section onward).
  - They **did not clean Verge**.
- `X-Preset: reader` made no difference; `X-Respond-With: readerlm-v2` needs an API key.
- Conclusion: getting clean output from Jina would take per-site selector rules, which means ongoing maintenance.

**Key handling:** each user would have to bring their own key. A key bundled in a public plugin would be shared quota and would leak.

## 5. Instapaper

### 5.1 Kobo's built-in integration

- **Setup:** More → My Articles → Link with Instapaper, then enter the code at `kobo.com/instapaper` or scan the QR code. Shipped in August 2025 (firmware 4.38.23429 for older models, 4.43.23418 for newer ones).
- **Syncs** Instapaper's **Home, Liked and Archive** lists. Not folders, tags, highlights or notes. Not videos, emails or PDFs (Instapaper's and Kobo's help pages each list some of these).
- On the Kobo, articles can be liked, archived and deleted. A **free** Instapaper account works.
- So a saved article must land in **Home** (no folder) for the Kobo to show it.

### 5.2 Official API routes

| Route | User setup | Status | Notes |
|---|---|---|---|
| Simple API `POST /api/add` (`username`, `password`, `url`, optional `title` and `selection`) | none | v1, long-term support | Returns 201 / 400 (including rate limiting) / 403 / 500. The terms forbid storing passwords. Accounts without a password accept **any** password. |
| v2 `POST /api/2/bookmarks` with a personal access token | Create a private ("Owner Only") app and generate a token | current | Also unlocks `GET /api/2/bookmarks/{id}/parse` (cleaned article HTML), free for personal use. |
| v2 OAuth 2 sign-in flow | Sign in on Instapaper's page | current | Needs Instapaper's manual app approval, a public `https://` callback and a server-held client secret, i.e. a backend. |
| v1 xAuth | developer key and secret, then email and password | disabled on 2027-09-30 | dead end |

**Terms that matter:**
- Only saves the user explicitly requested, one item at a time ("automatically adding bookmarks from RSS feeds is not permitted").
- Only published API methods may be used, and the website must not be scraped.
- Passwords must not be stored.

**Existing plugin:** [`instapaper.koplugin`](https://github.com/omer-faruq/instapaper.koplugin) (contrib, v1.7.0) already supports token login and an offline queue, and registers "Add to Instapaper" in the reader's link popup (`addToExternalLinkDialog("45_add_to_instapaper", …)`). Users who have it get that button on links inside HN thread documents at no cost to us.

### 5.3 Reusing the Kobo's own link (rejected)

Verified against firmware 4.45.23697 and live endpoints:

- `Kobo eReader.conf`:
  - `[OneStoreServices] instapaper_env_url=https://www.instapaper.com/api/kobo`, set from Kobo's server config.
  - `[Instapaper] AccessToken=@ByteArray(…)`, encrypted with AES-128-ECB using a key derived from the device serial number and a fixed salt (documented by readeckobo and kobeck). KOReader could decrypt it.
- **The private API** follows a Pocket-style scheme: `POST /api/kobo/{get,download,send}`, where `send` with `{"action":"add","url":…}` adds an article.
- **Live check:** it requires `access_token` **and Kobo's `consumer_key`**, which is compiled into `libnickel`. Without the key it returns 400; with a fake key and token, 403.
- **Rejected:** it would impersonate Kobo's app on an unpublished API, which breaks Instapaper's terms and risks revocation for Kobo's integration and the user's link. It also only works on Kobo devices and breaks whenever Kobo changes the storage or keys.

### 5.4 Decision: QR-code handoff

- **Flow:** "Save to Instapaper" on an article shows a `QRMessage` encoding `https://www.instapaper.com/hello2?url=<percent-encoded article URL>`. The user scans it with a phone that is signed in to instapaper.com, and the article is saved.
- **Why this one:** no login, key or stored secret on the e-reader. It works on every device, and every save is an explicit action by the user.
- **Verified:** when signed out, `hello2` shows "Please sign in to Instapaper to save this page".
- **Alternative URL:** `/edit?url=…` redirects to the login page when signed out, then shows an edit form.
- **Not verified:**
  - what a signed-in save looks like;
  - whether the Instapaper phone app opens these links itself;
  - whether a `title` parameter is supported.

## 6. Open questions for design

1. **Thread display:** a document in the full reader or `ScrollHtmlWidget`, and how to navigate without collapsing.
2. **Parsing HN pages:** Lua pattern matching or `htmlparser` for the ~1 MB item page, memory use on device, and how HN handles threads larger than ~630 comments (page splitting not checked).
3. **Fetching:** carry our own copy of `httpasync`, require KOReader master, or fall back to sequential requests on stable. Measure on a real device.
4. **Offline cache:** file layout, how long entries stay valid, and re-fetching a stale thread.
5. **Reader mode default:** raw HTML only, or optional Jina / Instaparser with the user's own key.
6. **QR handoff:** confirm a signed-in save from a phone browser and from the Instapaper app.
7. **Integration hooks:** our own link-popup button so HN links in any document open in the plugin, and coexistence with `instapaper.koplugin`.

## 7. Distribution

- `koreader/contrib` entries are git submodules pointing at the plugin's own repo, and need a README (plus a compatibility note if the plugin is device-specific).
- Plugins are installable through the AppStore plugin.
- Licensing: KOReader is AGPL-3.0, so this plugin should be too. Harmonic's Apache-2.0 code is compatible to port from.

## 8. References

**KOReader** (master [`0deae50`](https://github.com/koreader/koreader/tree/0deae50039d414c5fbd179aec7096fd798b4ff37); stable [`v2026.07.2`](https://github.com/koreader/koreader/tree/v2026.07.2))
- [`frontend/httpasync.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/httpasync.lua)
- [`frontend/ui/wikipedia.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/ui/wikipedia.lua)
- [`frontend/ui/trapper.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/ui/trapper.lua)
- [`frontend/ui/network/manager.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/ui/network/manager.lua)
- [`frontend/apps/reader/modules/readerlink.lua#L1629`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/apps/reader/modules/readerlink.lua#L1629)
- [`frontend/ui/widget/qrmessage.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/ui/widget/qrmessage.lua)
- [`frontend/ui/widget/scrollhtmlwidget.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/ui/widget/scrollhtmlwidget.lua)
- [`frontend/apps/filemanager/lib/md.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/frontend/apps/filemanager/lib/md.lua)
- [`plugins/newsdownloader.koplugin/epubdownloadbackend.lua`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/plugins/newsdownloader.koplugin/epubdownloadbackend.lua)
- [`plugins/wallabag.koplugin/main.lua#L143`](https://github.com/koreader/koreader/blob/0deae50039d414c5fbd179aec7096fd798b4ff37/plugins/wallabag.koplugin/main.lua#L143)
- [`plugins/hello.koplugin`](https://github.com/koreader/koreader/tree/0deae50039d414c5fbd179aec7096fd798b4ff37/plugins/hello.koplugin)

**Contrib**
- [koreader/contrib](https://github.com/koreader/contrib) (README covers submission rules)
- [kagi-news.koplugin](https://github.com/ysfsvm/kagi-news.koplugin/tree/403c6b3298a809687e475e66095afee17b975d83)
- [quickrss.koplugin](https://github.com/qewer33/quickrss.koplugin)
- [rssreader.koplugin](https://github.com/omer-faruq/rssreader.koplugin)
- [webbrowser.koplugin](https://github.com/omer-faruq/webbrowser.koplugin)
- [instapaper.koplugin](https://github.com/omer-faruq/instapaper.koplugin/tree/14dcfd5c07ed3db52c1d9d80586e67f66edb0af9)
- [appstore.koplugin](https://omer-faruq.github.io/appstore.koplugin/)
- [morningpaper.koplugin](https://github.com/fiksr/morningpaper.koplugin)

**Harmonic-HN** ([`34e5b42`](https://github.com/SimonHalvdansson/Harmonic-HN/tree/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99)), all under `core/src/commonMain/kotlin/com/simon/harmonichackernews/network/`:
- [`HackerNewsApi.kt`](https://github.com/SimonHalvdansson/Harmonic-HN/blob/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99/core/src/commonMain/kotlin/com/simon/harmonichackernews/network/HackerNewsApi.kt)
- [`StoryFeedRepository.kt`](https://github.com/SimonHalvdansson/Harmonic-HN/blob/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99/core/src/commonMain/kotlin/com/simon/harmonichackernews/network/StoryFeedRepository.kt)
- [`CommentThreadRepository.kt`](https://github.com/SimonHalvdansson/Harmonic-HN/blob/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99/core/src/commonMain/kotlin/com/simon/harmonichackernews/network/CommentThreadRepository.kt)
- [`MissingTopLevelComments.kt`](https://github.com/SimonHalvdansson/Harmonic-HN/blob/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99/core/src/commonMain/kotlin/com/simon/harmonichackernews/network/MissingTopLevelComments.kt)
- [`HackerNewsActionRepository.kt`](https://github.com/SimonHalvdansson/Harmonic-HN/blob/34e5b42483cd259c1159bc9d9f2c8b9796f3ef99/core/src/commonMain/kotlin/com/simon/harmonichackernews/network/HackerNewsActionRepository.kt)

**HN APIs**
- [HackerNews/API (Firebase)](https://github.com/HackerNews/API)
- [HN Search API (Algolia)](https://hn.algolia.com/api)
- [news.ycombinator.com/robots.txt](https://news.ycombinator.com/robots.txt)

**Article extraction**
- [Jina Reader](https://jina.ai/reader/)
- [`jina-ai/reader` `snapshot-formatter.ts`](https://github.com/jina-ai/reader/blob/1574bfd380d249c86c82db4dace0d9c8fe17e2b1/src/services/snapshot-formatter.ts) (the 30% Readability rule)
- [`crawler-options.ts`](https://github.com/jina-ai/reader/blob/1574bfd380d249c86c82db4dace0d9c8fe17e2b1/src/dto/crawler-options.ts) (all request headers)
- [Instaparser](https://www.instaparser.com/), [Instaparser docs](https://www.instaparser.com/docs)
- [Diffbot pricing](https://www.diffbot.com/pricing/)
- [FiveFilters Full-Text RSS](https://www.fivefilters.org/full-text-rss/)
- [Mozilla Readability](https://github.com/mozilla/readability)

**Instapaper**
- Overview: [API intro](https://www.instapaper.com/developers/overview/introduction), [authentication](https://www.instapaper.com/developers/overview/authentication), [API terms](https://www.instapaper.com/developers/overview/api-terms), [accounts & conventions](https://www.instapaper.com/developers/overview/accounts-and-conventions)
- Reference: [v2 bookmarks](https://www.instapaper.com/developers/v2/reference/bookmarks), [v2 errors](https://www.instapaper.com/developers/v2/reference/errors), [Simple API: adding URLs](https://www.instapaper.com/developers/v1/simple-api/adding-urls)
- Kobo: [Instapaper on Kobo](https://www.instapaper.com/docs/ereaders/kobo), [Kobo help: Use Instapaper](https://help.kobo.com/hc/en-us/articles/33359968957463-Use-Instapaper-with-your-Kobo-eReader)
- Launch coverage: [The eBook Reader](https://blog.the-ebook-reader.com/2025/08/26/latest-kobo-software-update-adds-instapaper-support/), [Engadget](https://www.engadget.com/mobile/tablets/kobo-ereaders-are-swapping-out-pocket-for-instapaper-190615508.html), [Android Authority](https://www.androidauthority.com/kobo-instapaper-integration-roll-out-3592013/)

**Kobo's private Instapaper API** (reverse-engineered by third parties; background for §5.3)
- [eleith/readeckobo](https://github.com/eleith/readeckobo/tree/0ca37ee0315309f0d317b33aedee990384aaff0f) (endpoints, token format)
- [Lukas0907/kobeck](https://github.com/Lukas0907/kobeck)
- [calibre-web `cps/kobo.py#L1233`](https://github.com/janeczku/calibre-web/blob/6e840acbda8d62fdd159bf3855c01872d629a914/cps/kobo.py#L1233)
- [Calibre-Web-Automated #585](https://github.com/crocodilestick/Calibre-Web-Automated/issues/585)
- Firmware inspected: `kobo-update-4.45.23697.zip` (kobo13), served by Kobo's `UpgradeCheck` API
