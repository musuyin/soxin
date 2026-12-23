# Local workbench brief

## First working version

Build a read-only Today page that starts with one documented command on Windows. A small local server bound to 127.0.0.1 and plain HTML/CSS are enough. Astro with a local server is also an option. Keep local data out of static bundles. No database is required initially.

1. Load optional source roots from .local/sources.json (keys notes and home). If either is missing, show the missing source and keep other panels usable. Provide a synthetic demo mode.
2. Show recent edits from the last seven local calendar days, grouped by repository. Combine Git history and working changes, deduplicate paths and exclude deleted files, assets, backups and merge noise. Use an allowlist of Markdown folders. Keep private journals and finance opt-in and off by default. Show open tasks from the active portion of the board, excluding archived sections. Distinguish edits from completed work.
3. Fetch the public feeds below on demand. Use timeouts, safe XML parsing, plain text rendering and HTTP(S) links only. Cache the last successful items and fetch time under .local/. Deduplicate by canonical URL and group related stories. Show source, publication date, original link and stale status. A failed request must not erase the cache.
4. Suggest one concrete action taking 15–30 minutes. Explain which task, note or topic prompted it. Offer a different idea and a local save button. Start with transparent rules and topic matching. Keep general news secondary to work that the owner can actually do.
5. Use a calm, warm reading layout with a clear action at the top, recent changes alongside it and three reading picks below. Provide keyboard navigation and a single column on narrow screens.

## Public feeds

- [Opportunity Radar](https://radar.huy4ng.com/rss.xml) publishes issues. Link to each issue without inventing individual opportunities.
- [Signal Brief featured](https://signal-brief-e8i.pages.dev/rss-featured.xml) links to selected coverage.
- [Signal Brief bilingual](https://signal-brief-e8i.pages.dev/stories/daily.xml) provides paired reading material.

## Acceptance checks

Test missing roots, renamed or deleted notes, duplicate articles, malicious feed markup, offline startup and stale cache recovery. Check that arbitrary files, .local/, symlinks outside allowed roots and Git metadata cannot be read over HTTP. Verify no personal content enters Git or a public build. Test desktop and phone widths. A fresh clone must run with synthetic data.

## Later experiments

Add a Radar inbox with save, dismiss and revisit actions. Try a weekly Review grounded in dated evidence. For each saved idea, record the underlying need, smallest test and revisit date. Consider SQLite only when history makes it useful. Keep any model adapter optional. Public article summarization and private relevance matching can run separately. Decide model access and scheduling with the owner after the manual flow proves useful.
