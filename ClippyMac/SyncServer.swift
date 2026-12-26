import Foundation
import Network
import Observation

struct PairedDeviceRecord: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let key: Data
    let pairedAt: Date
    var lastSeenAt: Date?

    var credential: PairedCredential {
        PairedCredential(deviceID: id, key: key)
    }
}

private struct ConnectedClientSession {
    let sessionID: UUID
    let deviceID: String
    let deviceName: String
    let connection: NWConnection
}

/// Ensures replacement listener starts only after the previous listener finishes cancelling.
private final class ListenerCancelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didFire = false
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    func fire() {
        lock.lock()
        guard !didFire else {
            lock.unlock()
            return
        }
        didFire = true
        lock.unlock()
        Task { @MainActor in
            self.action()
        }
    }
}

@MainActor
@Observable
final class SyncServer {
    private static let keychainService = "com.clippy.mac.pairedDevices"
    private static let keychainAccount = "devices.v1"
    private static let maxFailedAttempts = 5

    private(set) var isListening = false
    private(set) var statusMessage = "Starting…"
    private(set) var lastError: String?
    private(set) var pairedDevices: [PairedDeviceRecord] = []
    private(set) var connectedDeviceNames: [String] = []
    private(set) var pairingToken: Data = Data()
    private(set) var pairingTokenExpiresAt: Date = Date()
    private(set) var failedAuthAttempts = 0
    private(set) var lockoutUntil: Date?
    private(set) var localAddresses: [NetworkAddressHelper.LocalAddress] = []

    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var listenerGeneration: UInt64 = 0
    @ObservationIgnored private var activeSessions: [UUID: ConnectedClientSession] = [:]
    @ObservationIgnored private var tokenRotationTask: Task<Void, Never>?
    private let networkQueue = DispatchQueue(label: "com.clippy.mac.sync.server", qos: .userInitiated)

    init(store: ClipStore) {
        self.store = store
        self.pairedDevices = Self.loadPairedDevices()
        self.localAddresses = NetworkAddressHelper.localIPv4Addresses()
        self.pairingToken = ClipTLS.generatePairingToken()
        self.pairingTokenExpiresAt = Date().addingTimeInterval(ClipConstants.pairingTokenLifetimeSeconds)
    }

    var isLockedOut: Bool {
        if let lockoutUntil, lockoutUntil > Date() { return true }
        return false
    }

    var pairingPayload: PairingPayload {
        let hostName = Host.current().localizedName ?? "Mac"
        let hosts = localAddresses.map(\.ip)
        return PairingPayload(
            token: pairingToken,
            port: ClipConstants.defaultPort,
            hosts: hosts,
            hostName: hostName
        )
    }

    var pairingURI: String {
        pairingPayload.uriString
    }

    func refreshAddresses() {
        localAddresses = NetworkAddressHelper.localIPv4Addresses()
    }

    func start() {
        refreshAddresses()
        restartListenerKeepingActiveSessions()
        scheduleTokenRotation()
    }

    func stop() {
        tokenRotationTask?.cancel()
        tokenRotationTask = nil
        disconnectAllSessions()
        stopListenerOnly()
    }

    func regeneratePairingToken(resetLockout: Bool = false) {
        refreshAddresses()
        pairingToken = ClipTLS.generatePairingToken()
        pairingTokenExpiresAt = Date().addingTimeInterval(ClipConstants.pairingTokenLifetimeSeconds)
        if resetLockout {
            failedAuthAttempts = 0
            lockoutUntil = nil
        }
        restartListenerKeepingActiveSessions()
        scheduleTokenRotation()
    }

    func revokeDevice(_ device: PairedDeviceRecord) {
        pairedDevices.removeAll(where: { $0.id == device.id })
        Self.savePairedDevices(pairedDevices)

        let stale = activeSessions.values.filter { $0.deviceID == device.id }
        for session in stale {
            activeSessions.removeValue(forKey: session.sessionID)
            session.connection.cancel()
        }
        refreshConnectedNames()
        restartListenerKeepingActiveSessions()
    }

    func broadcastUpsert(_ item: ClipItem, imageData: Data?) {
        guard !activeSessions.isEmpty else { return }
        let inlineData = (item.kind == .image && (imageData?.count ?? 0) <= ClipConstants.maxImageBytes) ? imageData : nil
        let meta = ItemUpsertPayload(item: item, hasInlineImage: inlineData != nil)
        guard let packet = try? SyncCodec.encodeCompound(type: .itemUpsert, meta: meta, binary: inlineData ?? Data()) else {
            return
        }
        for session in activeSessions.values {
            SyncTransport.sendFireAndForget(packet, on: session.connection)
        }
    }

