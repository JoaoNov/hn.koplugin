# Hacker News for KOReader

Turns a Hacker News feed into an EPUB digest that you read in KOReader's own reader, offline. The digest has a front page, one chapter per story with its comment thread, and a table of contents with every top-level comment.

## Install

Copy this folder to KOReader's `plugins/` folder as `hn.koplugin` (only `_meta.lua`, `main.lua` and `hackernews/` are needed), then restart KOReader. Requires KOReader v2026.07.2 or later.

## Use

**Tools → Hacker News:**
- **Refresh: HN Top.** Downloads the stories and their comments, then offers to open the digest. Tap the progress message to cancel.
- **Open latest.** Opens the newest digest of the selected feed.
- **Settings:** feed (Top, Best, New, Ask, Show), stories per digest, digests to keep.

**Reading a digest:**
- Tap a title on the front page to go to the story; use "Go back to previous location" to return.
- The table of contents lists the stories, each expanding to its top-level comments.
- Story links (Article, HN thread, and optional Save to Readeck / Save to Karakeep) open KOReader's link popup; **Show QR code** hands the link to your phone.

Set your self-hosted instance URLs under **Settings → Readeck instance URL** and **Karakeep instance URL**. Save links are hidden until a URL is set. Readeck uses `{instance}/bookmarks/unread?url=…` (session login on the phone, then confirm). Karakeep uses `{instance}/dashboard/bookmarks?url=…`; upstream Karakeep may ignore `?url=` today—use the browser extension if the QR page does not prefilled the link.

Digests are kept in KOReader's data folder, under `hackernews/`. On a Kobo, that's `/mnt/onboard/.adds/koreader/hackernews/`, which keeps them out of Kobo's own library.

## Development

The design is in [docs/design.md](docs/design.md), and [docs/testing.md](docs/testing.md) explains how to run the plugin in a desktop KOReader. Run the tests with `busted` and the linter with `luacheck .`.
