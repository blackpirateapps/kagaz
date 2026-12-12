# Local setup and deployment

## Toolchain

Use Flutter **3.50.3** with Dart **3.14.3** from the Flutter stable archive, Java 21 for the Android build, Android SDK Platform 36, and Android NDK **28.2.13676358**. The app targets Android API 36 and runs on Android 9 and newer. Android passkey availability also depends on the credential provider and OS. Node 22 and npm run the Worker tools. The app and Worker lockfiles pin dependencies.

## Run the Worker and the private R2 emulator

The database is **Turso Cloud using the libSQL engine**. Use the libSQL SDK rather than the separate SDK for Turso's newer database engine. For local development install the libSQL server (sqld) 0.24.32 or use the matching OCI image. Run sqld on loopback with an isolated database.

```sh
sqld --http-listen-addr 127.0.0.1:8080 --db-path .local-kagaz-db
```

From `services/api`, install the pinned packages, migrate the database, and make a short-lived invite. The invite command prints the raw invite once. Send it privately to its recipient.

```sh
npm ci
export TURSO_URL=http://127.0.0.1:8080
npm run migrate
npm run invite -- 30
cp .dev.vars.example .dev.vars
npm run dev -- --ip 127.0.0.1
```

The default Worker uses an emulated R2 binding in Wrangler. Do not add remote bindings to this configuration. Populate the RP and asset association placeholders before testing passkeys. The local health endpoint is `http://127.0.0.1:8787/v1/health`. The release client uses HTTPS exclusively. To test a native passkey against a local backend, use an explicitly authorized, separately signed development domain with TLS and Android App Links. Keep Wrangler loopback-bound and use a trusted TLS ingress for that domain. A loopback IP alone cannot act as the Android passkey RP.

## Create the first account

Apply the database migrations, including `0002_account_passwords.sql`, and run `npm run invite -- 30` against that database with the operator connection. The first account follows the same invitation flow as later accounts and has no operator permissions. On the app sign-in screen choose **Create account with invite**, supply the code, then enter a username and account password. The app walks through creating a separate vault passphrase and saving a recovery key. Passkey registration remains available from signup.

## Android app and passkeys

Install the signed APK for your emulator or device architecture from the GitHub Actions workflow below. Use the vault domain you configured as the workflow's `KAGAZ_API_ORIGIN` repository secret or variable.

Configure the Worker `RP_ID` to the exact HTTPS host, and add each authorized APK signing certificate to Digital Asset Links. Install the APK signed by one of those certificates. For a Play-distributed app use the app-signing certificate from Play, which can differ from the upload key. The Android package is `app.blackpirate.kagaz`.

1. Get the APK's certificate fingerprint using `apksigner verify --print-certs path/to/app.apk`, or use the Android Gradle `signingReport` task before building.
2. Include the colon-separated SHA-256 fingerprint in `ANDROID_ASSET_LINKS` as in the environment example. The Worker serves the JSON at `/.well-known/assetlinks.json`. Check the endpoint over HTTPS from a device.
3. For the allowlist, Base64url-encode the same 32 raw SHA-256 bytes and strip padding. Add the result as `android:apk-key-hash:<value>` in the JSON array `ALLOWED_ORIGINS`.
4. Verify passkey creation and sign-in on a device signed with the intended certificate. Install a fresh copy or use a second device with access to that passkey and verify both passkey sign-in and local passphrase unlock.

### Signed APKs in GitHub Actions

For a first release, create a signing keystore and keep it outside the repository. Use the existing release keystore when publishing app updates.

```sh
keytool -genkeypair -keystore kagaz-release.jks -storetype JKS \
  -alias kagaz -keyalg RSA -keysize 3072 -validity 10000
```

Add these repository secrets under **Settings → Secrets and variables → Actions → Secrets**.

| Secret | Value |
| --- | --- |
| `KAGAZ_KEYSTORE_BASE64` | Base64 encoding of the release Java keystore file. For a single line, use `openssl base64 -A -in kagaz-release.jks` and paste the result directly into GitHub. |
| `KAGAZ_KEYSTORE_PASSWORD` | Password for the release keystore |
| `KAGAZ_KEY_ALIAS` | Alias of the release signing key inside the keystore |
| `KAGAZ_KEY_PASSWORD` | Password for that signing key |

Set `KAGAZ_API_ORIGIN` as a repository secret or variable with the HTTPS vault origin, for example `https://vault.example.com`. Use just the origin. The app contains this value, so it is public configuration.

The **Build signed Android APKs** workflow runs on pushes to `main`. To run it manually, use **Actions → Build signed Android APKs → Run workflow** on a trusted branch. Each run builds signed release APKs and checks their signatures. Download the resulting `kagaz-arm64-v8a` artifact for most modern Android devices, `kagaz-armeabi-v7a` for 32-bit ARM devices, or `kagaz-x86_64` for x86-64 emulators and devices. Keep the same release signing key for app updates and authorize its certificate on the intended passkey domain. Keep the original keystore and a secure backup outside version control.

## iOS port

