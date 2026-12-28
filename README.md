# Clippy

<p align="center">
  <img src="website/assets/icon.png" width="96" alt="Clippy icon" />
</p>

<p align="center">
  <strong>Every copy, kept.</strong><br/>
  A strictly local, pure-Swift clipboard history manager for macOS and iPhone.<br/>
  Zero cloud. Zero subscriptions. Zero third-party dependencies.<br/>
  <a href="https://clippy.enigmare.xyz/">clippy.enigmare.xyz</a>
</p>

---

## Why Clippy?

Copy something important, copy something else two seconds later, and the first one is gone. Clippy keeps a searchable, encrypted **7-day history** of text, links, and images across your Mac and iPhone — without sending a single byte to any cloud server and without paying **$99/yr** for CloudKit.

## Features

- **Unified Mac Menu-Bar Popover (`ClippyMac`)** — One clean `NSPopover` for everything: browse/search clips, toggle `All ▾` filter, switch in-place to **QR Pairing** or **Settings** (zero overlapping windows), global **`⌘⇧V`** hotkey, and hover Pin / Delete.
- **Calm iPhone Companion (`ClippyiOS`)** — Light & Dark monochrome design matching the Mac app, **Compact** and **Cards** layout toggle, **`All ▾`** filter dropdown, live search, **1-tap copy**, **multi-select batch delete**, swipe Pin / Delete, and optional **Face ID / Passcode** app lock.
- **Text, Links & Images** — Screenshots and photos stored as real files on disk (PNG under 2 MB, JPEG 0.82 for larger images, capped at 2560px) with exact disk usage tracking and 1-tap deletion.
- **7-Day Auto-Retention + Pinned Clips** — Unpinned items automatically expire after 7 days (with tombstone deletion sync so deleted items never resurrect). Pinned items stay until unpinned or deleted.
- **Encrypted Direct Sync** — **TLS 1.2 `ECDHE-PSK` (`ChaCha20-Poly1305`)**, one-time **256-bit QR pairing token** (no 6-digit PIN brute-force risk), **HMAC-SHA256** challenge-response auth, Bonjour discovery (`_clippy._tcp.`), and **Tailscale** support for away-from-home sync.
- **Privacy Guardrails** — Skips password-manager copies marked `org.nspasteboard.ConcealedType` plus a configurable excluded-apps bundle ID list on Mac.

## How Capture Works (Honest Limits)

Apple blocks all iOS apps from silently reading the clipboard in the background. Clippy handles every case honestly:

| Situation | How it saves |
| --- | --- |
| **On your Mac** | **100% automatic** (`NSPasteboard.general.changeCount`) |
| **iPhone near your Mac** | **Automatic** via Apple Universal Clipboard (caught by `ClippyMac` and synced back) |
| **iPhone away from your Mac** | **Silent 2-step Back Tap Shortcut** (`Get Clipboard` → `Save Clipboard to Clippy`) — no app switch, works offline |

## Requirements

- macOS **14.0+** and iOS **17.0+**
- Xcode (free Apple ID / Personal Team works — reinstall every 7 days)
- Optional: [Tailscale](https://tailscale.com) for syncing outside your home Wi-Fi

## Quick Start

See **[SETUP.md](SETUP.md)** for full step-by-step instructions, **[ARCHITECTURE.md](ARCHITECTURE.md)** for the security and sync design, or paste this prompt into your coding agent:

```text
Clone https://github.com/abdulwarith001/clippy and read AGENTS.md, ARCHITECTURE.md, and SETUP.md. Then walk me through signing, building, installing ClippyMac and ClippyiOS with my Apple ID, pairing via QR code, and setting up the 2-step Back Tap Shortcut on my iPhone.
```

## License

MIT — see [LICENSE](LICENSE).