    func broadcastDelete(id: UUID, updatedAt: Date) {
        guard !activeSessions.isEmpty else { return }
        let payload = ItemDeletePayload(id: id, updatedAt: updatedAt)
        guard let packet = try? SyncCodec.encodeJSON(type: .itemDelete, value: payload) else {
            return
        }
        for session in activeSessions.values {
            SyncTransport.sendFireAndForget(packet, on: session.connection)
        }
    }

    // MARK: - Listener Lifecycle

    private func scheduleTokenRotation() {
        tokenRotationTask?.cancel()
        tokenRotationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(ClipConstants.pairingTokenLifetimeSeconds))
            guard let self, !Task.isCancelled else { return }
            self.regeneratePairingToken()
        }
    }

    private func restartListenerKeepingActiveSessions() {
        listenerGeneration &+= 1
        let generation = listenerGeneration
        let oldListener = listener
        listener = nil
        isListening = false

        let launch: @MainActor () -> Void = { [weak self] in
            guard let self, self.listenerGeneration == generation else { return }
            self.startNewListener(generation: generation)
        }

        if let oldListener {
            let gate = ListenerCancelGate(launch)
            oldListener.stateUpdateHandler = { state in
                if case .cancelled = state {
                    gate.fire()
                }
            }
            oldListener.cancel()
            networkQueue.asyncAfter(deadline: .now() + 0.4) {
                gate.fire()
            }
        } else {
            launch()
        }
    }

    private func startNewListener(generation: UInt64) {
        do {
            let params = ClipTLS.makeServerParameters(
                pairingToken: pairingToken,
                pairedDevices: pairedDevices.map(\.credential)
            )
            let port = NWEndpoint.Port(rawValue: ClipConstants.defaultPort) ?? .any
            let nwListener = try NWListener(using: params, on: port)
            let hostName = Host.current().localizedName ?? "Mac"
            nwListener.service = NWListener.Service(name: hostName, type: ClipConstants.bonjourServiceType)

            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, self.listenerGeneration == generation else { return }
                    switch state {
                    case .ready:
                        self.isListening = true
                        self.lastError = nil
                        if !self.isLockedOut {
                            self.statusMessage = self.activeSessions.isEmpty
                                ? "Listening on port \(ClipConstants.defaultPort)"
                                : "Connected (\(self.activeSessions.count))"
                        }
                    case .failed(let error):
                        self.isListening = false
                        self.lastError = error.localizedDescription
                        self.statusMessage = "Sync server error"
                    case .cancelled:
                        self.isListening = false
                    default:
                        break
                    }
                }
            }

            nwListener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    guard let self, self.listenerGeneration == generation else {
                        connection.cancel()
                        return
                    }
                    self.handleIncomingConnection(connection)
                }
            }

            listener = nwListener
            nwListener.start(queue: networkQueue)
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not start sync server"
        }
    }

    private func stopListenerOnly() {
        listenerGeneration &+= 1
        listener?.cancel()
        listener = nil
        isListening = false
    }

    private func disconnectAllSessions() {
        for session in activeSessions.values {
            session.connection.cancel()
        }
        activeSessions.removeAll()
        refreshConnectedNames()
    }

    private func refreshConnectedNames() {
        connectedDeviceNames = activeSessions.values.map(\.deviceName).sorted()
        if isListening && !isLockedOut {
            statusMessage = activeSessions.isEmpty
                ? "Listening on port \(ClipConstants.defaultPort)"
                : "Connected (\(activeSessions.count))"
        }
    }

    // MARK: - Connection & HMAC Challenge-Response Auth

    private func handleIncomingConnection(_ connection: NWConnection) {
        if let lockoutUntil, lockoutUntil > Date() {
            let secs = max(1, Int(lockoutUntil.timeIntervalSinceNow.rounded(.up)))
            statusMessage = "Locked out (\(secs)s) after failed attempts"
            connection.cancel()
            return
        }

        let sessionID = UUID()
        let activeToken = pairingToken
        let activeTokenExpiry = pairingTokenExpiresAt
        let devicesSnapshot = pairedDevices
        let hostName = Host.current().localizedName ?? "Mac"
        let clientQueue = DispatchQueue(label: "com.clippy.mac.client.\(sessionID.uuidString)", qos: .userInitiated)

        Task.detached(priority: .userInitiated) { [weak self] in
            let reader = FramedStreamReader(connection: connection)
            defer {
                Task { @MainActor [weak self] in
                    self?.removeSession(sessionID)
                }
            }

            do {
                try await SyncTransport.waitForReady(connection: connection, queue: clientQueue, timeoutSeconds: 8.0)

                // Always send a fresh random 32-byte challenge to bind app-layer auth to the exact secret key.
                let challenge = ClipTLS.generateChallenge()
                let challengePacket = try SyncCodec.encodeJSON(
                    type: .authChallenge,
                    value: AuthChallengePayload(
                        protocolVersion: ClipConstants.protocolVersion,
                        challenge: challenge,
                        hostName: hostName
                    )
                )
                try await SyncTransport.send(challengePacket, on: connection)

                let (authType, authPayload) = try await reader.readPacket()
                let authenticatedDeviceID: String
                let authenticatedDeviceName: String

                switch authType {
                case .pairRequest:
                    let req = try SyncCodec.decodeJSON(PairRequestPayload.self, from: authPayload)
                    let expectedProof = ClipTLS.computePairProof(
                        pairingToken: activeToken,
                        challenge: challenge,
                        deviceName: req.deviceName
                    )
                    guard Date() <= activeTokenExpiry,
                          ClipTLS.constantTimeEquals(req.proof, expectedProof) else {
                        let fail = try SyncCodec.encodeJSON(
                            type: .authResult,
                            value: AuthResultPayload(ok: false, message: "Pairing QR expired or invalid. Generate a new QR on your Mac.", hostName: nil)
                        )
                        try? await SyncTransport.send(fail, on: connection)
                        connection.cancel()
                        await self?.recordAuthFailure(context: "Invalid or expired pairing token")
                        return
                    }

                    let cleanName = req.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let newRecord = PairedDeviceRecord(
                        id: UUID().uuidString,
                        name: cleanName.isEmpty ? "iPhone" : cleanName,
                        key: ClipTLS.generateDeviceKey(),
                        pairedAt: Date(),
                        lastSeenAt: Date()
                    )
                    await self?.registerPairedDevice(newRecord)

                    let approved = try SyncCodec.encodeJSON(
                        type: .pairApproved,
                        value: PairApprovedPayload(
                            deviceID: newRecord.id,
                            deviceKey: newRecord.key,
                            hostName: hostName
                        )
                    )
                    // Explicitly await send completion so the client always receives its 256-bit key before close.
                    try await SyncTransport.send(approved, on: connection)
                    connection.cancel()
                    return

                case .deviceAuth:
                    let req = try SyncCodec.decodeJSON(DeviceAuthPayload.self, from: authPayload)
                    guard let matched = devicesSnapshot.first(where: { ClipTLS.constantTimeEquals($0.id, req.deviceID) }) else {
                        let fail = try SyncCodec.encodeJSON(
                            type: .authResult,
                            value: AuthResultPayload(ok: false, message: "Device is not paired. Scan the QR code on your Mac.", hostName: nil)
                        )
                        try? await SyncTransport.send(fail, on: connection)
                        connection.cancel()
                        await self?.recordAuthFailure(context: "Unrecognized paired device")
                        return
                    }
                    let expectedProof = ClipTLS.computeDeviceProof(
                        deviceKey: matched.key,
                        challenge: challenge,
                        deviceID: matched.id
                    )
                    guard ClipTLS.constantTimeEquals(req.proof, expectedProof) else {
                        let fail = try SyncCodec.encodeJSON(
                            type: .authResult,
                            value: AuthResultPayload(ok: false, message: "Authentication proof failed.", hostName: nil)
                        )
                        try? await SyncTransport.send(fail, on: connection)
                        connection.cancel()
                        await self?.recordAuthFailure(context: "Invalid device HMAC proof")
                        return
                    }
                    authenticatedDeviceID = matched.id
                    authenticatedDeviceName = matched.name
                    await self?.recordAuthSuccess(deviceID: matched.id)

                    let ok = try SyncCodec.encodeJSON(
                        type: .authResult,
                        value: AuthResultPayload(ok: true, message: nil, hostName: hostName)
                    )
                    try await SyncTransport.send(ok, on: connection)

                default:
                    connection.cancel()
                    return
                }

                await self?.registerActiveSession(
                    ConnectedClientSession(
                        sessionID: sessionID,
                        deviceID: authenticatedDeviceID,
                        deviceName: authenticatedDeviceName,
                        connection: connection
                    )
                )

                while !Task.isCancelled {
                    let (type, payload) = try await reader.readPacket()
                    guard let self else { break }
                    try await self.handleAuthenticatedPacket(type: type, payload: payload, on: connection)
                }
            } catch is CancellationError {
                connection.cancel()
            } catch let error as NWError {
                if case .tls = error {
                    await self?.recordAuthFailure(context: "Rejected invalid token or revoked key")
                }
                connection.cancel()
            } catch {
                connection.cancel()
            }
        }
    }

    private func handleAuthenticatedPacket(type: SyncPacketType, payload: Data, on connection: NWConnection) async throws {
        switch type {
        case .syncRequest:
            let req = try SyncCodec.decodeJSON(SyncRequestPayload.self, from: payload)
            let delta = store.computeDelta(for: req.knownDigests)
            let packet = try SyncCodec.encodeJSON(type: .syncDelta, value: delta)
            try await SyncTransport.send(packet, on: connection)

        case .itemUpsert:
            let (meta, binary) = try SyncCodec.decodeCompound(ItemUpsertPayload.self, from: payload)
            store.applyRemoteItem(meta.item, inlineImage: meta.hasInlineImage ? binary : nil)

        case .itemDelete:
            let del = try SyncCodec.decodeJSON(ItemDeletePayload.self, from: payload)
            store.applyRemoteDelete(id: del.id, updatedAt: del.updatedAt)

        case .imageRequest:
            let req = try SyncCodec.decodeJSON(ImageRequestPayload.self, from: payload)
            if let item = store.record(for: req.itemID),
               !item.isDeleted,
               let data = store.loadImageData(for: item) {
                let meta = ImageMetaPayload(
                    itemID: item.id,
                    filename: item.imageFilename ?? "\(item.id.uuidString).jpg",
                    found: true,
                    byteCount: data.count
                )
                let packet = try SyncCodec.encodeCompound(type: .imageResponse, meta: meta, binary: data)
                try await SyncTransport.send(packet, on: connection)
            } else {
                let meta = ImageMetaPayload(itemID: req.itemID, filename: "", found: false, byteCount: 0)
                let packet = try SyncCodec.encodeCompound(type: .imageResponse, meta: meta, binary: Data())
                try await SyncTransport.send(packet, on: connection)
            }

        case .ping:
            let pong = try SyncCodec.encodePacket(type: .pong)
            try await SyncTransport.send(pong, on: connection)

        default:
            break
        }
    }

    private func registerActiveSession(_ session: ConnectedClientSession) {
        activeSessions[session.sessionID] = session
        refreshConnectedNames()
    }

    private func removeSession(_ sessionID: UUID) {
        guard activeSessions.removeValue(forKey: sessionID) != nil else { return }
        refreshConnectedNames()
    }

    private func registerPairedDevice(_ record: PairedDeviceRecord) {
        pairedDevices.append(record)
        Self.savePairedDevices(pairedDevices)
        failedAuthAttempts = 0
        lockoutUntil = nil
        // Immediately rotate one-time token so the scanned QR cannot be reused.
        regeneratePairingToken()
    }

    private func recordAuthSuccess(deviceID: String) {
        failedAuthAttempts = 0
        lockoutUntil = nil
        if let idx = pairedDevices.firstIndex(where: { $0.id == deviceID }) {
            pairedDevices[idx].lastSeenAt = Date()
            Self.savePairedDevices(pairedDevices)
        }
    }

    private func recordAuthFailure(context: String) {
        failedAuthAttempts += 1
        if failedAuthAttempts >= Self.maxFailedAttempts {
            let over = failedAuthAttempts - Self.maxFailedAttempts
            let duration: TimeInterval = min(300, 30 * pow(2.0, Double(over)))
            lockoutUntil = Date().addingTimeInterval(duration)
            statusMessage = "Locked out for \(Int(duration))s"
            lastError = "Blocked repeated failed connection attempts."
        } else {
            let remaining = Self.maxFailedAttempts - failedAuthAttempts
            statusMessage = "\(context) (\(remaining) tries left)"
        }
    }

    // MARK: - Keychain Persistence

    private static func loadPairedDevices() -> [PairedDeviceRecord] {
        guard let data = try? ClipKeychain.loadData(service: keychainService, account: keychainAccount),
              let decoded = try? JSONDecoder.clippy.decode([PairedDeviceRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func savePairedDevices(_ devices: [PairedDeviceRecord]) {
        guard let data = try? JSONEncoder.clippy.encode(devices) else { return }
        try? ClipKeychain.saveData(data, service: keychainService, account: keychainAccount)
    }
}
