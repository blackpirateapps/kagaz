# Build an end-to-end encrypted document vault

You are the coding agent responsible for building this app from scratch. Deliver a working Flutter app and API, migrations, automated tests, and a local setup and deployment guide. Work through the phases below and verify each phase through the normal app entry points. Read repository instructions if present. Treat the attached three-screen mockup as the visual reference for the Vault, document details, and Add Attachment screens. Use synthetic records in demos and tests.

## 1. Product and stack

Build a personal vault for identity documents, application forms, scanned signatures, and other documents. A document is a manually maintained record with editable details and zero or more independently uploaded attachments. The Aadhaar Card example contains manually entered name, number, date of birth, and address, plus four files labeled e-Aadhaar, Front scan, Back scan, and Compressed copy. All four appear in the same Attachments list. The labels are user-entered strings. Use the same model for alternate scans, blank and signed forms, and signature images.

- **Client**. Flutter and Dart. Ship an installed Android app first. Keep the Dart vault layer portable to iOS and preserve the Cupertino design on both platforms. Report iOS build and device verification separately if an Apple toolchain or signing is unavailable.
- **UI**. Flutter Cupertino widgets compatible with the pinned SDK. Use system pickers and platform authentication where needed. Scope native bridges to platform features without an adequate Flutter plugin.
- **Cryptography**. Native libsodium through Dart's maintained `sodium` bindings. Keep the encryption protocol, key lifecycle, and file I/O separate from widgets. Run expensive derivation away from the UI isolate. Use native secure key storage for device unlock.
- **API**. TypeScript Cloudflare Worker. API responsibilities are identity, authorization, encrypted records, quotas, and object lifecycle.
- **Database**. Turso Cloud with versioned SQL migrations and the supported SDK for the selected Turso database engine. Keep the Turso credentials in Worker secrets.
- **Attachments**. Private Cloudflare R2 Standard bucket accessed through a Worker binding. Stream ciphertext through authenticated Worker routes. Keep public bucket access and public development URLs disabled. Use random object keys, generic binary content types, and no plaintext custom metadata.
- **Accounts**. Invite-only sign-up and passkey sign-in. Create an independent vault per account. A family invite allows account registration. Document sharing, shared vaults, and administrator-assisted decryption are outside v1.
- **Scope**. Support manual details and PDFs, JPEGs, and PNGs. Include local preview and explicit export. Exclude document version history, OCR, scan editing, auto-compression, application packets, a browser vault, Cloudinary, and a custom Rust core.

## 2. Security boundary and key model

The installed client is the trusted endpoint. Encrypt content before it reaches the API. Decrypt and render on the device. The Worker, Turso, R2, operators, and other accounts receive ciphertext and the operational data needed to run the service. Sensitive content includes document titles, categories, tags, custom field names and values, dates entered by the user, notes, attachment labels, original filenames and MIME types, and preview images. Generate no remote thumbnails. Protect local search data and keep it out of telemetry. Operational data includes account and credential IDs, ownership and record relationships, revisions, object sizes, and request timing. Explain observable metadata, the risk of offline guessing against a stolen password-wrapped key, and the limits of protection on a compromised device or after export in the threat model.

### Key hierarchy

