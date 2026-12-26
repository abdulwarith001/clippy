import SwiftUI
import UIKit

private enum ClipPalette {
    static let canvas = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.051, green: 0.051, blue: 0.059, alpha: 1.0) // #0D0D0F
            : UIColor(red: 0.957, green: 0.957, blue: 0.965, alpha: 1.0) // #F4F4F6
    })

    static let surface = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.086, green: 0.086, blue: 0.098, alpha: 1.0) // #161619
            : UIColor.white
    })

    static let subtleFill = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.065)
            : UIColor(white: 0.0, alpha: 0.05)
    })

    static let hairline = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.085)
            : UIColor(white: 0.0, alpha: 0.075)
    })
}

private enum ClipFilter: String, CaseIterable, Identifiable {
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

private enum ClipLayoutMode: String {
    case compact
    case cards

    var toggled: ClipLayoutMode {
        self == .compact ? .cards : .compact
    }
}

private struct ClipSection: Identifiable {
    let id: String
    let title: String
    let items: [ClipItem]
}

struct HistoryView: View {
    @Bindable var store: ClipStore
    @Bindable var syncClient: SyncClient

    @AppStorage("com.clippy.ios.layoutMode.v1") private var layoutModeRaw = ClipLayoutMode.compact.rawValue
    @State private var query = ""
    @State private var filter: ClipFilter = .all
    @State private var selectedItem: ClipItem?
    @State private var copiedItemID: UUID?
    @State private var toastMessage: String?
    @State private var showingSettings = false
    @State private var showingPairing = false
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var confirmBatchDelete = false
    @FocusState private var isSearchFocused: Bool

    private var layoutMode: ClipLayoutMode {
        ClipLayoutMode(rawValue: layoutModeRaw) ?? .compact
    }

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

    private var sections: [ClipSection] {
        let calendar = Calendar.current
        var pinned: [ClipItem] = []
        var today: [ClipItem] = []
        var yesterday: [ClipItem] = []
        var earlier: [ClipItem] = []

        for item in filteredItems {
            if item.isPinned {
                pinned.append(item)
            } else if calendar.isDateInToday(item.updatedAt) {
                today.append(item)
            } else if calendar.isDateInYesterday(item.updatedAt) {
                yesterday.append(item)
            } else {
                earlier.append(item)
            }
        }

        var result: [ClipSection] = []
        if !pinned.isEmpty { result.append(ClipSection(id: "pinned", title: "Pinned", items: pinned)) }
        if !today.isEmpty { result.append(ClipSection(id: "today", title: "Today", items: today)) }
        if !yesterday.isEmpty { result.append(ClipSection(id: "yesterday", title: "Yesterday", items: yesterday)) }
        if !earlier.isEmpty { result.append(ClipSection(id: "earlier", title: "This Week", items: earlier)) }
        return result
    }

    private var syncDotColor: Color {
        switch syncClient.state {
        case .synced: return .green
        case .connecting: return .orange
        case .disconnected: return .orange
        case .failed: return .red
        case .unpaired: return .secondary.opacity(0.5)
        }
    }

