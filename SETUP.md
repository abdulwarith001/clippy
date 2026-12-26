# Setup Guide

Clippy compiles and installs with **Xcode and any Apple ID** (a free Personal Team works — just reinstall `ClippyiOS` every 7 days).

---

## 1. Open & Sign in Xcode

1. Open `Clippy.xcodeproj` in Xcode.
2. Select the **`ClippyMac`** target → **Signing & Capabilities**:
   - Check **Automatically manage signing** and pick your **Team**.
   - If the bundle identifier is taken, change it to something unique (e.g. `com.yourname.clippy.mac`).
3. Select the **`ClippyiOS`** target → **Signing & Capabilities**:
   - Check **Automatically manage signing** and pick your **Team**.
   - Set a unique bundle identifier (e.g. `com.yourname.clippy.ios`).

---

## 2. Run `ClippyMac`

1. Select the **`ClippyMac`** scheme → **My Mac** → Run (`⌘R`).
2. Look for the **paperclip icon** in your macOS menu bar.
3. Click the **QR icon** inside the popover to display your one-time 256-bit pairing QR code.
4. *(Optional)* Under **Settings (`⚙︎`)**:
   - Enable **Launch Clippy at login**.
   - Grant **Accessibility** if you want **`⌘⇧V`** → Enter/click to auto-paste directly into the frontmost app (otherwise Clippy copies to your clipboard and you press `⌘V`).

---

## 3. Run & Pair `ClippyiOS`

1. Connect your iPhone (or use wireless debugging), select the **`ClippyiOS`** scheme → your iPhone → Run (`⌘R`).
2. Trust your developer certificate on iPhone if prompted (*Settings → General → VPN & Device Management*).
3. Tap the **`Clippy`** header dot (or **Pair with Mac**) → **Scan QR Code** and scan the QR inside `ClippyMac`.
   - *Remote / Tailscale tip:* click **Copy Link** inside `ClippyMac`'s Pair iPhone view and paste it into **Paste Pairing Link** on iPhone.

---

## 4. Set Up Silent Background Back Tap (iPhone Away from Mac)

iOS blocks background apps from reading the clipboard directly, so use a **2-step Shortcut** that runs silently without opening Clippy:

1. Open the **Shortcuts** app → tap **`+`** to create a new Shortcut.
2. **Action 1:** Add **`Get Clipboard`**.
3. **Action 2:** Search **`Clippy`** → add **`Save Clipboard to Clippy`**.
   - Tap **`Text`** (or **`Image`**) and select **`Clipboard`**.
4. Name it (e.g. `Save to Clippy`) and tap **Done**.
5. Go to *Settings → Accessibility → Touch → Back Tap → Double Tap (or Triple Tap)* → **Shortcuts** → choose **`Save to Clippy`**.
   - *(Alternative: add the same Shortcut to Control Center or the Action Button.)*
6. First time you trigger it, tap **Allow** / **Always Allow** when iOS asks permission.

Now:
- **On Mac:** every copy saves automatically.
- **On iPhone near your Mac:** Universal Clipboard hands copies straight to your Mac automatically.
- **On iPhone away from your Mac:** copy anything → double-tap the back of your phone → saved silently offline and synced next time your Mac is reachable.

---

## 5. Sync Away from Home with Tailscale (Optional)

1. Install [Tailscale](https://tailscale.com) on both your Mac and iPhone and sign into the same account.
2. Re-open **QR / Pair iPhone** in `ClippyMac` — your Tailscale IP (`100.x.y.z`) appears automatically under **Addresses** and is included inside new QR codes.
3. On `ClippyiOS`, open **Settings → Mac Sync** and confirm your Tailscale IP is listed alongside your LAN IP (comma-separated).
