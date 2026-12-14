# Kagaz

Kagaz is a Flutter document vault with invite-only accounts with username and password or passkey sign-in. Keep manually entered details together with independently encrypted PDF, JPEG, and PNG attachments. Set appearance to System, Light, or Dark in Settings.

| Directory | Contents |
| --- | --- |
| [apps/mobile](apps/mobile) | Flutter client for Android, iOS, and Linux, with adaptive Cupertino screens and libsodium vault code |
| [services/api](services/api) | Versioned Cloudflare Worker API, libSQL migrations, invite command, and R2 lifecycle |
| [docs](docs) | Setup, API and encryption formats, threat model, and recovery procedures |

Start with the [local setup and deployment guide](docs/setup.md). The [verification guide](docs/verification.md) distinguishes automated checks, Android installation, and live-service checks. Use synthetic data until the [threat model and production review](docs/threat-model.md) have been checked independently.

## Linux desktop

Open a successful [Build Linux desktop run](https://github.com/blackpirateapps/kagaz/actions/workflows/build-linux.yml) and download the `kagaz-linux-x86_64` artifact. Extract the downloaded ZIP and the enclosed `kagaz-linux-x86_64.tar.gz`. Keep the bundle directory together and run `./kagaz-linux-x86_64/kagaz` from its parent directory.

The build targets x86-64 on Ubuntu 24.04 and uses the production vault service. On Ubuntu 24.04, install `libgtk-3-0t64` and `libsecret-1-0` if needed. Start and unlock a desktop keyring that provides Secret Service, such as GNOME Keyring or KWallet with Secret Service enabled.

Sign in with your username and account password, then unlock with your vault passphrase. For signup, paste an invitation link or code. Accounts that use only passkeys require Android or iOS. Files imported on Android remain accessible in the Linux Inbox, and **Export** saves a readable copy through the desktop file dialog.

In a wide window, use `Ctrl+1` for Vault, `Ctrl+2` for Inbox, `Ctrl+3` for Settings, and `Ctrl+L` to lock from the main workspace.