    private var syncStatusLabel: String {
        switch syncClient.state {
        case .synced(let name): return "Synced with \(name)"
        case .connecting: return "Connecting to Mac…"
        case .disconnected: return "Offline — tap to reconnect"
        case .failed(let msg): return msg
        case .unpaired: return "Not paired with Mac"
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ClipPalette.canvas
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar
                    inlineStatusAlert

                    if filteredItems.isEmpty {
                        ScrollView {
                            emptyState
                                .padding(.top, 96)
                                .padding(.horizontal, 28)
                                .padding(.bottom, 110)
                        }
                        .refreshable {
                            syncClient.requestSyncNow()
                        }
                    } else {
                        List {
                            ForEach(sections) { section in
                                Section {
                                    ForEach(section.items) { item in
                                        clipRow(for: item)
                                    }
                                } header: {
                                    HStack {
                                        Text(section.title)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .textCase(.uppercase)
                                            .tracking(0.8)
                                        Spacer()
                                        Text("\(section.items.count)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.top, layoutMode == .compact ? 14 : 12)
                                    .padding(.bottom, 6)
                                    .background(ClipPalette.canvas)
                                    .listRowInsets(EdgeInsets())
                                }
                            }

                            // Generous bottom clearance so the floating search dock never slices a clip.
                            Color.clear
                                .frame(height: 88)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets())
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .scrollDismissesKeyboard(.interactively)
                        .refreshable {
                            syncClient.requestSyncNow()
                        }
                    }
                }

                // Toast + Floating Search / Paste Dock
                VStack(spacing: 10) {
                    if let toastMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                            Text(toastMessage)
                                .font(.footnote.weight(.medium))
                        }
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.primary, in: Capsule())
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isSelecting {
                        selectionDock
                    } else {
                        bottomDock
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert(
                "Delete \(selectedIDs.count) clip\(selectedIDs.count == 1 ? "" : "s")?",
                isPresented: $confirmBatchDelete
            ) {
                Button("Delete \(selectedIDs.count)", role: .destructive) {
                    let count = selectedIDs.count
                    store.deleteMultiple(ids: selectedIDs)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.snappy(duration: 0.18)) {
                        isSelecting = false
                        selectedIDs.removeAll()
                    }
                    showToast("Deleted \(count)")
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deleted clips are removed from your iPhone and synced Mac.")
            }
            .sheet(item: $selectedItem) { item in
                NavigationStack {
                    ClipDetailView(item: item, store: store)
                }
            }
            .sheet(isPresented: $showingSettings) {
                NavigationStack {
                    iOSSettingsView(store: store, syncClient: syncClient)
                }
            }
            .sheet(isPresented: $showingPairing) {
                NavigationStack {
                    PairingView(syncClient: syncClient) {
                        showingPairing = false
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showingPairing = false }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Unified Custom Header

    private var allVisibleSelected: Bool {
        let visibleIDs = filteredItems.map(\.id)
        return !visibleIDs.isEmpty && visibleIDs.allSatisfy { selectedIDs.contains($0) }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            if isSelecting {
                Button("Cancel") {
                    withAnimation(.snappy(duration: 0.18)) {
                        isSelecting = false
                        selectedIDs.removeAll()
                    }
                }
                .font(.body)
                .foregroundStyle(.primary)

                Spacer()

                Text(selectedIDs.isEmpty ? "Select Clips" : "\(selectedIDs.count) Selected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Button(allVisibleSelected ? "Deselect All" : "Select All") {
                    let visibleIDs = Set(filteredItems.map(\.id))
                    withAnimation(.snappy(duration: 0.18)) {
                        if allVisibleSelected {
                            selectedIDs.subtract(visibleIDs)
                        } else {
                            selectedIDs.formUnion(visibleIDs)
                        }
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .disabled(filteredItems.isEmpty)
            } else {
                Button {
                    switch syncClient.state {
                    case .unpaired:
                        showingPairing = true
                    case .disconnected, .failed:
                        syncClient.connect()
                    case .synced, .connecting:
                        showingSettings = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("Clippy")
                            .font(.system(size: 28, weight: .bold))
                            .tracking(-0.7)
                            .foregroundStyle(.primary)

                        Circle()
                            .fill(syncDotColor)
                            .frame(width: 8, height: 8)
                            .accessibilityLabel(syncStatusLabel)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                // Calm monochrome dropdown filter
                Menu {
                    ForEach(ClipFilter.allCases) { option in
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                filter = option
                            }
                        } label: {
                            let title = "\(option.label) (\(count(for: option)))"
                            if filter == option {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Label(title, systemImage: option.systemImage)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(filter.label)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(ClipPalette.subtleFill, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(ClipPalette.hairline, lineWidth: 0.75)
                    )
                }
                .accessibilityLabel("Filter clips: \(filter.label)")

                // Consolidated overflow menu (replaces clunky dual-icon glass pill)
                Menu {
                    if !filteredItems.isEmpty {
                        Button {
                            isSearchFocused = false
                            withAnimation(.snappy(duration: 0.18)) {
                                isSelecting = true
                                selectedIDs.removeAll()
                            }
                        } label: {
                            Label("Select Clips", systemImage: "checkmark.circle")
                        }
                    }

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            layoutModeRaw = layoutMode.toggled.rawValue
                        }
                    } label: {
                        Label(
                            layoutMode == .compact ? "Switch to Cards" : "Switch to Compact",
                            systemImage: layoutMode == .compact ? "rectangle.grid.1x2" : "list.bullet"
                        )
                    }

                    Divider()

                    Button {
                        if syncClient.isPaired {
                            syncClient.requestSyncNow()
                        } else {
                            showingPairing = true
                        }
                    } label: {
                        Label(syncClient.isPaired ? "Sync Now" : "Pair with Mac", systemImage: syncClient.isPaired ? "arrow.clockwise" : "qrcode")
                    }

                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(ClipPalette.subtleFill, in: Circle())
                        .overlay(
                            Circle()
                                .stroke(ClipPalette.hairline, lineWidth: 0.75)
                        )
                }
                .accessibilityLabel("More options")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(minHeight: 54)
        .background(ClipPalette.canvas)
    }

    // Only shown when action is actually helpful — invisible when happily synced.
    @ViewBuilder
    private var inlineStatusAlert: some View {
        switch syncClient.state {
        case .synced:
            EmptyView()

        case .connecting:
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                Text("Connecting to Mac…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

        case .unpaired:
            Button {
                showingPairing = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "qrcode")
                        .font(.caption2.weight(.semibold))
                    Text("Pair with your Mac to sync automatically")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .buttonStyle(.plain)

        case .disconnected:
            Button {
                syncClient.connect()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                        .font(.caption2)
                    Text("Offline — tap to reconnect")
                        .font(.caption)
                    Spacer()
                    Text("Retry")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .buttonStyle(.plain)

        case .failed(let message):
            Button {
                syncClient.connect()
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                    Text(message)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Text("Retry")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Bottom Search + Monochrome Paste Dock

    private var bottomDock: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                TextField("Search clips…", text: $query)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isSearchFocused)

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(ClipPalette.surface.opacity(0.95), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(ClipPalette.hairline, lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)

            PasteButton(supportedContentTypes: [.url, .plainText, .image]) { providers in
                ClipboardCapture.handlePasteProviders(providers, into: store) { saved in
                    if let saved {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        showToast("Saved \(saved.kind.displayName.lowercased())")
                    } else {
                        showToast("Nothing to save")
                    }
                }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .tint(Color.primary)
            .frame(width: 44, height: 44)
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    private var selectionDock: some View {
        Button {
            confirmBatchDelete = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.subheadline.weight(.semibold))
                Text(selectedIDs.isEmpty ? "Delete" : "Delete (\(selectedIDs.count))")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(selectedIDs.isEmpty ? Color.secondary : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                selectedIDs.isEmpty ? ClipPalette.surface.opacity(0.95) : Color.red,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(selectedIDs.isEmpty ? ClipPalette.hairline : Color.clear, lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(selectedIDs.isEmpty)
    }

    // MARK: - Rows

    private func toggleSelection(for id: UUID) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.snappy(duration: 0.16)) {
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
        }
    }

    private func beginSelection(with id: UUID) {
        isSearchFocused = false
        withAnimation(.snappy(duration: 0.18)) {
            isSelecting = true
            selectedIDs = [id]
        }
    }

    @ViewBuilder
    private func clipRow(for item: ClipItem) -> some View {
        if layoutMode == .compact {
            CompactClipRow(
                item: item,
                imageURL: store.imageURL(for: item),
                isJustCopied: copiedItemID == item.id,
                isSelecting: isSelecting,
                isSelected: selectedIDs.contains(item.id),
                onTapCopy: { isSelecting ? toggleSelection(for: item.id) : copyItem(item) },
                onStartSelect: { beginSelection(with: item.id) },
                onOpenDetail: { selectedItem = item },
                onTogglePin: { store.togglePin(id: item.id) },
                onDelete: { store.delete(id: item.id) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if !isSelecting {
                    Button(role: .destructive) {
                        store.delete(id: item.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if !isSelecting {
                    Button {
                        store.togglePin(id: item.id)
                    } label: {
                        Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin")
                    }
                    .tint(.orange)
                }
            }
        } else {
            ClipCardView(
                item: item,
                imageURL: store.imageURL(for: item),
                isJustCopied: copiedItemID == item.id,
                isSelecting: isSelecting,
                isSelected: selectedIDs.contains(item.id),
                onTapCopy: { isSelecting ? toggleSelection(for: item.id) : copyItem(item) },
                onStartSelect: { beginSelection(with: item.id) },
                onOpenDetail: { selectedItem = item },
                onTogglePin: { store.togglePin(id: item.id) },
                onDelete: { store.delete(id: item.id) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if !isSelecting {
                    Button(role: .destructive) {
                        store.delete(id: item.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if !isSelecting {
                    Button {
                        store.togglePin(id: item.id)
                    } label: {
                        Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin")
                    }
                    .tint(.orange)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(ClipPalette.subtleFill)
                    .frame(width: 60, height: 60)
                Image(systemName: query.isEmpty ? "paperclip" : "magnifyingglass")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 4) {
                Text(query.isEmpty ? "No clips yet" : "No matches")
                    .font(.headline)
                Text(
                    query.isEmpty
                        ? "Tap Paste below, use Back Tap anywhere, or pair with your Mac to sync automatically."
                        : "Try a different search term or filter."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }

            if query.isEmpty && !syncClient.isPaired {
                Button {
                    showingPairing = true
                } label: {
                    Text("Pair with Mac")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.primary, in: Capsule())
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Helpers

    private func count(for option: ClipFilter) -> Int {
        guard let kind = option.kind else { return store.items.count }
        return store.items.filter { $0.kind == kind }.count
    }

    private func copyItem(_ item: ClipItem) {
        isSearchFocused = false
        ClipboardCapture.copyToPasteboard(item, store: store)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy(duration: 0.18)) {
            copiedItemID = item.id
        }
        showToast("Copied")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            if copiedItemID == item.id {
                withAnimation(.easeOut(duration: 0.2)) {
                    copiedItemID = nil
                }
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy(duration: 0.2)) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }
}

// MARK: - Clean Hairline Row (Linear / Things / Raycast feel — zero Settings slabs)

private struct CompactClipRow: View {
    let item: ClipItem
    let imageURL: URL?
    let isJustCopied: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let onTapCopy: () -> Void
    let onStartSelect: () -> Void
    let onOpenDetail: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.6))
                        .transition(.scale.combined(with: .opacity))
                }

                if item.kind == .image {
                    imageThumb
                }

                VStack(alignment: .leading, spacing: 3) {
                    if item.kind == .url {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(displayURLText(item))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else if item.kind == .image {
                        Text("Image")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(item.previewText)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineSpacing(1.5)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 10)

                HStack(spacing: 6) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }

                    if isJustCopied {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    } else {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(shortTime(from: context.date, to: item.updatedAt))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .fixedSize()
            }
            .padding(.vertical, 12)

            Rectangle()
                .fill(ClipPalette.hairline)
                .frame(height: 0.6)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onTapCopy()
        }
        .contextMenu {
            if !isSelecting {
                clipContextMenuItems(
                    item: item,
                    onTapCopy: onTapCopy,
                    onStartSelect: onStartSelect,
                    onOpenDetail: onOpenDetail,
                    onTogglePin: onTogglePin,
                    onDelete: onDelete
                )
            }
        }
    }

    @ViewBuilder
    private var imageThumb: some View {
        if let imageURL, let uiImage = UIImage(contentsOfFile: imageURL.path) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(ClipPalette.hairline, lineWidth: 0.5)
                )
        } else {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ClipPalette.subtleFill)
                .frame(width: 42, height: 42)
                .overlay(Image(systemName: "photo").font(.caption).foregroundStyle(.secondary))
        }
    }
}

// MARK: - Subtle Elevated Card View (for visual / image browsing)

private struct ClipCardView: View {
    let item: ClipItem
    let imageURL: URL?
    let isJustCopied: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let onTapCopy: () -> Void
    let onStartSelect: () -> Void
    let onOpenDetail: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.6))
                }

                Image(systemName: item.sourceDevice == .mac ? "laptopcomputer" : "iphone")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("\(item.sourceDevice.displayName) · \(item.updatedAt.compactRelativeString(relativeTo: context.date))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }

                Spacer()

                if isJustCopied {
                    Label("Copied", systemImage: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }

                if !isSelecting {
                    Menu {
                        clipContextMenuItems(
                            item: item,
                            onTapCopy: onTapCopy,
                            onStartSelect: onStartSelect,
                            onOpenDetail: onOpenDetail,
                            onTogglePin: onTogglePin,
                            onDelete: onDelete
                        )
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            switch item.kind {
            case .text:
                Text(item.previewText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineSpacing(2)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)

            case .url:
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(displayURLText(item))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

            case .image:
                imagePreview
            }
        }
        .padding(14)
        .background(
            ClipPalette.surface,
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(
                    isSelected ? Color.primary.opacity(0.55) : (isJustCopied ? Color.green.opacity(0.45) : ClipPalette.hairline),
                    lineWidth: (isSelected || isJustCopied) ? 1.2 : 0.7
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onTapGesture {
            onTapCopy()
        }
        .contextMenu {
            if !isSelecting {
                clipContextMenuItems(
                    item: item,
                    onTapCopy: onTapCopy,
                    onStartSelect: onStartSelect,
                    onOpenDetail: onOpenDetail,
                    onTogglePin: onTogglePin,
                    onDelete: onDelete
                )
            }
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let imageURL, let uiImage = UIImage(contentsOfFile: imageURL.path) {
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: 170)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file))
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(8)
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                Text("Image syncing…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                ProgressView()
                    .controlSize(.mini)
            }
            .padding(12)
            .background(ClipPalette.subtleFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }
}

// MARK: - Shared Formatting & Context Menu

private func displayURLText(_ item: ClipItem) -> String {
    guard let url = item.validURL, let host = url.host else {
        return item.previewText
    }
    let cleanHost = host.replacingOccurrences(of: "www.", with: "")
    let hostWithPort = url.port.map { "\(cleanHost):\($0)" } ?? cleanHost
    let path = url.path
    if path.isEmpty || path == "/" {
        return hostWithPort
    }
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

@ViewBuilder
private func clipContextMenuItems(
    item: ClipItem,
    onTapCopy: @escaping () -> Void,
    onStartSelect: @escaping () -> Void,
    onOpenDetail: @escaping () -> Void,
    onTogglePin: @escaping () -> Void,
    onDelete: @escaping () -> Void
) -> some View {
    Button {
        onTapCopy()
    } label: {
        Label("Copy", systemImage: "doc.on.doc")
    }
    Button {
        onOpenDetail()
    } label: {
        Label("View Details", systemImage: "eye")
    }
    Button {
        onStartSelect()
    } label: {
        Label("Select", systemImage: "checkmark.circle")
    }
    if let url = item.validURL {
        Link(destination: url) {
            Label("Open Link", systemImage: "arrow.up.right")
        }
    }
    Button {
        onTogglePin()
    } label: {
        Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin")
    }
    Divider()
    Button(role: .destructive) {
        onDelete()
    } label: {
        Label("Delete", systemImage: "trash")
    }
}
