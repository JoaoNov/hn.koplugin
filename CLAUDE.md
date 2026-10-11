# hn.koplugin

KOReader plugin that turns a Hacker News feed into an EPUB digest, read in KOReader's own reader.

- **Spec:** [docs/design.md](docs/design.md). Its Status section says where work stands and what comes next.
- **Background:** [docs/research.md](docs/research.md), which has the measured findings and references.

## Working agreements

- **Priorities:** simplicity, robustness, clean architecture.
- **Dependencies:** use only documented, long-standing APIs. Don't hard-code properties of external services beyond what they guarantee.
- **Ask the user** before resolving an ambiguity, making a consequential decision that bends the principles above, or making a taste-based design choice. Offer a recommendation.
- **Reports:** terse and accurate. Say what was verified and what wasn't.

## Layout

- The repo root is the plugin folder: `_meta.lua`, `main.lua`, with modules under `hackernews/` (see design §3).
  - Only `main.lua` may require KOReader modules.
  - Plugin module names share one global namespace in KOReader, hence the `hackernews/` prefix.
- `docs/`: research and design.
- `tools/build_digest.py`: reference prototype (Python standard library only) that builds a digest in the designed shape.
  - Run: `python3 tools/build_digest.py --feed top --count 30 --out DIR`. In a cloud session, add `--cafile /root/.ccr/ca-bundle.crt`.
  - Validate the output with W3C epubcheck: `java -jar epubcheck.jar FILE.epub`.