1. Generate a CSPRNG 256-bit vault key on-device, once per account. Generate a random 256-bit document key per document and a random 256-bit attachment key per file. Use separate keys for separate files, including files uploaded as alternate copies.
2. Derive a 256-bit password wrapping key locally using libsodium Argon2id v1.3, with an independent random salt per password envelope. Use libsodium's interactive cost as the starting baseline, benchmark on a representative low-end Android device, and record exact pinned parameters. Encode the password as UTF-8 with no trimming, case folding, or silent truncation. Store and validate version, salt, and bounded KDF parameters before deriving. Fail visibly on resource errors. Never transmit the password or a password verifier to the API.
3. Wrap the vault key under the password wrapping key using authenticated encryption. Separately wrap the same vault key under a random 256-bit recovery secret generated on-device, using a different envelope context. Use a versioned, human-transcribable recovery key encoding with a typo check. Display the secret to the user during setup and persist only the encrypted envelope in Turso. The checksum is for input validation.
4. Wrap each document key under the vault key and encrypt document metadata with the document key. Encrypt attachment metadata and wrap each attachment key under its document key. Use XChaCha20-Poly1305 AEAD for records and key envelopes, independent fresh nonces, and canonical additional authenticated data that binds the envelope purpose, protocol version, and relevant stable vault, document, and attachment IDs. Authenticate password KDF settings and password-envelope revision as part of that envelope's context. Specify the exact serialization in the crypto format document and test it with fixtures.
5. Encrypt attachments with libsodium's XChaCha20-Poly1305 secretstream. Use a versioned binary container, bounded framing, authenticated file identity, and an authenticated final tag. Reject failed authentication, missing final tags, truncation, malformed lengths, and trailing data. Treat ciphertext bytes as immutable per attachment. Before handing a file to a renderer or share target, verify the entire stream. If a protected temporary file is needed, finalize it only after verification and clean it up on failure.
6. Keep readable keys in memory only while needed. Use secure native buffers where supported and minimize Dart copies and lifetime. Use Android Keystore-backed storage with biometric/user authentication for optional device unlock and Keychain access controls when porting to iOS. Keep cached key material device-bound and out of backups. Treat passkey authentication and local biometric unlock as different operations. Clear readable state and previews when locking or signing out. Document platform limits instead of promising guaranteed memory erasure.

## 3. Identity, signup, and recovery

- Provide an operator-only command for generating a short-lived, single-use random invitation, with no permanent operator credential shipped to the app. Store the token hash. An invitation authorizes one registration and grants no access to anyone's files. Handle cancellation and interrupted enrollment without consuming a usable invite too early or creating an empty duplicate account.
- Use the platform passkey APIs, backed by a maintained WebAuthn server library verified on Workers. Use discoverable credentials, user verification, a fixed RP ID and explicit allowed origins, and short-lived, operation-bound, single-use challenges. Validate credential ownership, user handle, and signature. Configure Android Credential Manager, HTTPS Digital Asset Links, and the corresponding APK signing origins for each authorized build. Document the iOS associated domain and app entitlement setup for the iOS port. Separate development and production credential domains and signing configuration.
- Register a passkey, then initialize the vault on the device and upload the two encrypted vault key envelopes. Require the user to confirm they saved their recovery key before completing setup. Reopening incomplete setup must resume safely. If a vault already exists, never silently create replacement keys.
- On subsequent devices, sign in with a passkey, fetch the existing password envelope, and ask for the vault password. A valid passkey session grants ciphertext access. Unlocking decrypts the vault locally.
- Provide a passkey management screen for adding a backup credential and removing a credential. Require fresh passkey verification for sensitive account changes. Prevent removing the last usable registered credential. Use revocable sessions with opaque high-entropy bearer tokens, secure device storage, expiry, hashed token storage, and explicit sign-out. Rate-limit auth and invite endpoints. Never log bearer tokens, challenge responses, invite secrets, or request bodies.
- Recovery requires account sign-in plus the recovery key, or an authenticated session on a device that already has the unlocked vault key. Use the recovered key to set a new vault password. A recovery key alone does not sign in to the account. Explain loss scenarios and backup passkeys on the setup and recovery screens. Support no server-side vault password reset or decryption.

### Change vault password

