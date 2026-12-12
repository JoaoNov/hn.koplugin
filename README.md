# Hacker News for KOReader

Turns a Hacker News feed into an EPUB digest that you read in KOReader's own reader. The digest has a front page, one chapter per story with its comment thread, and a table of contents with every top-level comment.

This fork ([JoaoNov/hn.koplugin](https://github.com/JoaoNov/hn.koplugin)) is based on [maxim432/hn.koplugin](https://github.com/maxim432/hn.koplugin). On top of upstream it adds:

- **Readeck article embedding** during refresh (link posts get extracted article HTML in the digest)
- **Add to readeck hacker-news** in the link popup when an API token is set
- **Safer pruning** — digests that have a `.sdr` sidecar (highlights, progress) are not auto-deleted
- **Configurable digest folder** — save EPUBs under a path you pick in settings
- **Multiple feeds** — enable several feeds in settings; refresh one feed or **All selected**

## Install

Requires **KOReader v2026.07.2** or later.

```bash
git clone -b readeck-karakeep-save-links https://github.com/JoaoNov/hn.koplugin.git hn.koplugin
```

Copy the folder to KOReader's `plugins/` directory so it is named **`hn.koplugin`**. You only need `_meta.lua`, `main.lua`, and the `hackernews/` tree (`tools/`, `spec/`, and `docs/` are for development). **Restart KOReader** after copying (full quit, not just closing a book).

## Where to find it

**Top menu → Tools → Hacker News**

If the item is missing, check the folder name (`hn.koplugin`), that the three paths above are present, and that KOReader was restarted.

## Use

- **Refresh** — With one feed enabled: **Refresh: HN …**. With several: a **Refresh** submenu with **All selected** (runs each enabled feed in order) and one entry per feed. Tap the progress banner to cancel. A single-feed refresh ends with **Open now?**; refreshing all selected shows a short summary for each feed.
- **Open latest** — Opens the newest digest for the first enabled feed (menu order: Top, Best, New, Ask, Show).
- **Settings**
  - **Feeds** — Checkboxes for Top, Best, New, Ask, Show (at least one must stay on). Replaces the old single-feed setting; your previous choice is migrated automatically.
  - **Stories per digest** — 1–100 (default 30)
  - **Digests to keep** — 1–20 (default 10); see [Pruning](#pruning)
  - **Digest folder** — Choose where EPUB digests are saved (same folder picker as other KOReader plugins). Default is `…/_hackernews/` under KOReader’s data directory (leading underscore keeps the folder sorted apart in file listings). **Reset digest folder to default** clears a custom path (existing files stay where they are).
  - **Readeck instance URL** — Self-hosted base URL, e.g. `https://readeck.example.com`
  - **Readeck API token** — From your Readeck instance (required for embedding and for labeled saves in the link popup)
  - **Embed articles via Readeck** — On by default when URL and token are set; turn off for comments-only digests

### What a refresh does

1. **HN APIs** — Firebase story list + items, Algolia comment threads (same as upstream).
2. **Readeck (if embedding is on)** — For each **link post** (story with an external URL):
   - POST bookmark with label `hn-temp`
   - Wait for Readeck extraction (progress: `waiting for Readeck (N left)…`)
   - Inline article HTML in the story chapter
   - DELETE the temporary bookmark on your Readeck server
3. **Save** a new dated EPUB under your digest folder (default `_hackernews/`).

**Ask / Show / text-only posts** are unchanged (HN body text only; no Readeck call). Failed extractions stay comments + **Article** link. Article images in the digest often point at your Readeck host and need Wi‑Fi to load.

After refresh, **Open now?** shows e.g. `Readeck: 12 articles embedded` or a hint if embedding was enabled but nothing was inlined. You must **refresh again** to update an existing digest; old files are not patched.

### Reading a digest

- Tap a title on the front page to open the story; use **Go back to previous location** to return.
- The table of contents lists stories and top-level comments.
- On each link story: embedded **article** (when embedding succeeded), **Article**, **HN thread**.

### Readeck setup

1. Set **Readeck instance URL** and **API token** in plugin settings.
2. Leave **Embed articles via Readeck** checked for full articles in the digest.
3. Refresh on Wi‑Fi; allow several minutes for large story counts.

**Add to readeck hacker-news:** Tap **Article** (or **HN thread** for text posts), then **Add to readeck hacker-news** in the link popup. POSTs to `/api/bookmarks` with `labels: ["hacker-news"]`. Needs **Readeck API token** in settings. Token is stored as plain text in KOReader settings; use a token you can revoke.

### Storage

Digests live in **Settings → Digest folder** (default `…/_hackernews/`, on many Kobos `/mnt/onboard/.adds/koreader/_hackernews/`). Names like `HN Top 2026-10-11 2100.epub`. Highlights and progress live in `<same name>.epub.sdr/` next to each file. Changing the folder does not move old digests; refresh writes to the new location from then on. If you used the old default `hackernews/`, move those files or set **Digest folder** to that path.

### Pruning

After each successful refresh, older digests are deleted until roughly **Digests to keep** recent files remain (newest first, all feeds together).

**Digests with a `.sdr` sidecar are never pruned**, even when they are older than the keep limit. The digest currently open in the reader is not deleted during that refresh.

## Development

[docs/design.md](docs/design.md), [docs/testing.md](docs/testing.md).

```bash
busted
luacheck .
```

`tools/build_digest.py` is a standalone prototype; it is not loaded by the plugin.

## License

MIT — see [LICENSE](LICENSE). Upstream by maxim432; fork changes by JoaoNov.