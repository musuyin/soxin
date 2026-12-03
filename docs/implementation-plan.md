# SoXin mobile implementation and acceptance

Use synthetic records for each gate. The [mobile rebuild plan](mobile-rebuild-plan.md) defines the product. The [legacy plan](../legacy/docs/implementation-plan.md) documents the archived service.

1. **Offline startup.** Install the Flutter preview on Android, enable airplane mode, and open to today's Health screen. Save a meal and water, force-stop, reopen, and verify both. Open all tabs and Settings without an API key.
2. **Health and finance.** Add and edit every record type. Verify overnight sleep, backdating, sex-based period visibility and manual overrides, missing days, and partial calories in 7-, 30-, and 90-day trends. In Finance, compare the same month in two currencies and open a category to inspect its entries.
3. **Conversation.** Configure separate chat and memory models. Send a synthetic meal photo, inspect its proposal and confirm. Open a fresh conversation and ask about the saved meal. Repeat with the compatible provider. Try a failed send in airplane mode, restart, retry, and verify that repeated confirmation has one effect.
4. **Migration and backup.** Convert synthetic legacy data, compare counts and currency totals, import twice, and compare after a fresh restore. Run the device's file picker and confirm photo restoration. Run the same checks on a preview profile before importing real data or retiring the old runtime.
5. **Platform handoff.** Build and exercise the Android preview on the Xiaomi 13. Verify iOS signing, native plugin registration, photo access, Keychain and file-picker behavior on macOS with Xcode and a device before iOS release.