Use Xcode with Apple developer signing and a device. Set the bundle ID and Team ID. Enable the Associated Domains capability in Runner, add `webcredentials:<your RP domain>` to the entitlement for the signed target, and set `IOS_ASSOCIATED_APP_IDS` to a JSON array containing `TEAMID.bundle.id`. The Worker serves `/.well-known/apple-app-site-association`. Add the exact `https://<RP_ID>` origin for Apple credentials. Use a distinct development iOS bundle ID and association if testing across environments. Build with the matching `KAGAZ_API_ORIGIN`. Verify credential registration, Keychain device-only access, biometric enrollment changes, picking from Files, iPad share sheet positioning, and app-switcher privacy on device.

## Staging or production

Provision or deploy only when authorized. Repeat setup in staging with synthetic fixtures first.

1. Create a Turso Cloud database provisioned on libSQL. Use separate operator credentials for the migration and invite commands. Provide the application Turso database credentials as Worker secrets `TURSO_URL` and `TURSO_TOKEN`. Set RP and association configuration explicitly per environment.
2. Enable R2 Standard on the target Cloudflare account. Activation can require subscription checkout and a supported payment method. Review the current included usage and usage-based overages before approving the subscription. Create a private R2 Standard bucket per environment. Leave the R2 development URL and public bucket access disabled. [R2 setup](https://developers.cloudflare.com/r2/get-started/)
3. Update the relevant `bucket_name` and connect a custom Worker domain for that environment. Keep `workers_dev` and preview URLs disabled. Use the dashboard or an environment-specific custom domain route declaration. Keep the Worker route limited to the dedicated vault host. The mobile app resolves only the configured HTTPS origin and refuses redirects.
4. With the authorized database URL and token exported in the operator shell, run `npm run migrate`. Confirm migration checksums. After configuring the Worker secrets and bucket binding, deploy with `npx wrangler deploy --env staging` first. The production command uses `--env production` when separately approved.
5. Confirm the scheduled reconciler fires every five minutes. Test creation, a lost upload response and retry, deleting an attachment, and a passphrase change with synthetic records. Confirm bucket identity and private access in the account dashboard. Follow the [verification guide](verification.md) before opening the service to users.

Username and password authentication uses native scrypt on the Worker. It can exceed the Free plan CPU budget. Verify the authentication routes on staging with the intended Worker plan before making them available.

The plaintext file limit is 25 MiB. `ACCOUNT_QUOTA_BYTES` defaults to 1 GiB and `DEPLOYMENT_QUOTA_BYTES` defaults to 10 GiB. Both count committed ciphertext and pending reservations. Database state changes determine visibility immediately. Cleanup is eventually consistent and can take longer during storage outages.

## Automatic folder import

Install an updated signed APK and open **Settings → Auto Import** after unlocking. Add eligible folders using Android’s system folder picker. Grant read access and choose whether to include files already there. Android 11 and later restrict storage roots and the top-level Downloads folder. Use a subfolder such as `Download/Kagaz`. Use a local provider that reports a file size and supports persistent background reads. Kagaz accepts nonempty PDF, JPEG and PNG files up to 25 MiB. Photos whose header extends beyond the first 64 KiB may appear without dimensions.

**Automatic uploads** is off by default. When enabled, WorkManager requests 15-, 30-, or 60-minute scans and a scan when the app opens. **Sync Now** requests a one-time scan of active watched folders even while automatic uploads are off. Either mode can provision the device upload credential. Scans can discover files offline. With the default Wi-Fi setting, uploads wait for unmetered Wi-Fi. Android may defer scans for battery, connectivity or Doze, including after a reboot. Force-stop suspends WorkManager until the user opens the app again. [Android persistent work](https://developer.android.com/develop/background-work/background-tasks/persistent), [Android Storage Access Framework](https://developer.android.com/training/data-storage/shared/documents-files)

The app stores folder grants and a persistent SQLite queue per installation and active account. It records an enrollment baseline using provider identity and version metadata, buffers candidates for at least 30 seconds, checks the provider before and after streaming, and validates the type and exact stream length. Provider timestamps can be inaccurate. A change is discovered when a provider reports a different identity, size or modification time. HMAC-protected content history deduplicates identical bytes on this device, including renamed files and overlapping folders. Cross-device imports can each appear in the account Inbox. Use **Import skipped files** below Sync Now or **Import previously excluded files** in the folder menu to confirm a one-time upload of files excluded at enrollment. The folder menu also allows previously uploaded files from that folder to be uploaded again.

Pausing or removing a folder stops further processing. Master pause cancels scheduled work and interrupts a running scan or upload at its next cancellation check. A commit the server already received can still finish. Staged ciphertext is retained for retries. Removal clears that folder’s pending work and releases the URI grant. Sign-out revokes the issuing session, cancels local work and clears the device credential, queue, stage files, and tracked folders. Original files remain in their source folders. Optional notifications report a file count only and opening them uses the regular vault gate. iOS devices can read and organize the account Inbox.

For a staging rollout, use the staging operator connection to run `npm run migrate` from `services/api`, which applies `0003_auto_import.sql`. Verify the operator output and run the same command again to confirm it is safe to repeat. Deploy with `npx wrangler deploy --env staging -c .wrangler/kagaz-staging.toml` using the authorized environment configuration, then install the signed workflow artifact and run the [Auto Import verification checklist](verification.md#auto-import). Keep the existing private R2 bucket and five-minute reconciler. Ensure the Worker is deployed before exercising the feature in the updated app. Older apps can keep using manual attachments. Opening an attachment organized from the Inbox requires an updated app.
