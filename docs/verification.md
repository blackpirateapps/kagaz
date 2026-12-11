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
- Create the four independently encrypted Aadhaar attachments from synthetic PDF and JPEG files. Exercise changes, search, masking, previews, explicit share export, Android background locking, settings themes, text size, TalkBack, and biometric consent and fallback. Verify the app switcher has no document contents and preview files are gone after lock and reboot.
- Verify offline navigation of already decrypted details. Interrupt reserve, upload, and commit separately. Reconnect without duplicate records, confirm storage quotas include reservations, and ensure document deletion hides dependent objects before the cleanup worker runs.
- Change the passphrase and inspect the attachment ciphertext hashes, document and attachment rows, Turso envelope revisions, and R2 operation counts. Confirm a clean session can unlock and open every file using the new passphrase. Confirm the old passphrase fails. Repeat with the recovery key.
- Benchmark the pinned Argon2id parameters on a representative low-end Android device. Record device model, OS, median, p95, and any resource errors. Verify release signing and service observability with a staging environment before accepting real files.
- On an Apple toolchain, build and verify an iOS device installation separately. Verify associated domains, passkeys, Keychain controls, system UI, and iPad share anchoring.
