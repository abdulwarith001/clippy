# Privacy Policy

Clippy is built to be **100% local and private**.

## What Clippy Collects
- **Nothing remotely.** Clippy has no backend servers, no cloud storage, no analytics, no telemetry, no accounts, and no third-party SDKs.

## Where Your Data Lives
- Clipboard history (text, URLs, images, and metadata) is stored strictly inside the app's local `Application Support/Clippy/` folder on your Mac and iPhone.
- Pairing credentials (256-bit random per-device keys) are stored strictly in the Apple **Keychain**.

## How Sync Works
- Sync happens directly between your paired Mac and iPhone over your local Wi-Fi (or your own private Tailscale network) using **TLS 1.2 `ECDHE-PSK` (`ChaCha20-Poly1305`)** with **HMAC-SHA256** challenge-response authentication.

## Sensitive Content Protection
- On macOS, Clippy automatically ignores clipboard items marked `org.nspasteboard.ConcealedType` (set by password managers) and any apps listed in your **Excluded Apps** setting.
- Unpinned clips automatically expire and are permanently deleted (including image files) after **7 days**. You can also delete individual clips, batch-delete via multi-select, or use **Clear All** at any time.
