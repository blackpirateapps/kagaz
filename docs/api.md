# Kagaz HTTP API v1

All paths below start at `/v1`. Send JSON bodies using `Content-Type: application/json` except for the raw ciphertext upload route. Signed-in routes require `Authorization: Bearer <token>`. Tokens are opaque, revocable, valid for 30 days, and stored by SHA-256 hash. Challenges expire after five minutes and are consumed when submitted for verification. Sensitive proofs expire after three minutes, are single-use, and are bound to the session and requested operation. The Worker rate-limits auth by network and account and limits attempts per invitation. Private responses carry `Cache-Control: no-store`. Asset association files are public at the two `/.well-known` paths.

## Account and key envelopes

| Method and path | Request | Response |
| --- | --- | --- |
| POST `/auth/password/register` | `{invite, username, password}` | `{account, token}` |
| POST `/auth/password/signin` | `{username, password}` | `{account, token}` |
| POST `/auth/reauth/password` | `{scope, password}` | `{proof}` |
| POST `/auth/register/start` | `{invite}` | `{requestId, options}` |
| POST `/auth/register/finish` | `{requestId, credential}` | `{account, token}` |
| POST `/auth/signin/start` | `{}` | `{requestId, options}` |
| POST `/auth/signin/finish` | `{requestId, credential}` | `{account, token}` |
| POST `/auth/reauth/start` | `{scope}` | `{requestId, options}` |
| POST `/auth/reauth/finish` | `{scope, requestId, credential}` | `{proof}` |
| GET `/auth/credentials` | | `{items: [{id, createdAt}]}` |
| POST `/auth/credentials/add/start` | `{proof}` | `{requestId, options}` |
| POST `/auth/credentials/add/finish` | `{requestId, credential}` | `{id}` |
| POST `/auth/credentials/remove` | `{id, proof}` | `{removed: true}` |
| POST `/auth/signout` | `{}` | `{signedOut: true}` |
| GET `/vault` | | `{account, initialized, password?, recovery?, revision?}` |
| POST `/vault/initialize` | `{password, recovery}` | `{password, recovery, revision}` |
| PUT `/vault/password` | `{expectedRevision, password, proof}` | `{password, recovery, revision}` |

Register and sign-in routes are public. Username and password registration requires a valid invitation and consumes it in the transaction that creates the account. Usernames use 3–32 characters, begin with a letter or digit, and allow ASCII letters, digits, periods, underscores, and hyphens. Usernames are case-insensitive. Account passwords use at least 15 characters and at most 1,024 UTF-8 bytes. The Worker stores an independently salted versioned scrypt verifier. Account password inputs are separate from the vault passphrase. If the account has an account password and no enrolled passkey, `/auth/reauth/start` returns `{method: "password"}`. Password reauthentication proofs can only be consumed while the account still has no registered passkey. The credential objects use standard WebAuthn JSON. Passkey options require a discoverable credential and user verification, and assertions must include the account user handle issued during registration. Scopes are `password`, `add-passkey`, and `remove-passkey`. Times are Unix seconds. A password envelope is `{version, revision, salt, ops, mem, wrapped}`; the recovery envelope is an independent encoded ciphertext. See the [encryption format](crypto-format.md).

Retry initializing with exactly the same envelopes if the original response was lost. If another initialization already won, fetch and use the existing envelopes. A password update increments the revision exactly once in the envelopes table. If the response is lost, fetch the stored envelope and compare every field with the submitted candidate.

## Records

The document list and attachment list accept `limit` (1–50) and opaque `after` values, returning `{items, next}` with a nullable continuation. Rows are ordered by IDs. The app decrypts the document-defined ordering and appends unranked attachments in ID order. A document row is `{id, wrappedKey, details, revision}`. An attachment row is `{id, state, bytes, metadata, wrappedKey, revision}`. Opaque IDs and encoded ciphertext use unpadded Base64url.

| Method and path | Request or behavior |
| --- | --- |
| GET `/documents` | List document rows |
| POST `/documents` | `{id, wrappedKey, details}` |
| GET `/documents/{id}` | Read document row |
| PATCH `/documents/{id}` | `{details, expectedRevision}` |
| DELETE `/documents/{id}` | `{expectedRevision}`; hide document and child attachments and queue deletion |
| GET `/documents/{id}/attachments` | List committed attachment rows |
| POST `/documents/{id}/attachments` | Reserve using `{id, idempotency, bytes, metadata, wrappedKey}` |
| GET `/documents/{id}/attachments/{file}` | Read attachment/reservation row and operational boolean `uploaded` |
| PUT `/documents/{id}/attachments/{file}/upload` | Known-length encoded ciphertext with generic binary content type |
| POST `/documents/{id}/attachments/{file}/commit` | Commit an existing object with matching size |
| GET `/documents/{id}/attachments/{file}/download` | Stream the committed ciphertext using generic binary type |
| PATCH `/documents/{id}/attachments/{file}` | `{metadata, expectedRevision}` |
| DELETE `/documents/{id}/attachments/{file}` | Hide and queue deletion |

Create and update return their row. Upload returns `{uploaded: true}`; deletes return `{deleted: true}`. The maximum JSON body is 256 KiB, the maximum plaintext file is 25 MiB, and the ciphertext maximum is 26,222,849 bytes. Reservations last one hour. Never reuse an attachment ID for a new file. Retry with the same reserve payload and staged bytes. Check status before upload, and retry commit after an uncertain response. Re-encrypt under a new ID and key only if the old reservation expired or was cancelled. Missing and foreign private resources both return `not_found`. The API validates ownership independently from client-supplied IDs.

## Errors

All errors use `{error: {code}}`.

| Status | Stable codes |
| --- | --- |
| 400 | `https_required`, `invalid_body`, `invalid_length`, `challenge_invalid`, `passkey_verification_failed`, `username_invalid`, `account_password_invalid` |
| 401 | `session_required`, `account_credentials_invalid` |
| 403 | `invite_invalid`, `fresh_passkey_required` |
| 404 | `not_found` |
| 409 | `revision_conflict`, `already_initialized`, `vault_not_initialized`, `reservation_conflict`, `quota_exceeded`, `attachment_committed`, `object_missing`, `object_size_mismatch`, `last_passkey`, `passkey_limit`, `passkey_limit_or_duplicate`, `username_unavailable` |
| 410 | `reservation_expired` |
| 413 | `body_too_large` |
| 429 | `rate_limited` |
| 503 | `passkey_configuration`, `upload_interrupted`, `service_unavailable` |
