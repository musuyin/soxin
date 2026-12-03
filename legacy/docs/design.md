# First-release design

The [mobile rebuild plan](mobile-rebuild-plan.md) defines the next product. This document describes the legacy implementation and the data rules that inform migration.

This document describes the existing service and its first-release contracts. The [Android and Git memory design](android-memory-sync.md) introduces mutually exclusive App and Discord input/output adapters over the shared turn handler, live CSV memory storage and record-level synchronization. The APK packages the App adapter and Dashboard. Source users select Discord explicitly with `npm run discord`. A process lock serializes App and Discord ownership of each device data directory.

Desktop installations select live CSV through an explicit verified migration. Each read uses a complete generation, projected into an in-memory SQLite database to share the existing record constraints and query implementation. Writers flush staged CSV files and replay markers before committing the active pointer in a private SQLite transaction. A separate private journal records Git publication and local installation. The Dashboard and one-shot command share the merge implementation.

## Adapters and memory processing

1. The Discord input adapter receives a channel message and passes its text, supported images, and conversation identity to retrieval and extraction. The two operations may begin together.
2. The memory model identifies relevant fields and records in local SQLite. Retrieval builds the chat input from the user's message and selected context. Archived profile rows can answer explicitly historical questions.
3. The chat adapter submits that input to the configured model. An adapter can wrap an API or CLI. The first adapter invokes the local Codex CLI and normally resumes the channel's session. Retrieval supplies the needed personal memory even on the first turn of a new session.
4. The Discord output adapter delivers the reply to the originating channel. Input and output may share a Discord client.
5. Extraction uses the memory model to propose structured additions or changes. Once retrieval for the same message has finished, the memory layer can persist them. It can commit as the chat adapter generates its reply.

Use Node.js and TypeScript. Both model roles use the local Codex CLI. Configuration files select GPT6.2 Sol with High reasoning for chat and GPT6 Luna with High reasoning for retrieval and extraction by default. In Discord, `/resume` selects an existing conversation and `/new` starts a fresh one. A new conversation can still retrieve the user's stored memories.

The dashboard chat adapter accepts text and photos over loopback HTTP and passes the original input to the same turn handler and per-conversation queue. Each dashboard conversation has a distinct channel ID and Codex session. The dashboard and Discord share the configured memory repositories. The dashboard adapter stores each accepted message and its result in `dashboard-chat.sqlite`. This lets the browser reload conversation history or retrieve a reply after reconnecting.

Each send carries a client-generated message ID. A duplicate submission finds the same turn. The adapter persists inputs for the latest failed turn so retry keeps the original time, text, attachments, and message ID. The handler reuses any saved read, reply, or committed memory report for that ID. On restart the dashboard marks interrupted turns available for retry. Codex reads temporary image files during processing. The dashboard clears the upload payload when the turn completes or the user moves on to another message in the same conversation.

The memory runner returns structured retrieval queries and extraction proposals from isolated CLI invocations. The service bounds retrieved context, validates proposals, and commits them after retrieval. Each domain commits its applied marker and mutation in the same transaction. Service state preserves pending batches, the original read for pending turns, and channel session IDs across restarts.

The chat adapter loads the identity, personality, conversation, and technical prompts from `prompts/` for each reply. It also loads the **Chat** section of `prompts/memory.md` and the owner's optional private name, address, and tone preferences from `personality.local.md` beside the configuration. Chat uses retrieved records as quoted data. The memory runner receives only the memory section for retrieval, extraction, or history import, along with the operation's input and output schema. Repository validation and transaction ordering remain in the service.

Installing memory means adding selected records to the current prompt. Uninstalling means omitting them from that prompt. Both operations leave the stored records intact. A resumed CLI conversation can still contain context from earlier turns.

