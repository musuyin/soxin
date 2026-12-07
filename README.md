# SoXin (素心)

SoXin is a standalone Flutter app for Android and iOS. The bottom navigation has Chat and Data. Chat offers General, Health, and Finance projects with separate conversation histories. Health shows today's diary totals. Finance charts six months of income and expenses for one currency at a time. The Data tab contains an editable health diary with inline trends, read-only finance statements, and editable personal profile and history. Add or update finance records by confirming a proposal in Chat.

Records and conversations live in the app's private SQLite database. Data, history, and CSV backup work offline. Chat uses the HTTPS provider configured in Settings.

Chat opens at the latest messages, supports up to eight photos in one turn, and renders replies as selectable Markdown. Configure each project's conversation refresh frequency in **设置 → 会话刷新**. General keeps its session by default, Health starts a new session each day, and Finance starts a new session each month.

SoXin posts a local notification after saving a reply when notifications are allowed. Each turn displays model usage and available cost estimates in yuan. DeepSeek turns can also show a balance snapshot. Today's health summary stays visible when scrolling through Health messages.

In Data, tap a meal slot, water, sleep, or workout tile to see or edit the day's details. Sleep uses 24-hour wheels and is filed under the wake date. A bedtime later on the clock defaults to the previous evening. The daily health card compares recorded intake with estimated resting energy and shows the carbohydrate, fat, and protein energy shares when grams are available. Set sex and birth date in **设置 → 个人设置** for the resting energy estimate. Health trends show vertical-axis values. Height and weight are carried forward for their own values and for BMI.

In **数据 → 财务**, choose a month and currency to view the balance and category donuts for income and expenses. Each category shows its amount and share of the corresponding monthly total. Tap a category to see the underlying entries.

Download the Android ARM64 preview APK from [GitHub Releases](https://github.com/musuyin/soxin/releases).

On Android, open the settings gear in the upper-right corner and choose **应用更新 → 检查更新**. The checker includes published previews. After downloading a verified APK, choose **安装更新** and confirm in the Android installer. If Android asks for permission to install unknown apps, open the permission page from SoXin and return to install. Existing v0.2.0 installations need a one-time APK installation to add the updater.

## Run and test

Use Flutter 3.47.7 with Dart 3.13.5. Android development uses JDK 17 and an Android SDK configured for Flutter.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

The Android preview uses app ID `app.soxin.soxin` and can be installed alongside the legacy Android app. The current Gradle configuration signs local previews with the debug key. For local development with an attached phone, use `flutter run -d <android-device-id>`. Android acceptance covers airplane-mode entry, process restart, CSV through the platform picker, and a synthetic photo conversation. See the [acceptance checklist](docs/implementation-plan.md).

On Windows, the split build can also run from a prepared Flutter checkout with the Gradle wrapper and dependencies already cached. Set `ANDROID_HOME` to the Android SDK. If the Gradle cache is in a custom location, set `GRADLE_USER_HOME` to the directory containing its `wrapper` and `caches` folders. From PowerShell, run `android\gradlew.bat -p android :app:assembleRelease --offline '-Ptarget-platform=android-arm64,android-x64' '-Psplit-per-abi=true'`. The APKs are under `build/app/outputs/apk/release/`.

The iOS project includes the camera and photo library permissions and Keychain configuration. On macOS with Xcode, configure the Runner signing team and run `flutter run -d <ios-device-id>`. iOS build and device checks remain pending. [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)

## Model settings

In **设置 → 对话人格**, describe the assistant's preferred tone, form of address, or response style and choose **保存人格**. Saved preferences apply to the next reply in any chat project. Clear the field and save to restore the default style.

DeepSeek starts with `deepseek-flash` in both roles. Set the chat and memory model IDs independently. The compatible provider accepts an HTTPS base URL such as `https://example.com/v1` or a complete Chat Completions URL. Use **测试连接** for a text check. Keys are stored in Android Keystore-backed storage or iOS Keychain. Finance and period records require separate read permissions in Settings. Model proposals appear in the conversation for confirmation before writing.

## CSV backup and migration

Choose **设置 → 备份与恢复** to export or import a SoXin v1 CSV. The app previews collection counts and amounts by currency, then merges new records, conversations and available photos in one transaction. Existing IDs are skipped. An imported current profile value is kept as history when that field already has a current value. Keep CSV backups private. Model settings, keys and unconfirmed suggestions stay on the original device.

The legacy TypeScript source, dashboard, Discord adapter, and Termux launcher live in [legacy](legacy/README.md). Local data and credentials at the old checkout root stay in place. The one-time exporter reads a stopped legacy installation's SQLite files or its active CSV generation. Install the archived project's Node dependencies first if needed.

```sh
npm --prefix legacy ci
node legacy/export-mobile.ts ./data ./data/soxin-2026-01-01.csv
```

Use a new filename. The exporter reports source counts, finance totals in minor units, and warnings for unknown meal types, overallocated old finance breakdowns, and unavailable archived photos. Import the file on the phone to preview and confirm. A selected legacy CSV snapshot can be passed as the third argument, with the fourth argument overriding the legacy timezone of `Asia/Shanghai`. The snapshot is read as a local directory. The app's data workflow uses explicit file transfers.

See the [design](docs/design.md) and [mobile rebuild plan](docs/mobile-rebuild-plan.md).
