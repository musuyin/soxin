# SoXin (素心)

This directory archives the TypeScript implementation. The [Flutter app](../README.md) is the active product. Existing private data and configuration may still be one level above this directory. Set `SOXIN_CONFIG` explicitly if running the archive against an existing local configuration.

SoXin is a companion for everyday conversation, personal memory, and technical collaboration. Talk to SoXin from the local dashboard or Discord, recall saved facts in a new conversation, and edit the underlying records in the dashboard. SoXin reads memory from the selected SQLite or CSV store and sends retrieved context through the local Codex CLI.

## Run the dashboard

Use Node.js 24.17 or later and npm. The dashboard runs without Discord credentials or a Codex login.

- **Windows** — With Git for Windows installed, double-click `start-soxin.cmd`, then press **D** for Discord or **A** for Dashboard. From a terminal you can also run `.\start-soxin.cmd discord` or `.\start-soxin.cmd app`.
- **macOS** — From the checkout, run `chmod +x start-soxin.command` once to make it executable. Then double-click `start-soxin.command` in Finder.
- **Bash** — Run `bash start-soxin.command` from the checkout. Use Git Bash on Windows to keep the service on the native Windows Node installation.

The launcher installs locked dependencies on first use and after dependency files change. Dashboard mode builds the web interface before starting the service. Discord mode starts the bot directly. The manual Dashboard commands are also available.

```sh
npm ci
npm run build
npm start
```

