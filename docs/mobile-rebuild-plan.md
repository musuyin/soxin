# SoXin mobile rebuild plan

Status — approved product direction. See the mobile implementation checklist for acceptance gates.

SoXin becomes an Android and iOS app. Chat opens first with General, Health, and Finance projects. Data provides the health diary and finance statements. The app owns its records and conversation history on the device and calls the selected AI provider over HTTPS when needed. The cutover retires the desktop product, Discord integration, Codex CLI, Termux, and the local web service.

## App architecture

Use Flutter and Dart for both mobile platforms, with Drift over SQLite in the app's private storage. SoAccount already uses this stack in its own mobile project. Reuse the SoXin icon, visual tokens, domain rules and useful test fixtures. Build the new screens as Flutter views. Keep health, finance, chat, and provider settings as feature modules with shared repositories and validation. [Flutter mobile platforms](https://docs.flutter.dev/platform-integration) · [Drift platform support](https://drift.simonbinder.eu/platforms/)

```mermaid
flowchart LR
    Health[Health] --> Records[On-device repositories]
    Finance[Finance] --> Records
    Chat[Chat] --> Turns[Turn coordinator]
    Turns --> Records
    Records --> DB[(On-device SQLite)]
    Turns --> Providers[Model provider adapters]
    Settings[AI settings] --> Providers
    Providers --> API[DeepSeek or another configured API]
```

