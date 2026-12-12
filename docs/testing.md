# Testing inside KOReader

How to run the plugin in a desktop KOReader on a headless Linux machine, such as a cloud sandbox, against the live APIs (design §8, §10). Unit tests and lint are in `CLAUDE.md`.

## Setup

1. **Tools:** `apt-get install xvfb xdotool imagemagick zbar-tools`. zbar decodes QR codes from screenshots.
2. **KOReader:**
   - Stable builds are GitHub release files. Where those can't be downloaded, nightly Linux builds are on the OTA server: `https://ota.koreader.rocks/` lists `koreader-linux-x86_64-<version>.tar.xz`.
   - Extract it. The runtime is in `lib/koreader/` (LuaJIT, `frontend/`, `plugins/`), and `bin/koreader` starts it.
   - Before relying on a nightly, diff the KOReader files the plugin uses against the stable tag (design §7).
3. **Relay**, only if the machine's way out is an HTTP proxy, which LuaSocket can't use:
   - `tools/api_relay.py` serves the APIs over local HTTPS, forwarding through the proxy.
   - Make a certificate: `openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=127.0.0.1`. LuaSec doesn't verify certificates by default, so a self-signed one works.
   - Run: `python3 tools/api_relay.py cert.pem key.pem`. Add `--cafile <CA bundle>` if the proxy re-signs HTTPS with its own CA, and `--delay 3` to leave time to test cancelling.
4. **Plugin:**
   - Copy `main.lua`, `_meta.lua` and `hackernews/` to `lib/koreader/plugins/hn.koplugin/`.
   - With the relay, in the copy's `config.lua`, replace `https://hacker-news.firebaseio.com/` with `https://127.0.0.1:8765/firebase/`, and `https://hn.algolia.com/` with `https://127.0.0.1:8765/algolia/`.
5. **Run:**
   - `Xvfb :99 -screen 0 600x800x24`
   - `env DISPLAY=:99 HOME=<scratch home> EMULATE_READER_W=600 EMULATE_READER_H=800 EMULATE_BW_SCREEN=1 bin/koreader <books folder>`
   - KOReader's data folder is then `$HOME/.config/koreader`. Digests go in `_hackernews/`, settings in `settings.reader.lua` under `"hackernews"`, and the log goes to stdout.

## Driving it

- **Tap:** `DISPLAY=:99 xdotool mousemove X Y click 1`. **Screenshot:** `DISPLAY=:99 import -window root shot.png`.
- **Coordinates at 600×800, default settings:**
  - Open the top menu: (300, 20).
  - Tools tab: (183, 27) in the file browser, (257, 27) in the reader; then its next page (372, 584). "Hacker News" is on page 2.
  - In the plugin's menu, Refresh is the first item, at (120, 78). Back up a level with the ^ at the bottom-left of the menu.
  - "Open now?" buttons: Later (186, 440), Open (412, 440).
- **Measurements:** KOReader logs "opening took … seconds", and the relay logs each request. `ps` shows the subprocesses (`[reader.lua]` once finished).

## Pitfalls

- Key presses don't reach the window without a window manager. Use menu items instead, e.g. "Go back to previous location" in the reader's first menu tab.
- Never `pkill -f` a pattern that appears in your own command: it kills the shell running it. Kill by PID.
- Two refreshes in the same minute produce the same file name, and the second replaces the first. Wait for the minute to change when testing pruning.