The [codex-discord bridge](https://github.com/musuyin/codex-discord) is a migration reference. Its Discord message handler and image attachment handler live under `src/bot/`. The Codex invocation lives in `src/adapters/codex-cli-adapter.ts`. The channel queue and session store are starting points for serializing channel turns and resuming the correct session. If importing upstream code, review the terms and preserve the attribution recorded in the bridge's `NOTICE.md`. SoXin should run independently of that repository after integration.

## Memory databases

Use a separate SQLite database for each domain. Each record below includes `Create` and `Update` timestamps. Event dates and reporting periods describe when something happened and can differ from the date the user reported it.

| Database | One record represents | Fields in addition to timestamps |
| --- | --- | --- |
| Profile | One version of a fact about the user | `Field` identifies the subject, `Tag` supports lookup, `Description` holds a few sentences, and `IsArchived` identifies historical versions. |
| Diet | One meal or snack | `MealDate` records the day the meal was eaten. `Type` identifies the meal. `Calorie` holds an estimated kcal count. `Description` lists components reported in text or inferred from a photo. |
| Finance | Income or expenses for one month | `Time` stores year and month, `Amount` is an integer, `Currency` defaults to CNY, and `Details` breaks down the total. Income and expense share this shape. |
| Workout | One workout | `Time` is the workout date, `Part` names the body areas trained, and `Description` records the exercises and sets. |
| Activity | One everyday event | `Time` supports a date and an approximate time such as dusk. `Event` summarizes the activity, `WithWho` names companions, `Location` gives the place, and `Note` captures the user's reflections. |

For each profile field, at most one row can have `IsArchived = false`. Updating the current value archives the old version. Ordinary retrieval uses the current version. Finance uses separate income and expense tables, each with a monthly total per currency and JSON details. The dashboard shows both tables on one page, formats CNY amounts such as 12.50, and renders details as rows. Store workout descriptions as plain text for the first release.

The Profile database holds separate field and tag directories. Each registered entry has a stable ID, English and Chinese labels, and unique normalized aliases within its directory. Dashboard Profile forms and memory model prompts use the directories. Related subjects can have separate field IDs, and many records can share a tag. Import and real-time extraction resolve a proposal through the directories before applying it.

The migration consolidates recognized field aliases, keeps the most recently updated current row, and retains the other rows in history. Unmapped labels remain editable. Adding an unmapped field as an alias moves its rows to the registered field and preserves a current value already assigned there. Assigning a tag alias updates tag references on both current and archived records. Alias changes, record reassignment, archival, and revision updates share the Profile transaction.

Finance amounts use integer minor units with currency-specific precision. The first release merges partial breakdowns into a previously reported monthly total. An isolated payment does not create or modify a monthly total.

## Database tools

A separate local stdio MCP entry point serves five tools for listing, reading, creating, updating, and deleting records. It takes the same configuration and calls the same SQLite repositories as the dashboard and turn handler. It checks revisions for edits and deletions, and follows the same profile history and finance constraints. The host launching the MCP process controls which client has access to these tools.

The built-in Discord workflow keeps database access inside the service. Chat receives the original message and selected records. The memory model requests bounded reads and proposes changes for the service to validate and commit.

## Historical chat import

The Dashboard accepts multiple text files or a folder. Normalize known ChatGPT and message-array JSON exports into conversation turns. Plain-text and Markdown transcripts can identify speakers through message headings. Split files into bounded batches and use the configured memory runner in fresh Codex CLI invocations. Each proposal cites a source turn. Resolve relative dates from that turn's original timestamp and the configured timezone.

Store jobs, draft provenance, and pending chunks in `imports.sqlite` beside the existing database files. Extraction leaves the five memory databases unchanged until the owner saves their selection. Saved draft markers and validated record writes share the per-domain transaction. A repeated upload finds its existing job, and an exact record match is skipped. Imported facts for a known profile field go into its history. Existing finance totals and manually maintained records retain their values.

The default SQLite directory is `data/` at the checkout root. The service and local MCP server use the same configured directory.

## Dashboard

Start the dashboard together with the chat service. The owner can browse each domain, inspect a record, add a missing entry, correct a value such as a meal estimate, or delete an entry directly. These operations use local storage and require no LLM call.

The Prompts page edits the five Markdown files under `prompts/`. The browser holds a draft for each open file and submits it only when the owner selects **Save**. The API checks the saved file revision, validates the required memory sections, and replaces the file atomically. A model call reads the saved prompt when it starts, so prompt saves take effect during the running service.

The React dashboard uses a common monochrome and mint design system with ample spacing, thin borders, and a distinct active navigation item. On narrow screens, one header exposes Chat or Memory and a More sections menu. Light and dark themes, visible keyboard focus, and reduced-motion support apply across the dashboard. The white circuit-cube mark is shared by the adaptive Android launcher icon, the web app and the Dashboard.

Chat uses an expanding composer with photo and send controls beside the message field. The Latest button restores the end of a scrolled conversation. The Android APK starts or reuses the Termux-hosted service and opens the loopback chat page in its WebView. The source launcher opens the page in the system browser, and the Dashboard manifest supplies a home-screen entry for supported browsers.

See the [implementation plan](implementation-plan.md) for screen behavior and the [owner's dashboard reference](assets/dashboard-reference.png) for layout.

### Icon artwork

The built-in ImageGen tool generated the circuit-cube artwork. The Dashboard uses a 192-pixel mark and the web app includes a 512-pixel version. Android uses a padded bitmap to accommodate different launcher shapes. [Dashboard mark](../dashboard/public/soxin-192.png) · [Web app icon](../dashboard/public/soxin-512.png) · [Android launcher artwork](../android/app/src/main/res/drawable-nodpi/soxin_launcher_art.png)

#### ImageGen prompt

> Create a single finished square Android app icon artwork for SoXin, a calm personal AI app. Pure white full-bleed background. In the center, draw one compact isometric cube formed by a carefully balanced network of crisp, clean circuit-like lines, using dark blue-green ink and a restrained teal accent. Use sparse parallel paths and two or three rounded terminal nodes with a clear strong silhouette. The geometry should feel engineered, modern, and quiet. Use rich dark lines with enough thickness for a 24 px favicon. Keep every meaningful stroke in the center 57% of the canvas to survive circle, squircle, and rounded-square cropping. Flat front-on icon graphic with no external frame, text, lettering, gradient, shadow, mockup, or extra marks. Exactly square.
