# Hacker News for KOReader

Turns a Hacker News feed into an EPUB digest that you read in KOReader's own reader, offline. The digest has a front page, one chapter per story with its comment thread, and a table of contents with every top-level comment.

## Install

Copy this folder to KOReader's `plugins/` folder as `hn.koplugin` (only `_meta.lua`, `main.lua` and `hackernews/` are needed), then restart KOReader. Requires KOReader v2026.07.2 or later.

## Use

**Tools → Hacker News:**
- **Refresh: HN Top.** Downloads the stories and their comments, then offers to open the digest. Tap the progress message to cancel.
- **Open latest.** Opens the newest digest of the selected feed.
- **Settings:** feed (Top, Best, New, Ask, Show), stories per digest, digests to keep (only prunes digests without a `.sdr` sidecar; highlighted digests are kept).

**Reading a digest:**
- Tap a title on the front page to go to the story; use "Go back to previous location" to return.
- The table of contents lists the stories, each expanding to its top-level comments.
- Story links (**Article**, **HN thread**, optional **Save to Readeck**) open KOReader's link popup; **Show QR code** sends the Readeck URL to your phone.

Under **Settings → Readeck instance URL**, set your self-hosted base URL (save links are hidden until it is set). Each save link uses `{instance}/bookmarks/unread?url=…&labels=hacker-news`. On the e-reader, add a **Readeck API token** (from your instance settings) to get a **Save to Readeck** button in the link popup that POSTs the link with the `hacker-news` label. QR-only saves open Readeck's form with the URL prefilled; add the label yourself until Readeck applies `labels` from the query string on the web form.

Digests are kept in KOReader's data folder, under `hackernews/`. On a Kobo, that's `/mnt/onboard/.adds/koreader/hackernews/`, which keeps them out of Kobo's own library.

## Development

The design is in [docs/design.md](docs/design.md), and [docs/testing.md](docs/testing.md) explains how to run the plugin in a desktop KOReader. Run the tests with `busted` and the linter with `luacheck .`.
