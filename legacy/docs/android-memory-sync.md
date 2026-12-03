# Android, Discord and Git memory

This is the proposed release after the existing Termux browser launcher. Keep one SoXin source repository, one TypeScript service per running device, and one separately configured private Git repository for the owner's selected memory collections. The APK hosts the existing mobile Dashboard and manages its Termux runtime.

## Chat modes and release artifacts

| Mode | Entry point | Input and output |
| --- | --- | --- |
| App | Open the APK. For source development, use the existing launcher or `npm start` in the proposed split. | The WebView sends text and images through the Dashboard chat adapter and displays its replies. Start this adapter even when Discord credentials exist in the environment. |
| Discord | From a configured source checkout, explicitly run the proposed `npm run discord` command. | Receive and reply through the Discord gateway. Check the token and admission configuration at startup. Run headless, with no Dashboard chat routes or web build prerequisite. |

Keep Discord admission, attachments, reply splitting, proxy support and channel-scoped session controls in its adapter. Preserve existing channel and source-message keys across upgrades. Dashboard conversations retain their own keys. Both adapters pass original text and images to the shared handler, which completes retrieval before applying that turn's extraction. Chat and memory retain independently configurable Codex roles. A Discord outage affects only that adapter.

Select the adapter in the entry point before loading its dependencies. One active chat process owns a device-local data directory. Both entry points acquire the same exclusive process lock before recovery or listener startup. When switching, stop accepting turns, drain the queue and close the current adapter before releasing ownership. A competing start reports the active mode. Opening the APK can reuse a healthy App instance. After an unexpected exit, recover pending writes before accepting new input. Each mode resumes its own conversations and reads the same local memory. For a switch between devices, stop the previous mode and sync the selected records before starting the next. Cross-device handoff is manual.

Publish the Android APK as the sole end-user release artifact. Bundle its matching service payload and built Dashboard with the APK. The Termux installer deploys that payload. Keep Discord dependencies and credentials outside the APK payload. Source users install the checkout dependencies and supply their own Discord configuration. Maintain the Discord adapter and its tests alongside the App adapter.

Memory editing and Git synchronization are independent of chat transport. The App provides their Dashboard controls. The one-shot sync command can run with either mode active or with both stopped, using the repository writer lock for record updates. A Discord source user can stop Discord and open App mode locally to review a sync conflict.

## Project layout

Keep the current npm project and desktop startup paths. Add modules when their milestone starts.

| Path | Responsibility |
| --- | --- |
| `src/shared/`, `src/memory/` | Shared record validation, repository contract, retrieval, extraction, turn ordering and import rules. Accept repository capabilities through the existing constructors. |
| `src/adapters/` | Existing Discord, Dashboard chat, Codex and stdio MCP boundaries. MCP uses the same repository factory and edit checks as the service. |
| `src/storage/` | Current SQLite implementation, migration reader and proposed CSV record repository. Private service state, chat transcripts and import jobs continue using their existing stores. |
| `src/sync/` (new) | Snapshot codec, three-way record merge, conflict decisions and Git job recovery. Depends on the record contract and invokes Git with argument arrays. |
| `src/service/` | Factor shared repository, queue, turn handler and Codex setup out of `main.ts`. Keep `main.ts` as the App entry point, add a headless `discord.ts` entry point, and route Dashboard sync and one-shot sync to the same job implementation. |
| `dashboard/src/` | Retain chat and memory pages. Add a Sync page for setup, preview, job status, last successful commit and conflict resolution. |
| `android/` (new) | Gradle/Kotlin app for onboarding, fixed Termux operations, WebView navigation and WorkManager scheduling. |
| `scripts/termux/` (new) | Versioned environment checks, service install/start and sync launcher. Keep the existing shell launcher usable for browser users. |
| `test/`, `android/app/src/androidTest/` | Repository and transport contracts, two-clone Git tests, Android permission, lifecycle and scheduling checks. |

Termux keeps installed service releases, mutable device data and the memory Git checkout in separate private directories. The source checkout contains only synthetic fixtures. Only allowlisted collection files and a versioned manifest enter memory commits. Credentials, prompts, photos, transcripts, sync cursors, applied-message markers and import provenance stay local.

## CSV working store and migration

All five memory domains move to live CSV reads and writes after the round-trip milestone. Collection selection controls Git publication independently of local availability. Use one file each for profile versions, field and tag directories (including aliases), diet, finance income, finance expense, workout and activity. Select profile and both directories as a unit. Preserve registered IDs and unmapped labels.

Use UTF-8, fixed headers and column order, LF line endings, stable ID ordering and CSV quoting for commas, quotes and embedded newlines. Preserve IDs, creation/update times and revisions on round trip. Use explicit JSON literals in nullable columns to distinguish null and empty strings. Encode finance details and alias lists as JSON with stable serialization, money as integer minor units and archived flags as booleans. Keep event dates distinct from audit timestamps. Reject invalid headers, unsupported versions, duplicate keys and broken domain constraints before applying a preview.

