import SwiftUI

@main
struct ClippyiOSApp: App {
    @State private var store: ClipStore
    @State private var syncClient: SyncClient
    @State private var appLock = AppLockManager()
    @State private var pairingAlertMessage: String?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let clipStore = ClipStore()
        let client = SyncClient(store: clipStore)

        clipStore.onLocalUpsert = { [weak client] item, imageData in
            client?.pushUpsert(item, imageData: imageData)
        }
        clipStore.onLocalDelete = { [weak client] id, updatedAt in
            client?.pushDelete(id: id, updatedAt: updatedAt)
        }

        _store = State(initialValue: clipStore)
        _syncClient = State(initialValue: client)
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                HistoryView(store: store, syncClient: syncClient)
                    .environment(appLock)
                    .blur(radius: appLock.isEnabled && !appLock.isUnlocked ? 16 : 0)

                if appLock.isEnabled && !appLock.isUnlocked {
                    lockOverlay
                }
            }
            .onOpenURL { url in
                guard let payload = PairingPayload.parse(from: url.absoluteString) else {
                    pairingAlertMessage = "The pairing link is invalid or uses an unsupported version."
                    return
                }
                Task {
                    do {
                        try await syncClient.pair(using: payload)
                    } catch {
                        pairingAlertMessage = error.localizedDescription
                    }
                }
            }
            .alert("Pairing Failed", isPresented: Binding(
                get: { pairingAlertMessage != nil },
                set: { if !$0 { pairingAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { pairingAlertMessage = nil }
            } message: {
                Text(pairingAlertMessage ?? "")
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    store.reloadFromDisk()
                    if appLock.isEnabled && !appLock.isUnlocked {
                        appLock.unlock()
                    }
                    syncClient.startDiscoveryAndConnect()
                case .background:
                    appLock.lockIfNeeded()
                    syncClient.stop()
                default:
                    break
                }
            }
            .onAppear {
                if appLock.isEnabled && !appLock.isUnlocked {
                    appLock.unlock()
                }
                syncClient.startDiscoveryAndConnect()
            }
        }
    }

    private var lockOverlay: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.08), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 96, height: 96)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        )

                    Image(systemName: "faceid")
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 8) {
                    Text("Clippy is Locked")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)

                    Text("Authenticate with Face ID or your Passcode to view your clipboard history.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.62))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                if let err = appLock.lastError {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Spacer()

                Button {
                    appLock.unlock()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.open")
                            .font(.body.weight(.semibold))
                        Text("Unlock Clippy")
                            .font(.body.weight(.semibold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(.horizontal, 28)

                Text("Local-only history · Locks when you leave Clippy")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.bottom, 20)
            }
        }
        .preferredColorScheme(.dark)
    }
}
