# SoXin mobile design

SoXin runs on Android and iOS from one Flutter codebase. Chat and Data are the two tabs. The Data tab contains the health diary, monthly finance statements, and a Personal section for editing profile records and history. Chat personality, provider configuration, sex, period visibility, local model permissions, and file backup are in Settings.

## Storage and health

Drift manages one SQLite database in the app's private application support directory. Records have stable IDs, date keys, revisions, and UTC audit timestamps. The storage layer validates manual entries, imports, and model proposals. A current profile field has a unique SQLite index. A replacement archives the previous value and adds the new one in one transaction.

The daily grid shows calorie totals for five meal slots with a shared kcal label outside the grid and details on tap. The second row shows daily water, sleep, and calories expended during workouts. The workout detail sheet lists that day's activities and allows edits. Sleep uses the wake date and 24-hour wheels for bedtime and wake time. A bedtime later on the clock defaults to the previous calendar day. The owner can set the bedtime date explicitly. Water uses an editable daily total with quick additions. Older event records contribute to the total until a daily value is saved. An explicit daily value takes precedence during CSV merges for that date.

Body records use fixed units. Height is shown as the latest measurement through the selected date with access to the records. BMI uses weight in kilograms divided by squared height in metres. It uses measurements available on or before each day. The daily energy card compares recorded intake with the adult Mifflin–St Jeor resting energy estimate using height, weight, sex, and age calculated from the Settings birth date. Meal records accept optional grams of carbohydrate, fat, and protein. The memory model can estimate those quantities from a meal description or photo. Manual edits, proposals, and CSV imports use the same validation. The daily donut uses the energy from recorded grams at 4, 9, and 4 kcal per gram respectively and indicates incomplete coverage. [Original equation](https://pubmed.ncbi.nlm.nih.gov/2305711/)

Health charts share a range ending on the selected diary date. Choose 7 days, 30 days, or the default three calendar months. If the first charted health record falls in the range, the chart starts on that date. Plotted values have numeric vertical-axis ticks. The chart shows the selected date on the left and its value and unit on the right. Height and weight carry forward, and BMI derives from those values. Calorie intake, water, sleep, and other body measurements show gaps for dates with missing data. Calorie rollups preserve known calories and identify partial totals. Female is the default condition for showing the period entry. An explicit visibility preference takes precedence. Personal groups current and historical values by profile tag.

Finance totals integer minor units by month, currency, direction, and category. The Data tab shows read-only monthly income and expense donuts with the amount and share of each category. Category details retain the underlying entries. In-app finance changes go through confirmed model proposals. CSV restore and legacy import remain available. A legacy monthly total is allocated across its itemized amounts and an uncategorized remainder. If the itemized sum exceeds the total, the total stays uncategorized and the source breakdown remains attached for inspection.

Shoulder width and left and right upper arm, thigh, and calf circumferences are separate centimetre measurements with independent trends. Historical arm and thigh values retain their original metric IDs and display without a side. Owners can assign a side when editing a historical record if they know it. CSV restore accepts both historical and new measurement IDs.

## Chat

Chat opens in General on a fresh installation and remembers the owner's active project. General, Health, and Finance each have separate conversation histories. Each project opens at its latest messages. Older messages load on demand. Health keeps today's meal count, recorded calories, water, sleep, and exercise pinned above its scrollable messages. Finance charts income in green and expenses in red for the current month and the five preceding months. The chart shows month-to-date amounts for the current month, gaps for months without records, and one currency at a time. Project overviews read local data offline.

Settings controls conversation refresh independently for each project. The options are never, daily, weekly, and monthly. General defaults to never, Health to daily, and Finance to monthly. Boundaries use the device's local calendar with Monday as the first day of the week. The active project checks for a new period at midnight and when returning to the app. The first send in a new period creates a conversation as needed. Older conversations remain accessible through History.

General can work with all enabled record domains. Health works with health records and Finance works with finance records. The app applies project restrictions and existing read permissions before sending local records to a provider. A conversation's project is part of SQLite and CSV backup. The schema upgrade assigns existing conversations and older CSV imports to General.

The app saves the original input, ordered photo attachments, and the chosen model configuration before making a network request. Both provider adapters send all attachments in the same message. The conversation shows sending, waiting for reply, sent, and retryable failure states. Replies render selectable Markdown with themed headings, lists, code, and tables. Tapping an HTTP or HTTPS link copies it. Image references show their alternative text.

Chat sends bounded recent conversation history and scoped record results selected by the memory model. When health reads are enabled, Health always includes today's water, calorie intake, meal count, sleep, and exercise totals. The app reads these totals fresh on each request, including photo-only messages and retries. The app also enforces allowed domains, query bounds, valid date ranges, and result limits. Health and personal history are enabled by default. Finance and period reads require explicit opt-ins.

In-flight Android requests use a foreground data transfer service. iOS asks the system for limited background execution to finish an in-flight request. After saving the reply, SoXin posts a local notification when the user grants notification permission. The notification uses a fixed message to keep the conversation private. When the operating system stops the app or transport fails, unfinished messages can be retried from their saved state.

DeepSeek uses the Responses API. The compatible provider uses Chat Completions. Both work through the same replaceable provider interface. Keys are stored against the HTTPS endpoint in secure platform storage. The chat and memory model IDs are selected separately. Failed sends remain in history until the owner retries. A retry uses the stored configuration unless the owner chooses the current model.

Chat keeps visible reply text when the provider reaches its output limit and marks the reply as truncated. Structured memory results must be complete. DeepSeek memory requests disable thinking to reserve the output budget for JSON. Failed requests show selectable diagnostics with the stage, model, available HTTP status, request ID, and response body. Extraction errors appear alongside the saved reply and stay out of subsequent model history.

Each send or retry aggregates its retrieval, reply, and extraction usage. SoXin displays cost estimates with the ￥ symbol. DeepSeek uses the published off-peak and peak yuan rates. OpenRouter's reported costs and stored USD summaries use a fixed offline conversion of 6.66 yuan per US dollar. Other compatible endpoints can supply token counts. Missing cost or usage produces an explicit unknown or partial total. A successful DeepSeek turn also attempts a balance lookup with the same key and stores the snapshot with the reply. Balance snapshots stay on the device during CSV backup.

The owner can save a global chat personality as a local preference. At the start of each send or retry, SoXin reads the saved text and includes it as style guidance in the chat model's instructions. An empty setting restores the default style. The memory model's retrieval and extraction prompts remain task-specific.

Each send or retry includes up to ten completed turns preceding the original message in its conversation. The history query uses the same timestamp and ID ordering as the conversation view.

Retrieval precedes extraction and confirmation. Extracted proposals carry stable IDs and expected revisions. Applying a proposal and recording the turn decision share a transaction. A retry or repeated confirmation cannot write the accepted proposal again. Stale edits are rejected.

## Exchange and cutover

Mobile SoXin stores memory on the phone. Git synchronization is retired. CSV import, export, and restore are initiated by the owner. The v1 format uses a UTF-8 header `soxin_csv_v1,id,date,data_json`. The first column identifies a record, conversation, turn, or photo. Photo rows use the turn ID and carry inline Base64 bytes. Additional attachments store their zero-based `position` in JSON. An omitted position means the first attachment, including in older backups. Credentials, local preferences, and pending suggestions are excluded.

A read-only legacy exporter converts SQLite, the active legacy CSV generation, or a selected local CSV snapshot. The archived legacy design documents the source schemas. Validate legacy counts and money totals on a separate preview installation before changing the installed release.

## Android updates

Settings opens from the upper-right gear. Its home screen groups labeled icon buttons for conversation and model settings, data and privacy controls, and Android app updates. Each button opens a dedicated page. Its Android update page checks the public SoXin GitHub release list on demand and includes published previews. Releases use numeric `vX.Y.Z` tags and assets named `SoXin-vX.Y.Z-android-ABI.apk`. Choose a newer version with an uploaded asset for a supported device ABI and a GitHub SHA-256 digest. The check sends no local records or API keys.

The app downloads the APK to its private cache over HTTPS and verifies its size and digest. Before sharing it with the Android installer, verify the application ID, release version name, increasing version code, and signing certificate. The user grants install permission where required and confirms installation in Android. iOS distribution remains independent of the APK workflow.

- [Mobile rebuild plan](mobile-rebuild-plan.md)
- [Acceptance checklist](implementation-plan.md)
- [Legacy design](../legacy/docs/design.md)