Use a device-private snapshot directory per generation. Under one interprocess writer lock, check the expected record revision against the active generation, stage changed files plus the local applied markers, flush, then atomically switch the active-generation pointer on the same filesystem. Readers pin a complete generation for each read operation. Keep older generations until readers release them. Validate pointer replacement and abandoned-lock recovery on Windows and Termux before switching defaults. This boundary covers MCP, import saves, Discord, Dashboard and the standalone sync process. A profile replacement publishes its archived predecessor and current successor together. Recovery of a pending turn must find the matching applied marker even if the process died just after publication.

For migration, quiesce writers and finish pending turn/import batches, back up the full data directory, then export through a snapshot reader that includes history, directories and private idempotency markers. Ordinary create APIs generate new IDs and cannot restore a snapshot. Validate a staged restore against the SQLite source by ID, typed value, metadata, catalog and domain counts, then switch the repository selector once. Restart every entry point on the selected backend. A failed check leaves the original store active. After new CSV edits, rolling back requires a verified reverse import into a fresh SQLite copy to preserve those edits.

## Git synchronization

1. **Connect.** Choose repository, branch and collections in the Dashboard. Use Git authentication in the runtime's credential helper or SSH agent. Clone to a private directory. For an empty branch, preview the first export and explain that deleting a CSV row leaves earlier commits readable. On an existing branch, validate the manifest and preview the union. With no common baseline, keep one-sided rows and present differing versions of the same key for review. Require explicit selection before importing existing personal data.
2. **Plan.** Fetch the branch into the isolated checkout. Compare the last successfully shared snapshot, the active local snapshot and the fetched snapshot by collection and stable ID. Matching changes coalesce. Independent changes merge. An absent row in a previously synchronized, complete collection means deletion. Missing required files are validation errors. Deselecting a collection leaves its remote contents untouched. First enablement uses first-connect semantics.
3. **Resolve.** Pause on competing edits, edit/delete pairs or semantic collisions across IDs, including two current profile values, duplicate normalized aliases or competing totals for the same month, currency and finance kind. Show the base, both results and the affected history together. Resolve the whole constraint group, retain archived facts and revalidate the result. Bind choices to the preview's local generation and remote commit. Refresh the preview when either moves.
4. **Publish.** Serialize sync jobs per device. Prepare and journal the candidate snapshot and expected tips, commit only selected paths on the fetched tip, then push with normal fast-forward checks. On a rejected push, fetch and plan again. After push, lock the local store briefly, recheck its generation and publish the validated local merge. If local edits arrived meanwhile, reconcile them against the saved pre-sync snapshot and the published candidate before installing anything. Keep the journal through interruption or an ambiguous push result. On restart verify remote ancestry and local installation, then advance the baseline only after both sides are accounted for. An unchanged sync creates no commit.

The Sync page distinguishes authentication required, pending changes, conflicts, offline, in progress and last successful sync. Network calls and human conflict review never hold the record writer lock. Unresolved conflicts wait for the Dashboard. Background retries use the same job and saved preview.

## APK and daily operation

The setup wizard checks Termux availability and compatibility, guides the owner through first launch, granting the Android command permission and enabling `allow-external-apps` inside Termux, then probes the bridge. The first external command depends on both approvals. Detect the package using Android package visibility declarations. Dispatch only fixed operations and receive scoped result callbacks. Show progress per completed installation step and resume from a failed step. [Termux command interface](https://github.com/termux/termux-app/wiki/RUN_COMMAND-Intent)

Probe the installed Node.js features, Git and Codex before installing missing dependencies. Reuse the existing Codex login on the Xiaomi 13. Open the system browser for interactive login or reauthorization and verify with a user-initiated model check. Deploy a pinned service release compatible with the APK, verify its integrity and health, then activate it while preserving the data directory. On later launches verify service identity/version on loopback and reuse a healthy instance. Limit WebView navigation to the configured SoXin origin, send external links to the browser and support the existing photo picker. Keep the command bridge in native code. Require a device-local session for privileged sync routes and check the request origin.

When disconnected, the owner can view history, edit records and compose messages. Proposed offline send behavior is a persisted pending message with its original ID, timestamp and attachment. Run retrieval, model calls and extraction on reconnect, in conversation order, with explicit pending/failed status. An actual Codex reply needs connectivity. The first implementation must test pending attachment retention across restarts before claiming offline send support.

Schedule one network-constrained daily WorkManager job per configured connection. The worker invokes the one-shot Termux command and observes completion. Record attempt time separately from successful sync time. Coalesce manual, scheduled and on-open triggers. Retry transient failures with backoff. Defer Android background-start restrictions to the next foreground opportunity and surface authentication or conflicts for owner action. App open checks for overdue work. Verify closed-app dispatch on the Xiaomi 13 with the chat service stopped. Android may delay the job under power or network constraints. [Android periodic work](https://developer.android.com/reference/androidx/work/PeriodicWorkRequest)
