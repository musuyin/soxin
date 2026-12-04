# SoXin mobile design

SoXin runs on Android and iOS from one Flutter codebase. Chat and Data are the two tabs. The Data tab contains the health diary, monthly finance statements, and a Personal section for editing profile records and history. Chat personality, provider configuration, sex, period visibility, local model permissions, and file backup are in Settings.

## Storage and health

Drift manages one SQLite database in the app's private application support directory. Records have stable IDs, date keys, revisions, and UTC audit timestamps. The storage layer validates manual entries, imports, and model proposals. A current profile field has a unique SQLite index. A replacement archives the previous value and adds the new one in one transaction.

Health groups meals by slot and logs water as dated events. The daily grid puts five meal slots on the first row and daily water and sleep totals in two wider cells on the second. Both rows use the same height. Tapping a cell opens entry or editing. Sleep uses the wake date. Body records carry a measurement type and fixed unit and are available from their respective trend cards. Inline charts share a range ending on the selected diary date. Choose 7 days, 30 days, or the default three calendar months. If the first charted health record falls in the range, the chart starts on that date. A chart uses stored observations and breaks its line on missing days. The calorie rollup retains known calories and marks partial days. Female is the default condition for showing the period entry. An explicit visibility preference takes precedence.

Finance totals integer minor units by month, currency, direction, and category. The Data tab shows read-only finance statements and category details. In-app finance changes go through confirmed model proposals. CSV restore and legacy import remain available. A legacy monthly total is allocated across its itemized amounts and an uncategorized remainder. If the itemized sum exceeds the total, the total stays uncategorized and the source breakdown remains attached for inspection.

## Chat

Chat opens in General on a fresh installation and remembers the owner's active project. General, Health, and Finance each have separate conversation histories. Health shows today's meal count, recorded calories, water, and sleep. Finance charts income in green and expenses in red for the current month and the five preceding months. The chart shows month-to-date amounts for the current month, gaps for months without records, and one currency at a time. Project overviews read local data offline.

General can work with all enabled record domains. Health works with health records and Finance works with finance records. The app applies project restrictions and existing read permissions before sending local records to a provider. A conversation's project is part of SQLite and CSV backup. The schema upgrade assigns existing conversations and older CSV imports to General.

The app saves the original input, photo, and the chosen model configuration before making a network request. Chat sends bounded recent conversation history and scoped record results selected by the memory model. The app enforces allowed domains, query bounds, valid date ranges, and result limits. Health and personal history are enabled by default. Finance and period reads require explicit opt-ins.

DeepSeek uses the Responses API. The compatible provider uses Chat Completions. Both work through the same replaceable provider interface. Keys are stored against the HTTPS endpoint in secure platform storage. The chat and memory model IDs are selected separately. Failed sends remain in history until the owner retries. A retry uses the stored configuration unless the owner chooses the current model.

The owner can save a global chat personality as a local preference. At the start of each send or retry, SoXin reads the saved text and includes it as style guidance in the chat model's instructions. An empty setting restores the default style. The memory model's retrieval and extraction prompts remain task-specific.

Retrieval precedes extraction and confirmation. Extracted proposals carry stable IDs and expected revisions. Applying a proposal and recording the turn decision share a transaction. A retry or repeated confirmation cannot write the accepted proposal again. Stale edits are rejected.

## Exchange and cutover

Mobile SoXin stores memory on the phone. Git synchronization is retired. CSV import, export, and restore are initiated by the owner. The v1 format uses a UTF-8 header `soxin_csv_v1,id,date,data_json`. The first column identifies a record, conversation, turn, or photo. Photo rows use the turn ID and carry inline Base64 bytes. Credentials, local preferences, and pending suggestions are excluded.

A read-only legacy exporter converts SQLite, the active legacy CSV generation, or a selected local CSV snapshot. The archived legacy design documents the source schemas. Validate legacy counts and money totals on a separate preview installation before changing the installed release.

## Android updates

Settings opens from the upper-right gear. Its Android update page checks the public SoXin GitHub release list on demand and includes published previews. Releases use numeric `vX.Y.Z` tags and assets named `SoXin-vX.Y.Z-android-ABI.apk`. Choose a newer version with an uploaded asset for a supported device ABI and a GitHub SHA-256 digest. The check sends no local records or API keys.

The app downloads the APK to its private cache over HTTPS and verifies its size and digest. Before sharing it with the Android installer, verify the application ID, release version name, increasing version code, and signing certificate. The user grants install permission where required and confirms installation in Android. iOS distribution remains independent of the APK workflow.

- [Mobile rebuild plan](mobile-rebuild-plan.md)
- [Acceptance checklist](implementation-plan.md)
- [Legacy design](../legacy/docs/design.md)
