# AGENTS.md — Guide for AI Coding Agents

This repository contains **Clippy**, a pure-Swift, zero-dependency, local-first clipboard history manager for macOS (`ClippyMac`) and iOS (`ClippyiOS`).

## Project Layout
- `Shared/` — `ClipItem.swift`, `ClipTLS.swift`, `SyncFraming.swift`, `ClipKeychain.swift`, `ClipStore.swift` (compiled into both targets).
- `ClippyMac/` — `NSStatusItem` + single `.transient` `NSPopover` app with in-place Clips, Pair iPhone (QR), and Settings views.
- `ClippyiOS/` — SwiftUI companion app with Compact/Cards views, `All ▾` dropdown filter, multi-select delete, `PasteButton`, QR scanner, Face ID lock, and `SaveClipboardIntent` (`AppIntents`).
- `website/` — Pure static HTML/CSS/JS showcase and interactive browser demo (zero build step, Netlify-ready).

## Rules When Helping a User Set Up
1. Read `ARCHITECTURE.md` and `SETUP.md` first.
2. Never add third-party packages or cloud backends.
3. Check the user's signing team and unique bundle IDs in `Clippy.xcodeproj` (`ClippyMac` and `ClippyiOS`). Note that a free Apple ID / Personal Team works — no paid $99/yr account is required.
4. Explain iOS's real background pasteboard restriction clearly: silent iPhone capture away from a Mac requires the **2-step Shortcut** (`Get Clipboard` → `Save Clipboard to Clippy`). Do **not** change `openAppWhenRun` to `true` unless the user explicitly asks to flash the app open.
5. Verify builds via `xcodebuild`:
   - `xcodebuild -project Clippy.xcodeproj -scheme ClippyMac -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build`
   - `xcodebuild -project Clippy.xcodeproj -scheme ClippyiOS -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`
6. Never commit or push changes to git without explicit user permission.
