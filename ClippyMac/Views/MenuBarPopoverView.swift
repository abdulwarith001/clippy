import AppKit
import ServiceManagement
import SwiftUI

enum MacPopoverRoute: Equatable {
    case clips
    case pair
    case settings
}

private enum MacClipFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case url
    case image

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .text: return "Text"
        case .url: return "Links"
        case .image: return "Images"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "tray.full"
        case .text: return "doc.text"
        case .url: return "link"
        case .image: return "photo"
        }
    }

    var kind: ClipKind? {
        switch self {
        case .all: return nil
        case .text: return .text
        case .url: return .url
        case .image: return .image
        }
    }
}

private enum MacPalette {
    static let subtleFill = Color.primary.opacity(0.06)
    static let hairline = Color.primary.opacity(0.09)
}

@MainActor
@Observable
final class PopoverUIState {
    var route: MacPopoverRoute = .clips
    var searchFocusToken: Int = 0

    func resetToClips(focusSearch: Bool = false) {
        route = .clips
        if focusSearch {
            searchFocusToken &+= 1
        }
    }
}

struct MenuBarPopoverView: View {
    @Bindable var store: ClipStore
    @Bindable var watcher: PasteboardWatcher
    @Bindable var server: SyncServer
    @Bindable var uiState: PopoverUIState
    let onDismissAndPaste: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        Group {
            switch uiState.route {
            case .clips:
                ClipsHomeView(
                    store: store,
                    watcher: watcher,
                    server: server,
                    uiState: uiState,
                    onSelectItem: { item in
                        watcher.copyItemToPasteboard(item)
                    },
                    onFinishSelection: {
                        if GlobalHotkey.hasAccessibilityPermission {
                            onDismissAndPaste()
                        } else {
                            onDismiss()
                        }
                    }
                )
            case .pair:
                PairPhoneView(
                    server: server,
                    onBack: {
                        withAnimation(.snappy(duration: 0.16)) {
                            uiState.route = .clips
                        }
                    }
                )
            case .settings:
                MacPopoverSettingsView(
                    store: store,
                    watcher: watcher,
                    onBack: {
                        withAnimation(.snappy(duration: 0.16)) {
                            uiState.route = .clips
                        }
                    }
                )
            }
        }
        .frame(width: 380, height: 500)
    }
}

// MARK: - 1. Clips Home (inline search, dropdown filter, zero extra popups)

private struct ClipsHomeView: View {
    @Bindable var store: ClipStore
    @Bindable var watcher: PasteboardWatcher
    @Bindable var server: SyncServer
    @Bindable var uiState: PopoverUIState
    let onSelectItem: (ClipItem) -> Void
    let onFinishSelection: () -> Void

    @State private var query = ""
    @State private var filter: MacClipFilter = .all
    @State private var hoveredID: UUID?
    @State private var copiedID: UUID?
    @State private var noticeText: String?
    @FocusState private var isSearchFocused: Bool

    private var filteredItems: [ClipItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeKind = filter.kind
        return store.items.filter { item in
            if let activeKind, item.kind != activeKind { return false }
            guard !needle.isEmpty else { return true }
            if let text = item.textContent?.lowercased(), text.contains(needle) { return true }
            if let app = item.sourceAppName?.lowercased(), app.contains(needle) { return true }
            if item.sourceDevice.displayName.lowercased().contains(needle) { return true }
            if item.kind.displayName.lowercased().contains(needle) { return true }
            return false
        }
    }

    private var statusColor: Color {
        if watcher.isPaused { return .orange }
        if !server.connectedDeviceNames.isEmpty { return .green }
        if server.isListening { return .secondary.opacity(0.65) }
        return .red
    }

    private var statusTooltip: String {
        if watcher.isPaused { return "Capture paused" }
        if !server.connectedDeviceNames.isEmpty {
            return "Connected: \(server.connectedDeviceNames.joined(separator: ", "))"
        }
        return server.statusMessage
    }