1. Require a valid session, fresh passkey verification, and local unlock with the current password in the ordinary change flow. Use the recovery or already-unlocked-device flow if the current password is forgotten.
2. Fetch the latest password envelope and revision. Derive a new wrapping key with a fresh salt, encrypt the same vault key, then locally verify the candidate envelope before submitting it.
3. Send only the new password envelope, its KDF settings, and the expected revision. Atomically replace the password envelope using compare-and-swap in Turso. Keep recovery and password envelopes distinct. Do not rotate the underlying vault key. Do not list or modify documents or attachment rows, enqueue migration work, or make any R2 call.
4. If another device wins the update, reload the current envelope and explain the conflict. If the request outcome is uncertain, fetch the envelope and compare it with the submitted candidate before reporting success or asking the user to retry. Only announce success after confirmation.
5. The new password must work on a clean device. The old password must fail against the latest envelope. Previously unlocked devices or anyone retaining the old envelope and old password can still possess the vault key. Explain this in Settings. Treat compromise-driven rotation as separate from routine password change and outside v1.

## 4. Persistence, API, and reliability

Use Turso tables for accounts, invites, passkey credentials and challenges, sessions, vault key envelopes, documents, attachments, and durable pending storage work. Use foreign keys, ownership predicates, uniqueness constraints, transactional revision checks, and bounded pagination. Credentials, challenges, and sessions belong to the account layer. Document rows contain opaque IDs, encrypted details and wrapped key, and operational revisions. Attachment rows contain opaque ownership and parent IDs, encrypted metadata and wrapped key, random object ID, expected ciphertext size, and lifecycle state. Store display ordering in encrypted document content using opaque attachment IDs. Render newly committed, unranked attachments after ordered items using a stable fallback. Rename changes only encrypted metadata. Reorder changes only encrypted ordering.

Document and version the API under `/v1`. Include endpoints for invite registration, passkey authentication and management, sign-out, vault-envelope read/init/replace, document list/read/create/update/delete, and attachment reserve/upload/commit/status/download/update/delete. Publish request and response schemas, stable error codes, limits, and retry behavior. Enforce ownership against the session independently of client parameters on every route. Reject parent mismatches and prevent anonymous object access. Use TLS and no-store responses. Use a consistent not-found response for missing and foreign private records.

### Attachment transfer

- Start with a 25 MiB plaintext limit per file and configurable account and deployment-wide ciphertext quotas. Include framing overhead and pending reservations in quota checks. Document these v1 defaults and make storage limits easy to configure. Enforce lengths and limits on the Worker as well as the app.
- Stage ciphertext locally in app-private storage to obtain a known ciphertext length. Reserve an attachment ID and random object key against an existing owned document, keyed by an idempotency token. Set a bounded reservation expiry. Stream the known-length body through the Worker to R2 using its binding and a create-only conditional write. Never allow overwrites of committed bytes. Use a fixed-length stream or equivalent bounded validation if a wrapper strips the known length.
- Commit the attachment metadata only after the object exists and the expected ciphertext size matches. Make commit retries idempotent. If a response is lost, check reservation or commit status and reuse the same staged ciphertext. Persist retry information without persisting readable source files or keys.
- For deletion, hide the record through a Turso transaction with durable cleanup work. Use scheduled reconciliation for abandoned reservations, orphaned writes, and interrupted deletes. Handle upload/delete races explicitly so a late PUT cannot publish and any resulting bytes are removed. Use never-reused object keys and make cleanup idempotent. Never let cleanup remove an active committed object.
- Download only a committed attachment after checking ownership and parent state. Stream generic binary ciphertext. Local preview and export require successful authentication of the entire file, followed by local type validation. Key or metadata errors must stop the operation cleanly.
- For v1, require connectivity for sign-in, sync, saves, and cloud file transfers. Keep already loaded unlocked metadata usable during short network interruptions. Preserve edits while a retry is possible. Use optimistic revisions for document updates, surface conflicts, and avoid silently overwriting another device's changes. Full offline editing and background merge are outside v1.

## 5. Cupertino design and user flows