The app starts without a provider configured. Health, finance, past chat and file backup work independently of an internet connection. A chat request runs while the app is in use. Save the turn and its attachments before calling the provider, then show a retry action if connectivity fails or the app is interrupted. Store secrets in Android Keystore-backed storage or iOS Keychain. Keep credentials separate from SQLite, and keep attachments in a separate SQLite table so a turn and photo can be committed together. [Android Keystore](https://developer.android.com/privacy-and-security/keystore) · [Apple Keychain Services](https://developer.apple.com/documentation/security/keychain-services)

Use the existing Windows environment for shared Dart checks and Android verification. Ship the iOS project, app assets, and platform setup alongside Android. Record iOS as implemented in source and unverified on a device until macOS and Xcode are available. [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)

## Health diary

Use a date selector above a daily diary. Offer a quick add action beside each meal and water, then show sleep and body measurements. Use the same day to review and edit past records. Open the chart for a metric from its card, with 7, 30, and 90 day ranges and exact values on tap. Keep provider and profile settings accessible from the header. Use meal slots and quick logging as interaction references. [MyFitnessPal Today tab](https://support.myfitnesspal.com/hc/en-us/articles/39985611667341-Your-Today-tab)

| Area | Record | Trend |
| --- | --- | --- |
| Meals | Breakfast, lunch, dinner, late-night meal, and snack. Each slot allows multiple items or entries. Store description, optional photo, and optional estimated or user-entered energy in kcal. | Known kcal by meal or day. Mark days with partial calorie information. |
| Water | An intake event with a volume and time. Provide quick amounts and a custom amount. | Daily total in mL. |
| Sleep | Start and end times, with an optional note. The daily diary assigns an overnight entry to the wake date and retains both original timestamps. | Sleep duration per day. |
| Period | Start and end dates with an optional note. Show when enabled by the profile setting. A female profile enables the card by default. An explicit preference controls visibility and can be changed at any time. | Calendar for recorded dates. Cycle length and duration lines where sufficient data exists. |
| Body | Dated height and weight. Separate measurement types for chest, waist, hips, upper arm, and thigh, with room to add more. | An individual line chart for height, weight, and each circumference type. |
| Profile | User-set sex with an unspecified option. Use the setting for interface defaults. | Categorical display. |

Store event dates in the user's calendar and audit timestamps separately. Use consistent stored units, retain source and estimate status, and chart real measurements. Missing observations are gaps. Healthy-day goals or calorie targets can be configured separately from observed data if added later.

## Finance

Open the current month's statement with a month picker and a currency selector. Show income, expense and net for that currency, followed by separate income and expense category totals ordered by amount. Tapping a category shows its entries or the available imported breakdown. Enter and update accounts using confirmed Finance chat proposals. Use integer minor units and keep currencies separate. Categorize unassigned amounts as uncategorized. Preserve historical monthly totals as totals, with any existing breakdown visible and the remainder distinguishable. An imported aggregate and overlapping detail must never contribute twice to a total.

### Future same-device SoAccount integration

The current SoAccount CSV exporter already groups by month or year, currency, entry kind, and category. Start with a user-selected month and a read-only import preview. Define a versioned category-summary exchange format for repeat synchronization with a stable source ledger and category ID, period, currency, totals in minor units, and a revision. Re-importing the same source and month replaces its previous snapshot. SoAccount owns the imported books and SoXin owns the finance entries confirmed in its conversations. If they overlap, surface the choice of source before combining totals. Apply SoAccount's existing transaction classification so a transfer or debt settlement does not become ordinary spending. Reference implementation is `lib/features/statistics/data/csv_export.dart` in the sibling SoAccount repository.

Use a user-initiated share or file transfer on both platforms. For a closer integration, Android can share a scoped content URI. iOS can use Documents, or a shared App Group when both apps are signed under the same development team with the entitlement. Exchange normalized summaries at the app boundary and keep separate database schemas. [Android file sharing](https://developer.android.com/training/secure-file-sharing/setup-sharing) · [iOS document picker](https://developer.apple.com/documentation/uikit/providing-access-to-directories) · [Apple App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups)

## Chat, providers, and local record access

Give General, Health, and Finance their own conversation histories. Show current-day totals in Health. Show income and expense lines in Finance using the current month and the five preceding months, with one currency selected at a time. Upgrading or restoring unassigned conversations places them in General.

- Preserve conversations, replies, photo attachment, and retry. Store history locally and assemble a bounded recent window, selected memory, and the current turn for each provider call. A model switch affects subsequent turns in that conversation. An in-flight turn keeps its chosen provider and model.
- Put providers, API key, connection test, model ID and model capabilities in Settings. DeepSeek is the first named adapter and uses `deepseek-flash` through the Responses API. Add a configurable OpenAI-compatible Chat Completions adapter for other services, with an HTTPS endpoint and a manually entered model ID. Offer model discovery when supported. Keep the chat model and memory model independently selectable. Test text, image input, and structured output independently so a text-only model can still be selected for text chat. [DeepSeek Responses API](https://api-docs.deepseek.com/guides/responses_api/) · [DeepSeek Vision](https://api-docs.deepseek.com/guides/vision/)
- Let the model request named queries such as meals in a date range, a weight trend, or a month's category totals. Execute queries through the validated local repository, with bounded date ranges, result counts, and field selection. Attach only the results relevant to the turn. Give the owner control over which data domains the model can read, with separate opt-ins for period data and finance. Record source IDs so a result can link back to the original entry.
- Read the current database state before applying any extraction from the same turn. The model returns typed record proposals. Preview model-suggested writes for confirmation by default. Run validation and apply the accepted changes and the turn's replay marker in one transaction. Recheck the target's revision if the owner edited a record while a proposal was pending. A retry can resume the turn without writing the same record twice. Edits to an existing profile value keep its history. Manual edits and accepted model proposals use the same repository rules.
- Track provider error classes, including authorization, connectivity, limits, and unavailable capabilities. Use provider-reported usage to measure latency and per-turn model cost during development. Keep keys out of logs, exports and repository fixtures. Use inline image payloads sized to the selected provider's limits.

## Data migration and cutover

1. Inventory the legacy SQLite databases, the active CSV generation or a local copy of a selected legacy snapshot, and the Dashboard chat database. Produce a versioned CSV export and preview counts by collection. Keep export and import user-driven and the source data readable until validation is complete. Use CSV backup and restore for portability. The mobile app has no Git synchronization.
2. Map legacy Diet to meal entries and historical Finance to monthly totals and detail. Preserve profile history and retain legacy workout and activity as queryable history. Preserve Dashboard conversations and messages that actually exist in the old transcript store. Treat Discord or Codex session references as legacy metadata. Import a Discord transcript only when the owner provides an export containing the conversation.
3. Preserve stable IDs, dates, units, currencies, and provenance. Map known meal aliases and surface unresolved categories in the preview. Stage and validate the import before applying a transaction. Prove re-import idempotency and compare counts, selected record IDs, and numeric totals. Provide backup and restore through the mobile file picker.
4. Verify migration in a parallel Android preview installation. Check package ID, version code and signing certificate before any in-place Android upgrade. After the new release and restore paths pass, retire the old desktop, Discord, Termux, and daemon entry points. Retain any one-time export helper only as a migration tool.

## Build order and acceptance

| Stage | Deliverable | Acceptance |
| --- | --- | --- |
| 1. Mobile foundation | Flutter Android and iOS projects, navigation, local repositories, provider settings, and app assets. | Android starts with Wi-Fi off and no Termux installation. Verify local reads after app restart and secret isolation. Run shared Dart tests. |
| 2. Health and finance | Daily diary, forms and trends for each health metric, and the categorized monthly finance statement. | Add, edit and backdate each record. Verify charts with gaps, overnight sleep, period visibility, partial calories, distinct currencies, and monthly category totals. |
| 3. Chat and API providers | DeepSeek and a configurable compatible adapter, model switching, photos, scoped local queries, and record proposals. | Send a photo and approve a derived meal, then retrieve it in a fresh conversation. Verify model switching, offline retry, unsupported image input, and duplicate-write prevention. Test a second adapter against a controlled fixture endpoint. |
| 4. Migration and release | Read a legacy export, restore a backup, and ship the standalone Android package. | Compare legacy counts and totals, restore from a failed import, and verify the APK on the Xiaomi 13 both with an empty database and with migrated synthetic data. Review iOS project configuration and document build and device verification as pending. |
| Later. SoAccount | One-way category summary import and refresh on the same device. | Re-import a revised month without duplicates, keep currencies and local rows distinct, and reject unsupported exchange versions. |

Open product decisions are tracked in [questions.md](questions.md).
