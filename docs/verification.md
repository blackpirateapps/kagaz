# Verification

Use only synthetic identities and test files. The automated suite runs in CI and also runs locally using the pinned toolchains in the [setup guide](setup.md).

```sh
cd apps/mobile
flutter test
```

GitHub Actions runs Flutter analysis and tests in **Test Kagaz**. The separate **Build signed Android APKs** workflow builds the three release APKs on pushes to `main` and on demand. See [signing setup](setup.md#signed-apks-in-github-actions).

Run the Worker checks from `services/api`. Put the pinned `sqld` executable on PATH, or set `KAGAZ_SQLD` to its absolute path.

```sh
npm ci
npm run check
npm test
```

The mobile tests cover known-answer and identity-bound AEAD, KDF bounds, password and recovery rewraps, stream truncation and tampering, and the Cupertino flows at phone size and large text. The Worker integration test runs the bundled Worker under workerd with a local libSQL server and emulated R2. A virtual authenticator signs real WebAuthn test challenges. The test covers independent invite accounts and cross-account access, replay and wrong-origin rejection, backup passkeys, attachment retries, quotas and cleanup, concurrent password revisions, and unchanged R2 ciphertext during password changes.

For visual review, set `KAGAZ_SCREENSHOTS` to an output directory and `KAGAZ_SCREENSHOT_FONT` to a local sans-serif TTF, then run `flutter test test/vault_ui_test.dart`. The suite captures Vault, Details, and Add Attachment in Light and Dark at 390 × 844 logical pixels and checks the sheet and details at 320 × 600 with 2× text. Captures contain synthetic records.

## Staging and release acceptance

These checks need a staging domain with a signed app and private storage. Automated checks use virtual credentials and do not substitute for platform credential providers.

- Register two invited test accounts on an authorized Android build. Sign in from a clean install on a second device. Try an expired invite, disallowed APK certificate, and an unavailable or cancelled provider. Inspect the HTTPS association file and credential discovery.
- On Android, select several synthetic files in one **Add Attachment** operation. Switch apps briefly and return to the same screen. Leave the vault idle for five minutes, then unlock and check the screen again. Repeat with the power button from Details, an attachment preview, and the Inbox.
- Create the four independently encrypted Aadhaar attachments from synthetic PDF and JPEG files. Exercise changes, search, masking, previews, explicit share export, settings themes, text size, TalkBack, and biometric consent and fallback. Verify the app switcher has no document contents and preview files are gone after lock and reboot.
- Verify offline navigation of already decrypted details. Interrupt reserve, upload, and commit separately. Reconnect without duplicate records, confirm storage quotas include reservations, and ensure document deletion hides dependent objects before the cleanup worker runs.
- Change the passphrase and inspect the attachment ciphertext hashes, document and attachment rows, Turso envelope revisions, and R2 operation counts. Confirm a clean session can unlock and open every file using the new passphrase. Confirm the old passphrase fails. Repeat with the recovery key.
- Benchmark the pinned Argon2id parameters on a representative low-end Android device. Record device model, OS, median, p95, and any resource errors. Verify release signing and service observability with a staging environment before accepting real files.
- On an Apple toolchain, build and verify an iOS device installation separately. Verify associated domains, passkeys, Keychain controls, system UI, and iPad share anchoring.

## Auto Import

Run the full Flutter suite from `apps/mobile`. The native interoperability fixture in `test/fixtures/native_import_v1.json` contains test keys and ciphertext produced by the production Kotlin encoder. Flutter tests decrypt this fixture, check context substitution, tampering, truncation, and read the same ciphertext with a file key rewrapped for a destination document.

Run Android JVM tests with JDK 21 and host libsodium available on the library path. This Gradle task does not build an APK.

```sh
cd apps/mobile/android
./gradlew :app:testDebugUnitTest :app:compileReleaseKotlin
```

Set `KAGAZ_IMPORT_FIXTURE` to an absolute output path and rerun the JVM tests to emit a fresh Kotlin fixture. The JVM tests exercise libsodium through the same JNA interface used by WorkManager. They cover type detection, temporary filenames and refusal to finalize a changing or cancelled stream. They do not exercise a real Android provider, Keystore, or WorkManager scheduler.

The Worker suite runs the new migration twice with local libSQL and emulated R2 and checks cross-account and cross-device access, revocation, expiry, staged upload retries, conflict handling, key rotation, organization receipts, and cleanup without deleting a reused object.

For captures, set `KAGAZ_SCREENSHOTS` and `KAGAZ_SCREENSHOT_FONT` and run `flutter test test/vault_ui_test.dart` from `apps/mobile`. The `import-*` captures cover Vault, Inbox, the Organize sheet, and Auto Import in both themes at 390 × 844 and 360 × 800, plus 320 × 600 at 200% text scale.

### Signed app and staging acceptance

- Use synthetic PDF, JPEG and PNG files. Enroll a local folder with **Import new files only** and verify that files already in the folder and its subfolders stay excluded. Repeat with **Import existing files too**, with recursion both on and off.
- Add files with old modification times, renamed copies, and matching contents in overlapping folders. Copy a partially written or temporary file, modify a queued file, and remove one before upload. Verify stability checks, deduplication, explicit reimport and source-file retention.
- Turn automatic uploads off with an active watched folder and use **Sync Now**. Confirm the files arrive, the toggle stays off, and another file waits for a new manual request. Repeat with Wi-Fi unavailable, then restore Wi-Fi.
- Lock the vault and leave the app. Let WorkManager run on its schedule. Disable Wi-Fi during an upload, restore connectivity, and confirm eventual finalization and one Inbox entry per file. Reboot and test retained folder grants and background work. Force-stop separately and verify resumption when reopened.
- Revoke the folder permission and recover it through the picker. Disable uploads during a scan and an upload. Re-enable uploads, rotate the import key, reconnect another enrolled device, and verify credentials and queued files are isolated on sign-out or switching accounts.
- Preview, rename, delete and organize from two devices. Check document revisions and attachment counts, read imports encrypted before rotation after a clean sign-in and vault recovery, and verify cancellation leaves each Inbox selection intact.
- Deny notification permission, then opt in and allow it. Verify background importing in both cases and check notification content and lock behavior. Exercise TalkBack and VoiceOver at large text sizes and verify the app switcher hides decrypted files.

### Import diagnostics on Android

In the signed app, tap **Sync Now**, then open **Settings → Auto Import → Import diagnostics**. The report refreshes while open and includes queue counts, Android worker states, and the latest scan or upload phase. It keeps the 12 most recent events with fixed error codes and any numeric HTTP status. The report stays on the device.

Turn on **Allow screenshots** to capture the diagnostics. Verify that the screenshot contains only the redacted report. Leave the screen and reopen it to verify that screenshots are off again. Check that Android still blocks screenshots on the Vault and Inbox screens.