Follow the mockup's light appearance, spacing, hierarchy, and component placement. Keep a soft system grouped background, white inset lists, thin separators, blue interactive elements, pastel icon tiles, and large bold navigation titles. Use Cupertino navigation, system search, tab bar, and sheets. Avoid Material-styled screen chrome. Use 16 pt page margins as a starting point, minimum 44 × 44 point tap targets, and compact attachment rows with a readable secondary line. Support safe areas, keyboard insets, Dynamic Type or equivalent text scaling, VoiceOver and TalkBack labels, high contrast, and reduced motion. Long labels and large text can wrap, and all screens must scroll where needed. Use the light mockup for visual acceptance and system-derived colors for legible dark mode.

### Onboarding, sign-in, and lock

- Start with **Create account with invite** and **Sign in with passkey**. The invite can be entered without exposing it in logs or analytics.
- Creation proceeds through passkey registration, choosing and confirming a strong vault passphrase, saving a recovery key, and opening an empty Vault. Pressure-free prompts should distinguish the optional backup passkey from the recovery key. Show clear, actionable errors for canceled or unavailable passkey providers and interrupted onboarding.
- Returning users see the passkey step when signed out, then a separate **Unlock Vault** screen. On a trusted device, offer biometric unlock after explicit opt-in. Offer a password fallback and a visible **Use recovery key** entry point when relevant. Lock from the Vault button, on sign-out, and when backgrounded by default. Obscure sensitive content in app switcher snapshots. Recheck lock state when returning from platform pickers and share sheets.

### Vault list

- Match the mockup's top lock and add buttons, **Vault** title, search field, filter chips, color-coded document icons, attachment counts, and **Vault** and **Settings** tabs. Start with **All**, **Identity**, and **Forms** chips. Render additional category choices only when useful.
- Search locally over unlocked titles, categories, tags, and attachment labels. Keep queries out of requests and logs. Masked field values are excluded by default.
- Include empty vault, loading, no results, and retry states. Tapping a row opens Details. The plus button starts **New Document**.

### New Document, Details, and Edit

- Provide a Blank option and optional Aadhaar Card, PAN Card, Application Form, and Scanned Signature templates that prefill editable field labels. Let users add, edit, remove, and reorder their own fields. Support text, dates, and masked text. Store identifier fields as strings to preserve leading zeros.
- Match the mockup's back link, **Edit** action, document icon and name, grouped **Details** and **Attachments** sections on a single screen. Mask Aadhaar and other designated fields by default. Reveal on explicit tap and hide again on navigation, lock, or backgrounding. Avoid exposing masked values in accessibility labels. Confirm destructive deletion.
- Show an accessible empty Attachments state with **Add**. With files present, show icon, user label, format, and original size. Preserve the user's chosen list order. Reordering and renaming operate independently of the source bytes.

### Add Attachment, preview, and export

- **Add** opens the system picker or an Add Attachment sheet that leads to it. After selection, show the mockup's half-height sheet with **Cancel**, **Add**, file summary, **Change**, and **Label**. The filename can supply an editable initial label. Tapping Add explicitly starts encryption and upload.
- Preserve the selected file and label when a recoverable error occurs if access is still available. Distinguish encrypting, uploading, and finishing. Show success only after commit. Support cancel and retry, including after a lost server response. If the selection can no longer be read, explain how to reselect it.
- Tapping an attachment opens an in-app local PDF or image preview with a back action and an overflow menu for Rename, Export, and Remove. Export requires explicit confirmation that the destination receives a readable copy. Use platform share APIs with temporary app-private files and scoped access. Validate file type by content on-device, handle unsupported or password-protected previews gracefully, and never send file data for remote conversion. Clean preview and export files on dismissal where safe, at lock or expiration, and on next launch after a crash.

### Settings

Include **Change Vault Password**, recovery guidance, **Manage Passkeys**, **Biometric Unlock**, and **Sign Out**. Confirm password success only after the server verifies the update. Explain backup passkeys, recovery limitations, and the difference between the two credentials in plain language.