Open [the local dashboard](http://127.0.0.1:4321). Select a collection to view and edit its records. Stop the service with Ctrl+C and run `npm start` again to reopen the same databases.

In **Profile**, use **Manage fields** and **Manage tags** to maintain Chinese and English labels and aliases. Assigning an old field name as an alias moves its entries and history to the selected field. Tags can be shared by any number of entries. Existing labels with known aliases are normalized on startup. If several matched fields had a current value, the most recently updated value stays current and the others remain in history.

The defaults in [soxin.example.json](soxin.example.json) store SQLite databases under `data/` at the checkout root and use the `Asia/Shanghai` timezone. Copy the example to `soxin.local.json` to customize settings, or set `SOXIN_CONFIG` to the path of another JSON configuration. Relative data directories resolve from the configuration file. Stop SoXin and any MCP client before moving or backing up the entire data directory.

To migrate an older checkout, stop SoXin and MCP, move `.local/data` to `data`, and set `dataDirectory` to `"data"` in your local configuration. Move the whole directory, including any SQLite `-wal` or `-shm` files.

## CSV memory and Git sync

Stop App mode, Discord and MCP before migration. If a turn or import save is pending, start App mode once to recover it and stop the service again. From the source checkout, run:

```sh
npm run memory:migrate -- csv
npm start
```

The migration prints the path of a verified sibling backup. It checks records, profile history, directories, revisions and private replay markers before enabling CSV. Chat history, import jobs and sessions continue using their private databases. To return to SQLite after CSV edits, stop all clients and run `npm run memory:migrate -- sqlite-copy`. Point `dataDirectory` at the verified copy printed by the command.

Open **Sync**, enter the private Git repository and branch, select collections, then choose **Preview**. Profile includes its field and tag directories. Review incoming and outgoing rows before **Apply and sync**. To resolve a conflict, expand the affected rows and choose a result for each competing change. For two current profile values, archive the earlier fact and retain the current one. Git retains earlier versions of deleted rows. Configure HTTPS credentials or SSH in the runtime that runs SoXin. Keep the memory repository separate from the application source.

After the first successful connection, `npm run sync` uses the saved selection with App or Discord running or stopped. Resolve outstanding conflicts in the Dashboard. For a device handoff, stop the old chat process, sync both devices, then start the chosen adapter on the new device.

## Chat from the dashboard

Open [Chat](http://127.0.0.1:4321/#chat) after signing in to Codex on the device running SoXin. Send up to 40,000 text characters and up to four JPEG, PNG, or WebP photos of at most 10 MiB each. A photo can be sent with or without a caption. Select an earlier chat to continue it or use **New chat** to start a fresh Codex conversation. All chats on that installation use the same memory databases.

Chat history is stored in `dashboard-chat.sqlite` alongside the memory databases. An accepted turn continues if the browser is closed. Return to its conversation to see the reply or retry the latest failed turn. The service keeps attachment uploads while the latest turn can be retried. The transcript retains the photo count after the upload is cleared.

A Dashboard connected to the local service can queue text and photos when the browser reports offline. The queue survives service restart. Opening the Dashboard online or receiving its reconnect event resumes queued turns in conversation order.

### Build the Android APK

With JDK 17, Android SDK 36, Python 3 and the locked npm dependencies installed, build a development APK from the checkout root:

```sh
bash android/gradlew -p android :app:assembleDebug
python scripts/termux/verify.py android/app/build/outputs/apk/debug/app-debug.apk
```

On Windows use `android\gradlew.bat -p android :app:assembleDebug`. Each APK contains a version-matched Dashboard and Termux service.

To build the release variant:

```sh
bash android/gradlew -p android :app:assembleRelease
python scripts/termux/verify.py android/app/build/outputs/apk/release/app-release-unsigned.apk
```

Sign the release with the same certificate as the installed copy to upgrade it in place. The local update APK built for the Xiaomi 13 uses the workstation's debug certificate so it can upgrade the existing development installation. For public distribution, a tag matching `android-v*` runs the release workflow and signs the APK with the project's configured repository secrets.

### Open SoXin on Android

The debug APK has been installed and opened on the Xiaomi 13 with Termux 0.118.3. Open Termux once, set `allow-external-apps = true` in `~/.termux/termux.properties`, and run `termux-reload-settings`. In SoXin, choose **Grant command permission**, approve the Android prompt, and choose **Set up and open SoXin**.

For daily use, open **SoXin** from the home screen. It starts or reuses the Termux service, which stays active in the background while the WebView is in use. An existing authorized installation loads the matching service automatically after an APK update. Open SoXin again after Android stops the service. Chat requires a network connection that can reach Codex.

In the mobile header, **Memory** opens your collections and **Chat** returns to the current conversation. Use **More sections** to open Sync, individual collections, or the theme switch. The chat toolbar switches conversations and starts new ones. The composer puts photo attachment and send next to the message field. **Latest** returns to the newest message when you scroll up.

The Xiaomi 13 checks covered the bundled service checksum, the permission and result callback, unique daily work scheduling, APK upgrades, both Codex model roles, the Android photo picker, and one reply for a repeated image submission. A pending Diet write recovered after startup, the original turn retried without duplicating the record, and a fresh conversation recalled it. The closed-app daily sync still needs a device check with a configured repository.

### Run the source checkout on Android

Install the [F-Droid build of Termux](https://f-droid.org/en/packages/com.termux/). In Termux, update its packages, then install Node.js and Codex and sign in using ChatGPT.

```sh
pkg update
pkg upgrade
pkg install nodejs codex
codex login
```

From the SoXin checkout inside Termux, build the dashboard and open it in the phone's browser.

```sh
npm ci
npm run build
bash start-soxin-android.sh
```

Keep the Termux session running while chatting. The browser can add SoXin to the home screen if it offers site installation. After Android stops the Termux process, run the launcher again to restore access. The phone needs connectivity for Codex requests. The dashboard and database run on the phone and the service listens on `127.0.0.1`.

## Connect Discord and Codex

1. Install and sign in to the local Codex CLI. Run `codex --version` and `npm run check:codex` to check both model roles and confirm session resume with synthetic text.
2. Create a Discord bot, enable **Message Content Intent**, and install it in your test server with the `bot` and `applications.commands` scopes. Give it View Channel and Send Messages in the target text channels and Read Message History for message replies.
3. Copy `soxin.example.json` to `soxin.local.json`. Set `discord.allowedUser` to your Discord user ID and add your test channel IDs to `discord.allowedChannels`. Discord Developer Mode exposes the Copy ID commands.
4. Set `DISCORD_BOT_TOKEN` in your environment or add it to the ignored `.env` file in the checkout. Stop App mode, then run `npm run discord` from the checkout. This starts only the Discord adapter. App mode always starts Dashboard chat, including when a token is configured.

If Discord needs a proxy, set `DISCORD_PROXY_URL` in `.env` to your HTTP proxy URL, for example `http://127.0.0.1:7890`. Restart SoXin to apply it to Discord REST requests, Gateway connections, and attachment downloads.

Set `CODEX_PROXY_URL` in `.env` when the local Codex CLI needs a proxy. It sets HTTP and HTTPS proxy variables for the CLI subprocesses. Restart SoXin to apply new environment settings.

### Backend logs

The terminal logs Discord receipt and admission, queue wait, memory lookup, extraction, chat generation, delivery, and failures with a shared message ID. Memory validation errors include field paths and issue codes. A rejected extraction batch leaves the memory records unchanged and the chat reply can still be delivered. Message bodies, model-proposed values, and credentials stay private.

Ctrl+C closes the Dashboard listener and starts shutdown. Already accepted Discord messages can still receive replies while the queue drains. Wait for the `Service stopped` log to see when shutdown completes. If Windows asks whether to terminate the batch job, press `Y` to close the launcher.

The defaults are `gpt-6.2-sol` for chat and `gpt-6-luna` for memory, both at `high`. The model roles have separate settings under `codex.chat` and `codex.memory`. If the CLI rejects the model or reasoning level, update the indicated role's settings and run `npm run check:codex` again.

On Windows, the default `codex` setting looks on PATH and falls back to the registered Codex Desktop package. Set `codex.executable` to a specific CLI path to override discovery. Relative paths resolve from the configuration file.

### SoXin prompts

Open **Prompts** in the dashboard to edit the five Markdown files below. Drafts stay in the open dashboard until you select **Save**. If the file changed on disk after you opened it, SoXin keeps your draft and asks you to reload the saved version before making another edit. Copy any draft text you want to keep before reloading.

- [Identity](prompts/identity.md) defines SoXin's roles and basic boundaries.
- [Personality](prompts/personality.md) defines tone and emotional expression.
- [Conversation](prompts/conversation.md) defines response habits, including when a conversation can end naturally.
- [Technical collaboration](prompts/technical.md) defines how SoXin handles technical questions and deliverables.
- [Memory](prompts/memory.md) defines separate rules for using retrieved records in chat, retrieving records, extracting updates, and importing transcripts. The section headings route each set of instructions to its role.

Model calls read the current prompt files as they start, including in resumed conversations. A successful save takes effect on the next model call that uses the edited prompt. The chat model receives the first four files and the **Chat** section of the memory prompt. Each memory call receives its own memory section. For private name, address, or tone preferences, create a `personality.local.md` file beside your SoXin configuration. `codex.chat.personalityFile` can point to another file relative to that configuration. Keep technical, conversation, and memory rules in their dedicated files.

Each allowed channel has its own active session. Use `/new` to start fresh or `/resume` to list recent sessions. Use `/resume session:<id>` to select one of those sessions. A fresh session can still recall saved records. SoXin accepts text, photos, and captions. Attach up to four PNG, JPEG, or WebP images per message, each at most 10 MiB.

Retrieval and extraction run concurrently. Retrieval selects records before the service commits any proposals from the same message. For example, a photo of today's lunch captioned “How does this compare with yesterday's lunch?” can retrieve yesterday's entry and separately record today's meal. Finance records hold reported monthly totals in integer minor units. SoXin can attach a partial breakdown to a reported total and leaves isolated payments out of the monthly totals.

The dashboard binds to loopback. Use a private Discord channel for personal messages. SQLite files are local. The selected transport delivers each message, and the configured Codex models receive relevant message text, images, or selected records. The Codex CLI retains its resumable chat sessions in its own local store.

## Import chat history

Open **Import history** in the Dashboard. Choose one or more files, or choose a folder to collect its text files recursively. Upload and extract to start a job. The dashboard accepts Markdown, plain text, JSON, and other readable UTF-8 or BOM-marked UTF-16 text. Folder import skips binary files. Each request can contain up to 2,000 files and 32 MiB of encoded upload data.

SoXin understands ChatGPT conversation exports and JSON conversations with message roles, content, and timestamps. Other text formats can also be read as transcripts. The configured memory model receives each batch through the local Codex CLI. Source timestamps anchor relative dates such as yesterday. Local timestamps without a UTC offset use the configured timezone.

Review the drafts and save the ones you want. Each draft shows its source file and message. Exact repeats are skipped, existing records are preserved, and older values for known profile fields appear in field history. Import jobs survive a restart. You can retry failed chunks and review successful chunks separately. Completed chunks release their source text, while the selected records and draft provenance remain in the local databases.

## Use the local MCP server

A trusted MCP client can start SoXin's database tools over stdio. Launch Node directly so stdout carries only MCP messages. The dashboard and bot can use the same data directory while the MCP server is running.

```json
{
  "mcpServers": {
    "soxin-records": {
      "command": "node",
      "args": ["/absolute/path/to/soxin/src/adapters/mcp.ts"],
      "env": { "SOXIN_CONFIG": "/absolute/path/to/soxin/soxin.local.json" }
    }
  }
}
```

Use absolute paths appropriate to the client. Omit `SOXIN_CONFIG` to use the checkout's local or example configuration. For a shell invocation from the checkout, use `npm run --silent mcp`.

The server exports `list_records`, `get_record`, `create_record`, `update_record`, and `delete_record` across all five domains. Use `list_profile_fields` to discover Profile field and tag IDs, Chinese and English labels, and aliases. Update and delete require the current revision. Creating or replacing a current profile fact follows the same history rules as dashboard edits. The MCP server exposes writable records to its client. The built-in Discord turn runner reads through the repository and commits validated proposals with per-message deduplication.

## Verify the release

```sh
npm run typecheck
npm run build
npm test
```

The offline suite exercises all five databases, profile history, finance precision, conflicts, a photo turn with fake model runners, interrupted multi-database writes, session restoration, and the dashboard API and MCP server working against the same data. Tests use synthetic records and require loopback traffic for the API integration test.

The live Discord walkthrough requires the owner's test bot and channel. Send a text turn and a meal photo with a caption, start a new conversation, and ask about the meal. Stop Discord, start App mode, edit its estimate in the dashboard, then switch back to Discord and start a fresh conversation and retrieve the corrected estimate. Use `/resume` to return to an earlier session and confirm that a channel outside the allowlist cannot send turns or select sessions.

## Project documents

- [Design and memory fields](docs/design.md)
- [Owner decisions and open questions](docs/questions.md)
- [Contributor instructions](AGENTS.md)
- [First-release milestones and acceptance checks](docs/implementation-plan.md)
