# Architecture & Security

Clippy is a pure-Swift monorepo with zero third-party dependencies, split into three parts:

- **`Shared/`** — Models, persistence store, Keychain wrapper, TLS config, and binary/JSON wire framing compiled into both apps.
- **`ClippyMac/`** — macOS 14+ menu-bar host (`NSStatusItem` + single `.transient` `NSPopover` with in-place Clips / Pair / Settings views).
- **`ClippyiOS/`** — iOS 17+ SwiftUI companion app, `AppIntent` background capture action, QR scanner, and Face ID lock.

---

## 1. Encryption & Pairing (Option B: One-Time 256-bit QR Token)

Instead of a short 6-digit PIN (which could be brute-forced offline if a pairing handshake were passively captured), Clippy uses a **cryptographically random 256-bit one-time token**:

1. **QR Payload (`clippy://pair?...`)**:
   - Contains `v=1`, `t=<base64url 32-byte token>`, `p=5920`, `n=<Mac name>`, and one or more `h=<LAN/Tailscale IP>` entries.
   - Token expires after **300 seconds** (5 min) and rotates immediately after a successful pairing.
2. **Transport Layer**:
   - `Network.framework` **TLS 1.2** restricted to `TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` (AEAD encryption + Perfect Forward Secrecy).
   - Domain-separated pairing PSK: `SHA256("clippy.tls.pair.v1:" || token)`.
   - Service advertised via Bonjour as `_clippy._tcp.` on TCP port `5920`.
3. **App-Layer Key Binding (HMAC-SHA256)**:
   - Immediately after TLS finishes, the Mac sends a fresh random 32-byte `challenge`.
   - **Pairing (`pairRequest`)**: client sends `HMAC-SHA256(pairingPSK, "clippy.proof.pair.v1:" || challenge || ":" || deviceName)`. Server verifies in constant time before minting a permanent random **256-bit device key**, awaits `.contentProcessed` flush on `pairApproved`, then closes and rotates the QR token.
   - **Reconnect (`deviceAuth`)**: client sends `deviceID` + `HMAC-SHA256(deviceKey, "clippy.proof.dev.v1:" || challenge || ":" || deviceID)`. Because the proof is bound to that exact `deviceID`'s key, no paired device can impersonate another and a pairing token can never authenticate as a paired device.
4. **Brute-Force Protection**:
   - 5 failed auth attempts trigger an exponential lockout (`30s` → `300s`).

---

## 2. Wire Protocol & Sync Model

Every frame uses a 5-byte header: `[1-byte packet type][4-byte payload length BE][payload]`.

- **Control & sync messages:** UTF-8 JSON (`Date` encoded as milliseconds since 1970).
- **Binary image messages (`itemUpsert`, `imageResponse`):** `[4-byte jsonLen BE][json metadata][raw image bytes]`.
- **Conflict resolution:** Last-Write-Wins on `updatedAt`.
- **Deduplication:** SHA-256 content hash (`contentHash`) prevents duplicate entries when re-copying identical text or images and refreshes the item's 7-day timestamp.
- **Deletion sync:** Deleting an item removes its image file immediately and writes a **7-day tombstone** (`isDeleted = true`) so deletions propagate across devices instead of resurrecting during delta sync.

---

## 3. Storage & Retention (`Shared/ClipStore.swift`)

- Metadata stored atomically in `Application Support/Clippy/index.json`.
- Image blobs stored in `Application Support/Clippy/Images/<uuid>.<ext>`.
- Images larger than `2560px` on either side are resized; images under 2 MB stay crisp PNG, larger images compress to JPEG `0.82` (20 MB cap).
- **Retention:** unpinned items and tombstones older than **7 days** are pruned automatically (and their image files removed from disk). Pinned items survive until unpinned or deleted.

---

## 4. Platform Capture Constraints

- **macOS (`PasteboardWatcher.swift`):** polls `NSPasteboard.general.changeCount` every `0.4s`, skips `org.nspasteboard.ConcealedType` and excluded bundle IDs, guards against self-copied pasteboard loops.
- **iOS (`SaveClipboardIntent.swift`):** runs with `openAppWhenRun = false` inside the main app target (no extra App ID or App Group needed). Because iOS blocks background apps from reading `UIPasteboard.general` directly, the Shortcuts action accepts `text: String?` and `image: IntentFile?` from Apple's built-in **Get Clipboard** action.