## 6. Project layout, delivery, and verification

Use a monorepo with `apps/mobile`, `services/api`, and `docs`. Keep the vault crypto, platform credential/secure-storage adapters, repository layer, and screens independently testable. Pin Flutter, dependencies, and Worker tooling. Supply environment examples with placeholders, local and staging instructions, migrated schemas, API and crypto format specifications, a threat model, and a recovery runbook. Document how to generate an invite and set up the passkey domain and signing fingerprints. Include an R2 Standard activation note covering subscription checkout, a supported payment method, and usage-based overages. Use a local Worker and R2 emulator for development and smoke-test staging with dummy files. Provision live services or deploy only when authorized. Never add a release fallback that bypasses authentication or uses plaintext storage.

Implement in this order:

1. Scaffold Flutter and Worker. Build the three mockup screens with synthetic data and verify small-screen and large-text layouts.
2. Implement the versioned crypto formats and tests; wire invite signup, passkeys, unlock, recovery, and password changes.
3. Build document CRUD and the private R2 attachment lifecycle; connect manual uploads, preview, export, and sync.
4. Exercise failure paths, accessibility, platform behavior, and staging with synthetic files. Add CI for Flutter analysis and tests, Android build, and TypeScript type checks and integration tests. Distinguish automated, emulator, and real-device checks when reporting results.

### Acceptance tests

- Two invited accounts register, sign in, and see separate vaults. A used or expired invite fails. A session for one account cannot access another account's documents, wrapped keys, or object bytes, even with guessed or copied IDs. Replayed challenges and mismatched origins are rejected.
- The mockup flow works end to end with manual Aadhaar details and four independently uploaded attachments. Add, cancel, rename, reorder, remove, search, reveal, lock, preview, and export behave as specified. Compare screenshot states against the reference on a phone-sized viewport.
- Inspect dummy traffic, Turso rows, and R2 objects. Sensitive details, filenames, and document bytes appear only inside ciphertext. The R2 bucket is private. Logs and crash outputs contain no secrets or readable vault content.
- Verify crypto fixtures and tamper cases for changed metadata, swapped record IDs, wrong keys, malformed framing, oversized KDF parameters, truncated streams, and trailing bytes. A failed verification never reaches a preview or export.
- Interrupt a transfer at reserve, upload, and commit. Retry without duplicate rows or bytes. Simulate delete/upload and password-change races, quota exhaustion, stale versions, and missing object recovery. Verify durable cleanup and meaningful UI feedback.
- Upload fixtures, record the SHA-256 of their R2 ciphertext, and change the vault password. Assert **zero R2 operations during the change**, unchanged attachment/document records, and identical ciphertext afterward. On a fresh installation, sign in and unlock with the new password, then open every file. The old password fails against the updated envelope. Recovery should also set a new password without touching R2.
- Validate the release signing/passkey association on a real Android device, including a second-device or clean-install sign-in. If production credentials, R2 checkout, or a real device are unavailable, identify the exact pending check and label it unverified. Before real identity documents are stored, obtain an independent review of the crypto protocol, passkey integration, app storage, and operational setup.

### Implementation references

- [Flutter Cupertino design](https://docs.flutter.dev/ui/design/cupertino)
- [Dart sodium bindings](https://pub.dev/packages/sodium)
- [Libsodium password derivation](https://doc.libsodium.org/password_hashing/default_phf)
- [Libsodium authenticated file encryption](https://doc.libsodium.org/secret-key_cryptography/secretstream)
- [Android native passkey architecture](https://developer.android.com/identity/passkeys/architecture)
- [Apple passkey integration](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys)
- [Cloudflare Workers integration with Turso](https://developers.cloudflare.com/workers/databases/third-party-integrations/turso/)
- [Cloudflare R2 Workers API](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/)
- [Cloudflare R2 setup and subscription](https://developers.cloudflare.com/r2/get-started/)
