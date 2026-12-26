import SwiftUI

struct iOSSettingsView: View {
    @Bindable var store: ClipStore
    @Bindable var syncClient: SyncClient
    @Environment(AppLockManager.self) private var appLock
    @Environment(\.dismiss) private var dismiss

    @State private var hostsText = ""
    @State private var portText = String(ClipConstants.defaultPort)
    @State private var confirmClearAll = false
    @State private var confirmUnpair = false
    @State private var showingRepair = false

    var body: some View {
        Form {
            Section("Mac Sync") {
                if let mac = syncClient.pairedMac {
                    LabeledContent("Paired Mac", value: mac.hostName)
                    if let lastSyncedAt = syncClient.lastSyncedAt {
                        LabeledContent("Last synced", value: lastSyncedAt.formatted(date: .omitted, time: .shortened))
                    }

                    TextField("LAN / Tailscale IPs (comma separated)", text: $hostsText)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Port", text: $portText)
                        .keyboardType(.numberPad)

                    Button("Save Hosts & Reconnect") {
                        let parsed = hostsText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? ClipConstants.defaultPort
                        syncClient.updateHosts(parsed, port: port)
                    }

                    Button("Re-pair via QR") {
                        showingRepair = true
                    }

                    Button("Unpair Mac", role: .destructive) {
                        confirmUnpair = true
                    }
                } else {
                    Button {
                        showingRepair = true
                    } label: {
                        Label("Pair with Mac (QR Code)", systemImage: "qrcode")
                    }
                }
            }

            Section {
                captureSummaryRow(
                    icon: "laptopcomputer",
                    title: "On your Mac",
                    detail: "Automatic — every copy is saved in the background."
                )
                captureSummaryRow(
                    icon: "rectangle.on.rectangle",
                    title: "iPhone near Mac",
                    detail: "Automatic via Universal Clipboard when your Mac is awake nearby."
                )
                captureSummaryRow(
                    icon: "hand.tap",
                    title: "iPhone away from Mac",
                    detail: "Use Back Tap, Control Center, or the Paste button inside Clippy."
                )
            } header: {
                Text("How Capture Works")
            } footer: {
                Text("No iOS app can silently watch the clipboard in the background — Apple blocks it for privacy.")
            }

            Section("Background Back Tap Shortcut") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open Shortcuts → tap + to create a new Shortcut.")
                    Text("2. Add action 1: Get Clipboard.")
                    Text("3. Add action 2: Save Clipboard to Clippy (set Text or Image to Clipboard).")
                    Text("4. Bind it in Settings → Accessibility → Touch → Back Tap (or Control Center).")
                    Text("Saves silently offline with no app switch — syncs automatically when your Mac is reachable.")
                        .padding(.top, 2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Privacy") {
                Toggle("Lock Clippy with Face ID / Passcode", isOn: Binding(
                    get: { appLock.isEnabled },
                    set: { appLock.setEnabled($0) }
                ))
            }

            Section("Storage (7-Day Retention)") {
                LabeledContent("Saved clips", value: "\(store.items.count)")
                LabeledContent("Images", value: "\(store.imageCount)")
                LabeledContent(
                    "Disk usage",
                    value: ByteCountFormatter.string(fromByteCount: Int64(store.totalStorageBytes), countStyle: .file)
                )

                Button("Clear Unpinned Clips") {
                    store.clearAll(includePinned: false)
                }
                Button("Clear All Clips", role: .destructive) {
                    confirmClearAll = true
                }
            }
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear {
            if let mac = syncClient.pairedMac {
                hostsText = mac.hosts.joined(separator: ", ")
                portText = String(mac.port)
            }
        }
        .sheet(isPresented: $showingRepair) {
            NavigationStack {
                PairingView(syncClient: syncClient) {
                    showingRepair = false
                    if let mac = syncClient.pairedMac {
                        hostsText = mac.hosts.joined(separator: ", ")
                        portText = String(mac.port)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingRepair = false }
                    }
                }
            }
        }
        .alert("Clear all clips?", isPresented: $confirmClearAll) {
            Button("Clear All Clips", role: .destructive) {
                store.clearAll(includePinned: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all saved clips on your iPhone and synced Mac.")
        }
        .alert("Unpair Mac?", isPresented: $confirmUnpair) {
            Button("Unpair", role: .destructive) {
                syncClient.unpair()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can pair again anytime by scanning the QR code on your Mac.")
        }
    }

    private func captureSummaryRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
