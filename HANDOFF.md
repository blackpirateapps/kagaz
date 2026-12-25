# Kagaz AI handoff

Kagaz is an invite-only encrypted document vault. Read [AGENTS.md](AGENTS.md) before working here. Start from `main` in [blackpirateapps/kagaz](https://github.com/blackpirateapps/kagaz).

## Where to work

| Area | Location |
| --- | --- |
| Flutter screens and light/dark theme | `apps/mobile/lib/ui/` |
| Vault state, cryptography, API, and device integration | `apps/mobile/lib/vault/` |
| Flutter tests | `apps/mobile/test/` |
| Cloudflare Worker, migrations, and API tests | `services/api/` |
| Operator setup and protocol | [docs/setup.md](docs/setup.md), [docs/api.md](docs/api.md), [docs/crypto-format.md](docs/crypto-format.md) |
| Original design materials | [Build brief](Document_Vault_Coding_Agent_Prompt.md), [three-screen mockup](Three-Screen%20iOS%20Document%20Vault.png) |

The later account requirement adds username/password signup and sign-in alongside passkeys. Both signup methods require an invitation. The account password goes to the Worker over HTTPS and has a salted scrypt verifier. The separate vault passphrase derives the encryption key on the device. The first account follows the same invite flow as later accounts.

## Document editing

- Open **Edit** from Details to change the document name and fields. The **Add Field** and **Edit Field** sheets support Unicode text, dates, and masked text. Field IDs are stored inside encrypted document details and are assigned to older fields when saved through the editor.
- **Done** uses the existing encrypted save and revision check. Failed saves keep the draft, and revision conflicts require reviewing the latest version before retrying. **Edit Properties** and **Delete Document** are available on Details, alongside attachment management.
- Compared synthetic Aadhaar editor and Add Field captures with the supplied mockup. The Flutter tests cover Unicode and field IDs through an encrypted save and reload, field removal and cancellation, retries and conflicts, masking, and a dark 320 × 600 layout with 2× text and keyboard insets.

## Detail actions and attachment metadata

- Tap a visible value or Notes on Details to copy its exact text. Reveal masked fields before copying. Android marks copied values as sensitive for the system clipboard preview. [Android clipboard guidance](https://developer.android.com/develop/ui/views/touch-and-input/copy-paste#sensitive-content)
- Use **Edit → Change Icon → Done** on an existing document, or **Icon** on New Document. **Template default** restores the template icon. Custom icons are stored with encrypted document details.
- The Add Attachment sheet, attachment list, and preview show pixel dimensions for newly uploaded JPEGs and PNGs. The app reads the dimensions on the device and stores them in the existing encrypted metadata in Turso. Older uploads without those fields continue to show file type and size.
- Flutter 3.50.3 passed 19 tests, including clipboard interactions, icon selection and reset, and encrypted JPEG and PNG dimension round-trips after rename and reload. Flutter analysis completed with informational lints. The signed Android workflow runs after the push to `main`.

## CI and verification

- [Test Kagaz](.github/workflows/test.yml) runs Flutter analysis/tests and Worker integration tests. The [run for `3ddc95e`](https://github.com/blackpirateapps/kagaz/actions/runs/48829179296) passed. The editor change passed 15 local Flutter tests. Analysis completed with informational lints.
- [Build signed Android APKs](.github/workflows/build-apk.yml) runs on pushes to `main` and manual dispatch. GitHub installs the Android SDK and runs Flutter 3.50.3 on JDK 21. JDK 21 addresses a release lint crash triggered by `List.removeLast()` on JDK 17. The [run for `3ddc95e`](https://github.com/blackpirateapps/kagaz/actions/runs/48829179500) succeeded and uploaded signed APKs for `arm64-v8a`, `armeabi-v7a`, and `x86_64`.
- GitHub signing uses the repository secrets `KAGAZ_KEYSTORE_BASE64`, `KAGAZ_KEYSTORE_PASSWORD`, `KAGAZ_KEY_ALIAS`, and `KAGAZ_KEY_PASSWORD`. The signed APK workflow embeds the public production origin `https://kagaz.blackpiratex.com`.

## Production

- Deployed Worker version `14ca920d-f04f-4355-94e2-538670ee79d5` to [kagaz.blackpiratex.com](https://kagaz.blackpiratex.com/v1/health) with the current attachment transfer routes, the private R2 Standard bucket `kagaz-private-production`, the Turso database `kagaz-production`, and the five-minute reconciler. All three production migrations applied. Cloudflare holds the database credentials as Worker secrets.
- Verified public DNS, HTTPS health, [Android Digital Asset Links](https://kagaz.blackpiratex.com/.well-known/assetlinks.json), and the expected HTTP 401 for an unregistered username. The production database is separate from staging. New production accounts require a production invite. The signed production APK workflow succeeded for `25c7a34`. [Signed APKs](https://github.com/blackpirateapps/kagaz/actions/runs/49213183997#artifacts)
- Migrated the staging snapshot to production with the existing account ID, username and password verifier, and encrypted vault and import keys. The migration checked all 170 destination ciphertext objects against staging using SHA-256 before committing one account, 23 documents, 113 attachments, and 57 Inbox files. A post-commit production snapshot matched the staging snapshot and the foreign-key check passed. Staging data remains available as a separate copy.
- The migrated user signs in on the production build using the existing account password and unlocks with the existing vault passphrase. Old sessions and Auto Import credentials stay scoped to staging. Use **Reconnect uploads** to enroll the Android device in production. Production sign-in, unlock, and file preview with the owner's credentials still need a device check.

## Staging

- Worker `kagaz-api-staging` serves [kagaz-staging.blackpiratex.com](https://kagaz-staging.blackpiratex.com/v1/health). The health endpoint returned `{"ok":true}`. An unregistered synthetic account received the expected `401 account_credentials_invalid` response from password sign-in.
- The Worker uses the private R2 Standard bucket `kagaz-private-staging`, the Turso libSQL database `kagaz-staging`, and a reconciliation cron that runs every five minutes. All three SQL migrations have been applied. Cloudflare stores `TURSO_URL` and `TURSO_TOKEN` as Worker secrets.
- The last staging deploy used the ignored local file `services/api/.wrangler/kagaz-staging.toml`. In a fresh checkout, restore the staging custom domain and passkey variables before redeploying. See [deployment setup](docs/setup.md). [Android Digital Asset Links](https://kagaz-staging.blackpiratex.com/.well-known/assetlinks.json) serves the configured release signing association.
- Create an account in the installed app under **Create account with invite**. An operator can generate a fresh single-use code with `npm run invite -- 30` in `services/api`, using the staging database connection in the environment.

## Pending verification

Verify signup, passkey association, and attachment upload and preview on a physical Android device using a signed artifact and synthetic records. The deployment check covered API health and rejected credentials. iOS build and device verification are also pending. See the [verification checklist](docs/verification.md).

Verify the editor with TalkBack and VoiceOver on physical devices, including masked-field announcements, keyboard navigation, and the app switcher after revealing a value.

Verify copying into another app and uploading a JPEG and a PNG from the Android system picker using the signed artifact. Check that the dimensions still appear after reopening the vault.

## Auto Import and Inbox

- Android watches user-selected folders through SAF and runs periodic and on-demand WorkManager scans with a durable SQLite queue. Discovery works offline. Uploads use a restricted, Keystore-protected device credential and an authenticated public key so the worker can encrypt while the vault is locked. Originals are retained.
- The account Inbox supports finalized file previews, rename and delete, multi-selection, and organization into new or existing documents. A single revision-checked transaction moves encrypted object references and rewraps file keys without rewriting R2. Key rotation retains old encrypted key envelopes. The mobile app keeps Inbox access on iOS.
- Apply `0003_auto_import.sql` in staging before deploying the updated Worker. [Deployment and Android setup](docs/setup.md#automatic-folder-import), [API](docs/api.md#auto-import), [security design](docs/auto-import-design.md), [wire format](docs/crypto-format.md#automatic-imports-format-1)
- Local verification passed 32 Flutter tests, Android JVM encryption tests and release Kotlin compilation, and the Worker integration suite with two migration passes against local libSQL and emulated R2. Staging health returned `{"ok":true}` from the existing deployment. The reference screens were rendered in light and dark at three sizes. The repository’s workflow builds signed APKs after the push.
- Physical-device background execution, persistent URI grants and Keystore checks, reboot, second-device recovery, and TalkBack and VoiceOver acceptance are pending. [Verification steps](docs/verification.md#auto-import)
- The initial GitHub test run exposed a narrow-screen settings timestamp overflow with Flutter’s default test font. The timestamp now wraps within its allotted width, and the 320 × 600 test scrolls to the Inbox entry before tapping. All six reference-size and theme cases passed with the default font after the fix.
- The signed workflow found a corrupt Android SDK CMake download during Gradle configuration. It now installs and checks CMake 3.22.1 during SDK setup with retries. The signing and APK verification steps use the existing workflow.

### Manual Sync Now

- **Sync Now** requests an account-bound one-time scan and upload for active watched folders. The automatic-upload switch governs recurring and app-open work. Manual uploads still follow the Wi-Fi preference, and the app can queue files offline.
- Verified 33 Flutter tests, including the paused-state Sync Now button, and five Android JVM tests, including the paused-worker account check. Release Kotlin compilation passed. Physical-device manual sync is pending.

### Staging Auto Import rollout

- Applied `0003_auto_import.sql` to `kagaz-staging` and reran the operator migration command to verify the stored checksums. Deployed Worker version `7b3e0671-46b7-441f-a2fa-4cbd45fb0110` with the existing staging domain, private bucket, and five-minute cron.
- Staging passed API health, import credential enrollment and renewal, upload scope enforcement, synthetic ciphertext upload and finalization, Inbox download and removal, and credential revocation on sign-out. Removed the synthetic account records and queued its object for reconciliation.
- With the signed app from `7b3f538`, **Reconnect uploads** can enroll this device and **Sync Now** can use the staging service. Android folder and background execution still require device verification.

### Signed Android import queue

- A previous signed APK omitted JNI classes required by the bundled JNA library. The release shrinker now keeps the JNA bindings, and the signed workflow checks the DEX definitions and native libraries for all three architectures.
- Sync Now keeps its pending state while work is scheduled. The uploader chains successive batches of eligible files and uses their recorded stability and retry times. The screen reports an encryption startup failure separately from the folder scan. Previously excluded files have an explicit confirmation and a one-time sync action.
- All 34 Flutter tests and five Android JVM tests passed, including the queue status regression. Release Kotlin compilation passed. A host SQLite check drained 182 ready rows in 23 batches and verified delayed and excluded rows stayed ineligible. The earlier signed APK failed the new JNA check as expected. Device-side uploads with the updated APK still need verification.

- The first binding rule retained desktop AWT APIs and failed in the signed workflow. The narrower rule passed release R8 locally, and inspecting the resulting DEX confirmed the JNI classes and initialization methods are present. The signed workflow checks both across the split APKs.

### Android import diagnostics

- **Settings → Auto Import → Import diagnostics** shows queue counts, readiness, WorkManager states, network and battery conditions, and recent scan and upload phases with allowlisted error codes and HTTP statuses. The local report excludes filenames, folder paths, account identifiers, credentials, and raw exception text.
- **Allow screenshots** applies to the separate diagnostics window and resets when it pauses. The main vault window continues using Android screenshot protection.
- All 35 Flutter tests and seven Android JVM tests passed, including the settings entry and event redaction and retention. Release Kotlin compilation passed. Android screenshot capture and the user’s pending queue still need on-device verification. [Diagnostic verification](docs/verification.md#import-diagnostics-on-android)

## Shared signup invitations

- **Settings → Share Invite Link** verifies the account before creating a single-use invitation that expires in 24 hours. Each account can issue five per UTC day. The HTTPS landing page can open mobile signup with the invitation filled in, and signup accepts a pasted link or code. The Worker stores the code hash and the browser keeps the code in the URL fragment.
- Flutter passed 36 tests. TypeScript checks and both Worker integration cases passed, including authenticated issuance, proof replay rejection and single-use redemption. Deploy the updated Worker before verifying the landing page, native link opening, and share sheet on signed devices.

## Expanded document icon picker

- **Icon** on New Document and **Edit → Change Icon** now show a searchable grid with 71 Lucide choices alongside the existing icons. The encrypted icon names and template reset continue to work with older records.
- Flutter passed 36 tests, including searching and selecting a Lucide icon, restoring the template default, and round-tripping the new icon through encrypted storage. Verify the Lucide glyphs in a signed Android build.

## Vault sorting and filters

- The Vault list has **Sort** and **Filter** controls alongside search. Sort by title in either direction, category, or attachment count. Filter by category, tag, and attachment presence. Filters combine with search and leave the Inbox entry accessible.
- All 37 Flutter tests passed. Coverage includes reverse title order, combined search and attachment filtering, category filtering with one matching record, and scrolling to a sorted document on a narrow display.

## Recovery key copy and rotation

- **Copy Recovery Key** is available during vault setup and in **Settings → Recovery Key** when generating a replacement. Save and acknowledge the new key before activating it with a fresh account verification. Earlier keys cannot be reconstructed from their recovery envelopes.
- Rotation replaces the encrypted recovery envelope using a compare-and-swap check. The password envelope, vault key, encrypted documents, and attachments keep their existing values. Retrying a confirmed replacement is safe.
- All 38 Flutter tests and both Worker integration cases passed. Coverage includes clipboard copy before activation, cross-account proof rejection, and concurrent rotations. Verify account reauthentication and recovery with a rotated key on a signed device after deploying the Worker.

## Encrypted Vault list cache

- The device restores the latest document and attachment metadata after unlock from an authenticated, account-bound snapshot. Fresh snapshots can skip the document list request for one minute. Pull to refresh still syncs with the service. A previously signed-in device can unlock and read its saved list when the Worker is unreachable.
- The cache contains encrypted metadata and is cleared on sign-out. Lock clears the unlocked key and list from memory. The protected account state holds the passphrase envelope for offline unlock.
- All 39 Flutter tests passed, including offline cold start, lock and reopen without a list request, wrong-key rejection, deletion persistence, and sign-out cleanup. Verify device storage and offline reopening with a signed build.

## Encrypted Inbox cache and continuous scrolling

- The Inbox requests another page as the reader approaches the end. Date headers and file rows are built as they scroll into view. Refresh preserves the loaded depth, and upload notifications trigger a refresh when they are newer than the cached list.
- Previously fetched Inbox pages, cursors, and wrapped import keys use an authenticated local snapshot. Lock clears the in-memory Inbox. Unlock restores its saved pages, including when offline. Rename, delete, and organize update the cached lists.
- All 41 Flutter tests passed, including automatic pagination, offline Inbox reopening with cached import keys, preserving loaded pages on refresh, and persisting rename and delete. Flutter analysis completed with informational lints. The signed Android workflow and physical-device acceptance remain to be verified after push.

## Attachment file filters

- Details shows PDF, Images, and Other pills when at least two of those categories are present. Tap a selected pill again to show all files. Classification accepts any image MIME type and preserves unfamiliar MIME types as Other. Manual file selection accepts PDFs, images, and other files. The existing watched-folder import format support is unchanged.
- Flutter coverage passed for immediate filtering, HEIC and SVG classification, Other, and single-type visibility. Verify picker MIME handling on a signed Android build and on iOS.

## Attachment sections

- **Manage Sections** creates, renames, and removes sections. Removing a section moves its files to Unfiled. **Jump to Section** scrolls to a section within Details.
- Section names and assignments live in encrypted document details and use the document revision check. Older documents open with their flat attachment list. Details editing, property changes, reordering, and Inbox organization preserve sections.
- The Flutter widget test passed for creating a section, assigning a file, and jumping to it. Verify section navigation on signed devices.

## Encrypted attachment thumbnails

- Details and Inbox generate thumbnails on-device for visible image rows and the first page of visible PDFs. Scroll or reopen either screen to read previously generated thumbnails offline. Unsupported or unreadable files keep their file icon.
- Thumbnail generation authenticates the entire attachment before rendering it in memory. The bounded disk cache uses authenticated encryption with the vault key and binds each entry to its account, service, document or Inbox, and file. Sign-out clears the cache, and deleting files clears their entries.
- Flutter 3.50.3 passed the three cache tests, including offline restoration for both Details and Inbox, a tampered entry, and the visibility gate. The section widget test also passed. PDF rendering and on-device cache behavior still require signed-device verification.

## Device screen lock

- After unlocking with the vault passphrase, enable **Settings → Device Screen Lock**. The lock screen then offers **Unlock with device screen lock** independently of biometric enrollment. Android accepts its configured PIN, pattern, or password. iOS uses the device passcode.
- Android requires system credential confirmation and wraps the vault key with an authenticated Android Keystore key. iOS stores the key in a device-only, passcode-protected Keychain item. The option can unlock offline and is cleared on sign-out. [Android Keystore](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec.Builder.html), [Apple Local Authentication](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication)
- All four Flutter cache and unlock tests passed. Coverage includes enrollment without biometrics, cancellation, offline unlock after restart, and sign-out cleanup. Native prompts still need testing on Android 9–10, Android 11 or later, and iOS.

## Vault filter page design

- The filter page uses a collapsing Cupertino title, grouped attachment choices, and wrapping category and tag pills. Each selection has a checkmark and an accessibility state. The fixed Apply action shows the number of matching documents and uses the same predicate as the Vault list. Clear resets the draft.
- Flutter 3.50.3 passed the combined search and filter test and the 320 × 600 dark layout test with 2× text, including scrolling, Clear, and Apply. [Apple lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Apple accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility)

## Screenshot setting

- **Settings → Allow Screenshots** controls foreground capture on Android. The preference is stored on this device and defaults to off. Android reapplies protection on pause and disables app switcher screenshots on Android 13 and later. Import diagnostics follows the preference when opened and keeps its temporary override.
- The Flutter settings test passed, including opt-in and turning the protection back on. Verify screen capture, relaunch persistence, and app switcher snapshots on signed Android devices. The iOS settings omit this toggle because iOS has no public API for blocking ordinary screenshots. [Android window protection](https://developer.android.com/security/fraud-prevention/activities), [iOS capture API comparison](https://developer.android.com/agents/skills/migration/ios-to-android/references/screenshots-screengrab)

All 47 mobile tests passed with Flutter 3.50.3. Flutter analysis reported informational lints. APK builds run through the signed GitHub Actions workflow on `main`.

## Attachment organization, menus, Settings, and Inbox

- Details groups file filters in a segmented control and reorganizes section navigation. The section manager uses grouped lists and shows each section's file count. Settings groups controls by purpose and uses a scrolling large title. Overflow menus use a shared anchored surface with grouped actions and destructive actions at the bottom. [Apple segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) · [Apple lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables) · [Apple context menus](https://developer.apple.com/design/human-interface-guidelines/context-menus)
- Long-press an attachment or tap its overflow button to view, move, copy, rename, export, inspect properties, or delete it. Move and Copy can target a section in the current document, an existing document, or a new one. Properties includes the upload date when recorded. Older attachments may have no recorded date.
- A move between sections in the same document updates its encrypted details. Other transfers use a staged encrypted upload and a revision-checked Worker transaction. The transaction adds the destination attachment and, for a move, removes the source attachment together. These transfers need temporary upload quota. Deploy the updated Worker before testing those actions on staging. The endpoint uses the existing schema.
- Inbox selection offers Organize, Cancel, and confirmed Delete. It keeps the remaining selection if a deletion stops partway. Inbox opening and initial file appearance animate with support for Reduce Motion. [Apple motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion)
- All 51 Flutter tests passed across the Flutter 3.50.3 suite and the focused Inbox rerun. Coverage includes menu placement with large text, attachment properties and section moves, encrypted upload dates, Inbox selection, and reduced motion. GitHub Actions runs the integrated Flutter and Worker tests and builds the signed APKs on push. Physical-device verification of transfer, export, menu placement, Inbox motion, and Settings with TalkBack or VoiceOver is pending.

## Linux desktop and adaptive layouts

- [Build Linux desktop](.github/workflows/build-linux.yml) builds on Ubuntu 24.04 x86-64 after pushes to `main` and supports manual dispatch. It launches the production-configured binary in a virtual desktop and uploads the complete bundle as `kagaz-linux-x86_64`. [Installation and keyboard controls](README.md#linux-desktop)
- Linux uses username and account password sign-in, a separate vault passphrase, pasted invitations, and the system Secret Service keyring for protected storage. The Inbox reads files imported on Android. Attachment previews use private application cache storage and **Export** opens the system save dialog. Passkeys and device unlock use the Android and iOS integrations.
- Wide windows show a sidebar for Vault, Inbox, and Settings. The Vault pairs the document list with the selected record. Details and Settings use two columns where space allows. Forms and lists use readable widths, sheets adapt as the window resizes, and attachment actions support a secondary click. [Apple layout](https://developer.apple.com/design/human-interface-guidelines/layout) · [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views) · [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)
- All 52 Flutter tests passed on 3.50.3, including keyboard sign-in, wide navigation, split-view selection, and an in-progress sheet draft during resizing. Analysis completed with informational lints. The Linux release bundle built locally and reached the sign-in screen from the extracted archive in an isolated X11 session with an unlocked keyring. Live-account Linux signup, keyring session restoration, and attachment pick, preview, and export still need a desktop acceptance pass.
- Build Linux releases through GitHub Actions. During installation on Fedora 44, the original artifact aborted when no Secret Service provider was running. Preloading the system unwinder with the installed artifact let the storage plugin catch the error and show the keyring message. The runner now links that unwinder before Flutter, and GitHub Actions exercises startup with and without a keyring before uploading the bundle.

## Android attachment selection and automatic locking

- In Details, **+ Add → Choose Files** supports Android's multi-select document picker. Add uploads the batch in order using each filename as its label. A single file still has an editable label. On partial failure, Retry starts with the failed file.
- An open Android vault stays available across brief app switches. It locks after five minutes without input or when the screen turns off. The app checks the inactivity deadline again on resume. Lock closes the repository and clears decrypted data. After authentication, the running app rebuilds the previous tab and screens from saved records. Unsaved form contents and pending picker selections are cleared on lock.
- Flutter 3.50.3 passed all 56 tests, including a partial batch retry, short background/foreground transitions, inactivity deadlines, and returning to the attachment sheet after unlock. Analysis reported informational lints. Physical Android acceptance of the system picker, power button, and return from a suspended process is pending. The signed APK workflow runs on push.
- Reopening a preview after lock regenerates its readable file and restores an active Rename Attachment page. Reorder Attachments also reopens from the saved document order. Navigation callbacks bind the IDs and screen options separately from the widgets that display decrypted material. The 56-test suite and the additional preview-and-rename restoration test passed.

## Large-window Vault redesign

- Desktop Vault uses a narrower sidebar with Lock at the bottom, a compact scrolling document list with a fixed search toolbar, and a document header that keeps Edit visible. Attachments get the wider column beside Details when the window has room. The sections stack in narrower windows and at larger text sizes. Document properties and deletion are in Document actions. Section management, jumping, and reordering are in Attachment options. [Apple sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views) · [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) · [Layout](https://developer.apple.com/design/human-interface-guidelines/layout)
- All 57 Flutter tests passed on 3.50.3. The desktop test covers fixed search while scrolling, action menus, the 1920-pixel window, 2× text, keyboard navigation, and draft preservation when resizing. Reviewed light and dark screenshots using synthetic data. Flutter analysis completed with informational lints.
- Linux releases use the bundle from [Build Linux desktop](.github/workflows/build-linux.yml). An unlocked production vault still needs a visual check on the installed build.

## Move attachments from the document

- In **Attachments**, choose **Select Files**, tap the files, then choose **Move to Section**. Pick a section, choose **Unfiled**, or create a section as part of the move. On desktop, drag a file by its handle to a section heading or to a destination in the drop bar. Dragging a selected file moves the selection.
- A move saves the changed assignments in one revision-checked update. **Undo** restores the affected files and removes a section created by the move if it is still empty. Undo preserves unrelated assignments and checks that the affected files still belong to the destination.
- All 59 Flutter tests passed on 3.50.3. Focused tests cover a failed save and retry, scoped Undo, section creation at 320 × 600 with 2× text, and desktop pointer drag of multiple files. Reviewed phone and desktop screenshots with synthetic data. Signed Android and installed Linux acceptance with an unlocked test vault remain to be checked.

## Local vault authentication

- Passphrase unlock uses the envelope saved in protected storage. Biometric and device screen lock use their saved device keys. Unlock makes no service request and keeps the existing Argon2id settings. If another device just changed the passphrase, **Sync passphrase and retry** fetches the latest envelope when requested.
- Seven focused Flutter tests passed, including password and device screen lock after an offline restart with no vault API calls. Native device authentication still needs a signed-device check.

## Offline document browsing and periodic sync

- Saved Vault and Inbox metadata can restore the previous screen while a refresh runs in the background. The Vault refreshes stale metadata on reopen and foregrounding, refreshes every five minutes while open in the foreground, and supports pull to refresh.
- Six focused Flutter tests passed, including restoring encrypted metadata after an offline restart and opening a stale snapshot while the service response is held. Live-account verification on the installed build is pending.

## Seven-day encrypted attachment cache

- Opening a document or Inbox attachment reuses its authenticated ciphertext for seven days from download. Thumbnails share the same download. Cached attachments are verified again before use, expired or corrupt entries are removed, and sign-out clears the account cache.
- In-app image and PDF previews use memory. Attachment transfers also read decrypted bytes from memory. A confirmed export writes a readable copy to the chosen destination or stages one for the system share sheet.
- The four focused Flutter cache tests passed, including concurrent preview and thumbnail requests, cached PDFs and Inbox files after offline restart, cipher authentication, cache expiry, and clearing preview bytes on lock. The preview navigation widget tests also passed. System sharing and PDF previews still need device checks.

## Device screen lock as the default

- When Device Screen Lock is enabled, **Unlock with device screen lock** is the primary button. The passphrase field appears when the user chooses **Use vault passphrase**. Cancelling the system prompt leaves the lock screen ready to retry.
- The focused Flutter widget test passed for the default button, cancelled authentication, switching to the passphrase and back, and successful device unlock. Native prompts still need signed-device verification.

## Local App PIN

- **Settings → Device Privacy → App PIN** sets, changes, or removes a six- to twelve-digit PIN on Android, iOS, and Linux. Setting or changing it verifies the vault passphrase locally. Device Screen Lock takes precedence when enabled. Otherwise, a configured App PIN is the default, with the vault passphrase available from the lock screen.
- The PIN wraps the vault key using Argon2id and a random secret. The envelope, secret, and attempt counter live in protected storage under the local session. After five incorrect attempts, unlock another way and set a new PIN. Sign-out deletes the local PIN state.
- All 62 Flutter tests passed on 3.50.3. Analysis completed with informational lints. Tests cover PIN setup, confirmation, offline restart, the persisted attempt limit, device screen lock precedence, and removal on sign-out. Live-account testing on the installed Linux bundle and native mobile verification are pending.
