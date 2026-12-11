# Kagaz

Kagaz is a Flutter document vault with invite-only accounts with username and password or passkey sign-in. Keep manually entered details together with independently encrypted PDF, JPEG, and PNG attachments. Set appearance to System, Light, or Dark in Settings.

| Directory | Contents |
| --- | --- |
| [apps/mobile](apps/mobile) | Android-first Flutter client, Cupertino screens, native credential adapters, and libsodium vault code |
| [services/api](services/api) | Versioned Cloudflare Worker API, libSQL migrations, invite command, and R2 lifecycle |
| [docs](docs) | Setup, API and encryption formats, threat model, and recovery procedures |

Start with the [local setup and deployment guide](docs/setup.md). The [verification guide](docs/verification.md) distinguishes automated checks, Android installation, and live-service checks. Use synthetic data until the [threat model and production review](docs/threat-model.md) have been checked independently.
