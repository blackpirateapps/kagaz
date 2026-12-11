# Encryption format 1

Kagaz uses native libsodium. Every vault, document, attachment, and recovery key contains 32 random bytes. The app obtains random bytes from libsodium's CSPRNG. Cycles in the hierarchy are forbidden.

## Envelopes and encrypted records

Encode binary values with the RFC 4648 URL-safe alphabet, no padding. A ciphertext is the concatenation of a fresh 24-byte nonce and libsodium XChaCha20-Poly1305-IETF authenticated ciphertext (including its 16-byte tag). Wrapped keys decrypt to exactly 32 bytes. Metadata decrypts to UTF-8 JSON.

Additional authenticated data is the UTF-8 encoding of the following compact JSON array, with no whitespace. The integers are base 10. IDs are Base64url and the absent IDs are JSON nulls.

```text
["kagaz",1,purpose,vaultId,documentIdOrNull,attachmentIdOrNull,...parameters]
```

The vault ID is the stable account ID. Use the following purposes:

| Purpose | Key | Bound IDs | Plaintext or additional parameters |
| --- | --- | --- | --- |
| `password-key` | Argon2id wrapping key | Vault | Vault key. Parameters are revision, Base64url salt, ops, memory in bytes, in that order. |
| `recovery-key` | Recovery secret | Vault | Vault key |
| `document-key` | Vault key | Vault, document | Document key |
| `document-details` | Document key | Vault, document | Title, category, style, optional `icon` override, fields, tags, notes, ordered attachment IDs |
| `attachment-key` | Document key | Vault, document, attachment | Attachment key |
| `attachment-metadata` | Document key | Vault, document, attachment | Label, original name, MIME type, plaintext byte length, optional integer `width` and `height` in pixels for JPEG and PNG |
| `attachment-file` | Attachment key | Vault, document, attachment | Secretstream AAD for every frame |

The password envelope is a JSON object containing `version: 1`, `revision`, `salt`, `ops`, `mem`, and `wrapped`. Argon2id v1.3 uses a new 16-byte salt, **2 operations and 67,108,864 bytes** by default, with output length 32. The reader enforces version, positive 31-bit revision, exact salt and envelope lengths, ops 2–4, and memory 64–128 MiB before derivation. The passphrase is encoded as UTF-8 as entered. The KDF runs in a Dart isolate. The interactive parameters are pinned as a baseline. Performance on a representative low-end Android device remains to be measured.

The recovery display encodes 32 random bytes followed by the first three bytes of BLAKE2b-256 over the ASCII string `kagaz-recovery-v1` followed by those 32 bytes. Render uppercase hexadecimal in five-character groups, joined by hyphens, with prefix `KG1-`. Input ignores ASCII hyphens, whitespace, and letter case. The checksum catches transcription mistakes.

## Secretstream file container

Use libsodium's XChaCha20-Poly1305 secretstream over fixed maximum plaintext chunks of 65,536 bytes:

1. Four bytes `4b 47 5a 01` (magic and version).
2. The 24-byte libsodium secretstream header.
3. For each data message, a four-byte unsigned big-endian ciphertext length and the ciphertext bytes. The tag must be MESSAGE. Each message includes the `attachment-file` AAD. The ciphertext length is plaintext length plus 17 bytes.
4. Exactly one empty FINAL message with the same AAD and a length of 17, encoded with its own four-byte length prefix. Reject trailing bytes and any other tags.

The authenticated attachment metadata supplies the expected plaintext length. The frame sequence follows that length exactly. Expect a full 64 KiB message for each complete chunk and one shorter data message when needed before the FINAL message. Empty files are rejected. Keep decrypted output app-private and incomplete until all frames, finalization, exact length, EOF, and local type validation succeed. Then rename the verified file before opening it in a local renderer or sharing it.

The fixed record fixture in `apps/mobile/test/crypto_test.dart` uses an independent libsodium known answer with a public test key and nonce. Production creation always uses fresh random keys and nonces.
