# Vault recovery

1. Sign in with the account password or an enrolled passkey. If a passkey is unavailable, use a backup passkey or the same credential through its trusted provider on another device.
2. On Unlock Vault choose **Use recovery key**. Enter the saved `KG1-` recovery key and a new vault passphrase. Complete the fresh verification prompt. Kagaz uses an enrolled passkey when available and the account password for password-only accounts. After the update is confirmed, use the new passphrase to unlock.
3. If a device is already unlocked, open Settings → Change Vault Password and choose **Forgot passphrase? Use this unlocked device**. Fresh account verification is still required.
4. If the update timed out, reconnect and retry. Kagaz compares the latest server envelope to the candidate before reporting success. If another device won the update, use the resulting passphrase or repeat recovery against the latest revision.
5. Add a backup passkey while signed in. Keep the recovery key offline in a separate safe location. A recovery key can unlock a vault after authentication but cannot sign in to an account.

Account access requires an enrolled passkey or the account password. Without a passphrase, recovery key, or already unlocked device, the vault key is unavailable. An operator can issue a separate enrollment invitation and cannot recover readable files or restore a forgotten vault password.

For a suspected compromise, preserve the necessary data securely and seek an independent review. Changing the passphrase replaces the latest envelope. A device or adversary that already has the vault key, or has both an older envelope and its passphrase, can retain access.