    var body: some View {
        VStack(spacing: 0) {
            // Single clean header
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Text("Clippy")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.3)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                        .help(statusTooltip)
                }

                Spacer()

                // Monochrome dropdown filter
                Menu {
                    ForEach(MacClipFilter.allCases) { option in
                        Button {
                            filter = option
                        } label: {
                            let label = "\(option.label) (\(count(for: option)))"
                            if filter == option {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Label(label, systemImage: option.systemImage)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(filter.label)
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(MacPalette.subtleFill, in: Capsule())
                    .overlay(Capsule().stroke(MacPalette.hairline, lineWidth: 0.75))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    server.refreshAddresses()
                    withAnimation(.snappy(duration: 0.16)) {
                        uiState.route = .pair
                    }
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 26)
                        .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(MacPalette.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .help("Pair iPhone")

                Button {
                    withAnimation(.snappy(duration: 0.16)) {
                        uiState.route = .settings
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 26)
                        .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(MacPalette.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .help("Settings")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Inline search bar (no separate overlay window!)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search clips…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($isSearchFocused)
                    .onSubmit {
                        if let first = filteredItems.first {
                            handleCopy(first)
                        }
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(MacPalette.hairline, lineWidth: 0.75)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            if let err = server.lastError ?? store.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }

            Divider().opacity(0.6)

            // Scrollable hairline list
            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: query.isEmpty ? "paperclip" : "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(query.isEmpty ? "No clips saved yet" : "No matching clips")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(query.isEmpty ? "Copy text, links, or images on your Mac to save automatically." : "Try a different search or filter.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredItems) { item in
                            clipRow(item)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Divider().opacity(0.6)

            // Calm minimal footer
            HStack(spacing: 8) {
                if let noticeText {
                    Text(noticeText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    Text("\(filteredItems.count) clip\(filteredItems.count == 1 ? "" : "s") · ⌘⇧V")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    watcher.setPaused(!watcher.isPaused)
                    noticeText = watcher.isPaused ? "Capture paused" : "Capture resumed"
                    clearNoticeSoon()
                } label: {
                    Image(systemName: watcher.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                        .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(watcher.isPaused ? "Resume capture" : "Pause capture")

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .onChange(of: uiState.searchFocusToken) { _, _ in
            isSearchFocused = true
        }
    }

    private func count(for option: MacClipFilter) -> Int {
        guard let kind = option.kind else { return store.items.count }
        return store.items.filter { $0.kind == kind }.count
    }

    private func clearNoticeSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            noticeText = nil
        }
    }

    private func handleCopy(_ item: ClipItem) {
        guard copiedID == nil else { return }
        // Copy immediately so the pasteboard is ready even if the user switches apps quickly.
        onSelectItem(item)
        copiedID = item.id
        noticeText = GlobalHotkey.hasAccessibilityPermission ? "Copied — pasting…" : "Copied — press ⌘V"
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            onFinishSelection()
            copiedID = nil
            noticeText = nil
        }
    }

    private func clipRow(_ item: ClipItem) -> some View {
        let isHovered = hoveredID == item.id
        let isCopied = copiedID == item.id
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if item.kind == .image {
                    if let url = store.imageURL(for: item), let img = NSImage(contentsOf: url) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(MacPalette.hairline, lineWidth: 0.5)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(MacPalette.subtleFill)
                            .frame(width: 34, height: 34)
                            .overlay(Image(systemName: "photo").font(.caption2).foregroundStyle(.secondary))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    if item.kind == .url {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(displayURLText(item))
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else if item.kind == .image {
                        Text("Image")
                            .font(.subheadline.weight(.medium))
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(item.previewText)
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 6)

                if isCopied {
                    Label("Copied", systemImage: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .fixedSize()
                } else if isHovered {
                    HStack(spacing: 4) {
                        Button {
                            store.togglePin(id: item.id)
                        } label: {
                            Image(systemName: item.isPinned ? "pin.slash" : "pin")
                                .font(.caption2)
                                .foregroundStyle(item.isPinned ? .orange : .secondary)
                                .frame(width: 22, height: 22)
                                .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(item.isPinned ? "Unpin" : "Pin past 7 days")

                        Button(role: .destructive) {
                            store.delete(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundStyle(.red)
                                .frame(width: 22, height: 22)
                                .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("Delete")
                    }
                } else {
                    HStack(spacing: 4) {
                        if item.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.orange)
                        }
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(shortTime(from: context.date, to: item.updatedAt))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isCopied ? Color.green.opacity(0.12) : (isHovered ? MacPalette.subtleFill : Color.clear))
            .contentShape(Rectangle())
            .onHover { inside in
                hoveredID = inside ? item.id : (hoveredID == item.id ? nil : hoveredID)
            }
            .onTapGesture {
                handleCopy(item)
            }

            Divider()
                .opacity(0.45)
                .padding(.horizontal, 14)
        }
    }

    private func displayURLText(_ item: ClipItem) -> String {
        guard let url = item.validURL, let host = url.host else {
            return item.previewText
        }
        let cleanHost = host.replacingOccurrences(of: "www.", with: "")
        let hostWithPort = url.port.map { "\(cleanHost):\($0)" } ?? cleanHost
        let path = url.path
        if path.isEmpty || path == "/" { return hostWithPort }
        return "\(hostWithPort)\(path)"
    }

    private func shortTime(from now: Date, to date: Date) -> String {
        let secs = Int(max(0, now.timeIntervalSince(date)))
        if secs < 45 { return "now" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h" }
        return "\(hrs / 24)d"
    }
}

// MARK: - 2. In-Place Pair iPhone View (no separate window!)

private struct PairPhoneView: View {
    @Bindable var server: SyncServer
    let onBack: () -> Void
    @State private var copiedLink = false

    var body: some View {
        VStack(spacing: 0) {
            PopoverSubHeader(title: "Pair iPhone", onBack: onBack)
            Divider().opacity(0.6)

            ScrollView {
                VStack(spacing: 14) {
                    if let qrImage = QRCodeGenerator.makeImage(from: server.pairingURI, dimension: 176) {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 176, height: 176)
                            .padding(10)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(MacPalette.hairline, lineWidth: 0.75)
                            )
                    } else {
                        Text("Unable to generate QR code")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    VStack(spacing: 3) {
                        Text("Scan from Clippy on your iPhone.")
                            .font(.subheadline.weight(.medium))
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let remaining = max(0, Int(server.pairingTokenExpiresAt.timeIntervalSince(context.date)))
                            Text("One-time 256-bit token rotates in \(remaining)s")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            server.regeneratePairingToken(resetLockout: true)
                        } label: {
                            Label("New QR", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(MacPalette.subtleFill, in: Capsule())
                                .overlay(Capsule().stroke(MacPalette.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(server.pairingURI, forType: .string)
                            copiedLink = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.8))
                                copiedLink = false
                            }
                        } label: {
                            Label(copiedLink ? "Copied" : "Copy Link", systemImage: copiedLink ? "checkmark" : "link")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(MacPalette.subtleFill, in: Capsule())
                                .overlay(Capsule().stroke(MacPalette.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("ADDRESSES")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .tracking(0.6)

                        if server.localAddresses.isEmpty {
                            Text("No active LAN or Tailscale IPv4 address found.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(server.localAddresses) { addr in
                                HStack {
                                    Text(addr.isTailscale ? "Tailscale" : "LAN (\(addr.interfaceName))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(addr.ip):\(ClipConstants.defaultPort)")
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("PAIRED DEVICES (\(server.pairedDevices.count))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .tracking(0.6)

                        if server.pairedDevices.isEmpty {
                            Text("No iPhones paired yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(server.pairedDevices) { device in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(device.name)
                                            .font(.caption.weight(.medium))
                                        Text((device.lastSeenAt ?? device.pairedAt).compactRelativeString())
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Revoke", role: .destructive) {
                                        server.revokeDevice(device)
                                    }
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.red)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .padding(14)
            }
        }
    }
}

// MARK: - 3. In-Place Settings View (no separate window!)

private struct MacPopoverSettingsView: View {
    @Bindable var store: ClipStore
    @Bindable var watcher: PasteboardWatcher
    let onBack: () -> Void

    @State private var newBundleID = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hasAccessibility = GlobalHotkey.hasAccessibilityPermission
    @State private var confirmClearAll = false

    var body: some View {
        VStack(spacing: 0) {
            PopoverSubHeader(title: "Settings", onBack: onBack)
            Divider().opacity(0.6)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Startup & Permissions
                    settingsCard(title: "GENERAL") {
                        Toggle("Launch Clippy at login", isOn: $launchAtLogin)
                            .font(.subheadline)
                            .onChange(of: launchAtLogin) { _, enabled in
                                do {
                                    if enabled {
                                        try SMAppService.mainApp.register()
                                    } else {
                                        try SMAppService.mainApp.unregister()
                                    }
                                } catch {
                                    launchAtLogin = SMAppService.mainApp.status == .enabled
                                }
                            }

                        Divider().opacity(0.5)

                        HStack {
                            Text("Quick Search Hotkey")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("⌘⇧V")
                                .font(.caption.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 4))
                        }

                        Divider().opacity(0.5)

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Auto-paste (Accessibility)")
                                    .font(.caption)
                                Text(hasAccessibility ? "Granted" : "Copy only until granted")
                                    .font(.caption2)
                                    .foregroundStyle(hasAccessibility ? .green : .orange)
                            }
                            Spacer()
                            if !hasAccessibility {
                                Button("Grant…") {
                                    GlobalHotkey.promptForAccessibilityPermission()
                                    hasAccessibility = GlobalHotkey.hasAccessibilityPermission
                                }
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(MacPalette.subtleFill, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Storage
                    settingsCard(title: "STORAGE · 7-DAY RETENTION") {
                        HStack {
                            Text("Saved clips")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(store.items.count) (\(store.imageCount) image\(store.imageCount == 1 ? "" : "s"))")
                                .font(.caption.monospacedDigit())
                        }
                        HStack {
                            Text("Disk usage")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(store.totalStorageBytes), countStyle: .file))
                                .font(.caption.monospacedDigit())
                        }

                        Divider().opacity(0.5)

                        HStack(spacing: 8) {
                            Button("Clear Unpinned") {
                                store.clearAll(includePinned: false)
                            }
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .buttonStyle(.plain)

                            Button("Clear All") {
                                confirmClearAll = true
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .buttonStyle(.plain)
                        }
                    }

                    // Privacy exclusions
                    settingsCard(title: "EXCLUDED APPS") {
                        Text("Password-manager Concealed items are always skipped. Copies from these bundle IDs are also ignored.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        ForEach(watcher.excludedBundleIDs, id: \.self) { bundleID in
                            HStack {
                                Text(bundleID)
                                    .font(.caption2.monospaced())
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    watcher.removeExcludedBundleID(bundleID)
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            TextField("com.example.app", text: $newBundleID)
                                .textFieldStyle(.plain)
                                .font(.caption.monospaced())
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                            Button("Add") {
                                watcher.addExcludedBundleID(newBundleID)
                                newBundleID = ""
                            }
                            .font(.caption.weight(.medium))
                            .disabled(newBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .padding(14)
            }
        }
        .onAppear {
            hasAccessibility = GlobalHotkey.hasAccessibilityPermission
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .alert("Clear all clips?", isPresented: $confirmClearAll) {
            Button("Clear All Clips", role: .destructive) {
                store.clearAll(includePinned: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes every saved clip on your Mac and synced iPhone.")
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacPalette.subtleFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct PopoverSubHeader: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
        HStack {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                    Text("Back")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Spacer()

            Text(title)
                .font(.subheadline.weight(.semibold))

            Spacer()

            // Balance Back button width for dead-center title
            Color.clear
                .frame(width: 48, height: 1)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}
