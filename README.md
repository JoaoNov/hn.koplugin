# Hacker News for KOReader

Turns a Hacker News feed into an EPUB digest that you read in KOReader's own reader, offline. The digest has a front page, one chapter per story with its comment thread, and a table of contents with every top-level comment.

This fork ([JoaoNov/hn.koplugin](https://github.com/JoaoNov/hn.koplugin)) is based on [maxim432/hn.koplugin](https://github.com/maxim432/hn.koplugin) and adds **Readeck** save links (with a `hacker-news` label), safer digest pruning when you have highlights, and fixes for the Readeck settings dialog.

## Install

Requires **KOReader v2026.07.2** or later.

```bash
git clone https://github.com/JoaoNov/hn.koplugin.git hn.koplugin
```

Copy the folder to KOReader's `plugins/` directory so it is named **`hn.koplugin`**. You only need `_meta.lua`, `main.lua`, and the `hackernews/` tree (`tools/`, `spec/`, and `docs/` are for development). **Restart KOReader** after copying (full quit, not just closing a book).

## Where to find it

**Top menu → Tools → Hacker News**

If the item is missing, check the folder name (`hn.koplugin`), that the three paths above are present, and that KOReader was restarted.

## Use

- **Refresh: HN …** — Downloads the story list and comment threads for the selected feed (Wi‑Fi). Tap the progress message to cancel. When finished, you can open the new digest.
- **Open latest** — Opens the newest digest for the current feed (greyed out until one exists).
- **Settings**
  - **Feed** — Top, Best, New, Ask, Show
  - **Stories per digest** — 1–100 (default 30)
  - **Digests to keep** — 1–20 (default 10); see [Pruning](#pruning) below
  - **Readeck instance URL** — Your self-hosted base URL, e.g. `https://readeck.example.com` (no trailing slash required)
  - **Readeck API token** — Required for article embedding and optional for **Save to Readeck** in the link popup (`hacker-news` label)
  - **Embed articles via Readeck** — On refresh, link posts are saved to Readeck as `hn-temp`, extracted article HTML is added to the digest, then those temporary bookmarks are deleted (needs instance URL + API token; Wi‑Fi; can take several minutes)

### Reading a digest

- Tap a title on the front page to open the story; use **Go back to previous location** to return.
- The table of contents lists stories and top-level comments.
- On each story page: embedded **article** (when embedding is enabled and Readeck succeeded), **Article** link, **HN thread**, and **Save to Readeck** (when an instance URL is set). Article images may load from your Readeck server when you are online.

### Readeck

**In the EPUB (QR / phone):** Each story includes a **Save to Readeck** link:

`{your-instance}/bookmarks/unread?url=…&labels=hacker-news`

Scan it with **Show QR code** in the link popup. Readeck prefills the URL; confirm the save on a device where you are logged in. Readeck's web form may not apply the `labels=` query yet — add the `hacker-news` label manually on the phone if needed.

**On the e-reader (automatic label):** Set **Readeck instance URL** and **Readeck API token** (create a token in your Readeck settings). Tap any `http(s)` link in a digest and choose **Save to Readeck** in the popup. The plugin POSTs to `/api/bookmarks` with `labels: ["hacker-news"]`. The token is stored in KOReader settings as plain text; use a token you can revoke.

### Storage

Digests live under KOReader's data directory: `…/hackernews/`. On many Kobos: `/mnt/onboard/.adds/koreader/hackernews/`.

File names look like `HN Top 2026-10-11 2100.epub` (feed name and fetch time).

### Pruning

After each successful refresh, the plugin deletes older digests so that roughly **Digests to keep** recent files remain (newest first, all feeds together).

**Digests with a KOReader sidecar** (`<name>.epub.sdr`, from highlights, bookmarks, or reading progress) **are never pruned**, even when they are older than the keep limit. Only digests **without** a `.sdr` folder are candidates for deletion. You can therefore keep more than N files if several old digests are annotated.

The digest you currently have open is never deleted during prune (a later refresh may remove it once it is closed and has no `.sdr`).

## Development

Design notes: [docs/design.md](docs/design.md). Desktop KOReader testing: [docs/testing.md](docs/testing.md).

```bash
busted
luacheck .
```

`tools/build_digest.py` is a standalone prototype; it is not loaded by the plugin.

## License

MIT — see [LICENSE](LICENSE). Upstream by maxim432; fork changes by JoaoNov.