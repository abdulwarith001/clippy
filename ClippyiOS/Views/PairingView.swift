import SwiftUI
import UIKit

struct PairingView: View {
    @Bindable var syncClient: SyncClient
    var onPaired: (() -> Void)?

    @State private var showingScanner = false
    @State private var pairingLinkInput = ""
    @State private var manualHost = ""
    @State private var manualPort = String(ClipConstants.defaultPort)
    @State private var manualToken = ""
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.accentColor)
                    Text("Pair with Your Mac")
                        .font(.title3.weight(.semibold))
                    Text("Open Clippy on your Mac → Settings → Pair iPhone, then scan the QR code or paste the pairing link.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button {
                        errorMessage = nil
                        showingScanner = true
                    } label: {
                        Label("Scan QR Code", systemImage: "camera")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(syncClient.isPairing)
                }
                .padding(.vertical, 8)
            }

            Section("Paste Pairing Link (Wi-Fi or Tailscale)") {
                TextField("clippy://pair?…", text: $pairingLinkInput, axis: .vertical)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(2...4)

                HStack {
                    Button {
                        if let text = UIPasteboard.general.string {
                            pairingLinkInput = text
                        }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                    Spacer()
                    Button("Connect") {
                        pairFromURI(pairingLinkInput)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pairingLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || syncClient.isPairing)
                }
            }

            Section("Manual Entry") {
                TextField("Mac IP or Tailscale (e.g. 100.x.y.z)", text: $manualHost)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Port", text: $manualPort)
                    .keyboardType(.numberPad)
                TextField("256-bit Pairing Token (base64url)", text: $manualToken)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Pair Manually") {
                    pairManually()
                }
                .disabled(manualHost.isEmpty || manualToken.isEmpty || syncClient.isPairing)
            }

            if syncClient.isPairing {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Completing encrypted TLS handshake…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Pair Mac")
        .sheet(isPresented: $showingScanner) {
            QRScannerSheet { code in
                pairFromURI(code)
            }
        }
    }

    private func pairFromURI(_ raw: String) {
        guard let payload = PairingPayload.parse(from: raw) else {
            errorMessage = "Invalid pairing link or QR code. Generate a new QR code on your Mac."
            return
        }
        errorMessage = nil
        Task {
            do {
                try await syncClient.pair(using: payload)
                onPaired?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func pairManually() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(manualPort.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 else {
            errorMessage = "Enter a valid port number."
            return
        }
        guard let token = Data(base64URLEncoded: manualToken.trimmingCharacters(in: .whitespacesAndNewlines)),
              token.count == ClipConstants.pairingTokenByteCount else {
            errorMessage = "Invalid pairing token format."
            return
        }
        errorMessage = nil
        let payload = PairingPayload(token: token, port: port, hosts: [host], hostName: host)
        Task {
            do {
                try await syncClient.pair(using: payload)
                onPaired?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
