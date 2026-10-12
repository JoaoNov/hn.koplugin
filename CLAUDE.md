# hn.koplugin

KOReader plugin that turns a Hacker News feed into an EPUB digest, read in KOReader's own reader.

- **Spec:** [docs/design.md](docs/design.md). Its Status section says where work stands, and §12 lists open questions.
- **Background:** [docs/research.md](docs/research.md), which has the measured findings and references.

## Working agreements

- **Priorities:** simplicity, robustness, clean architecture.
- **Dependencies:** use only documented, long-standing APIs. Don't hard-code properties of external services beyond what they guarantee.
- **Ask the user** before resolving an ambiguity, making a consequential decision that bends the principles above, or making a taste-based design choice. Offer a recommendation.
- **Reports:** terse and accurate. Say what was verified and what wasn't.

## Layout

- The repo root is the plugin folder: `_meta.lua`, `main.lua`, with modules under `hackernews/` (see design §3).
  - Only `main.lua` may require KOReader modules; `hackernews/` is plain Lua with KOReader's services passed in.
  - Plugin module names share one global namespace in KOReader, hence the `hackernews/` prefix.
  - `hackernews/entities.lua` is generated data (HTML 4.01 named references, from Python's `html.entities`).
- `spec/`: busted tests, with recorded API responses in `spec/fixtures/`.
- `docs/`: research, design, and testing inside KOReader.
- `tools/build_digest.py`: the Python prototype the Lua code was ported from; kept for making test digests without KOReader, and may lag behind the plugin (design §12.4).

## Checks

- Tests: `busted` (runs under LuaJIT, per `.busted`). Needs `lua-busted`, `lua-cjson` and `lua-filesystem`.
- Lint: `luacheck .`
- EPUB validity: W3C epubcheck, `java -jar epubcheck.jar FILE.epub`. Expect one known error, PKG-005 (design §5).
- Inside KOReader: [docs/testing.md](docs/testing.md) is the recipe for running the plugin in a desktop KOReader under Xvfb from a cloud sandbox, with `tools/api_relay.py`.
