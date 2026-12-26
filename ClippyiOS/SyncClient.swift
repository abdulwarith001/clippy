import Foundation
import Network
import Observation
import UIKit

struct PairedMacConfig: Codable, Equatable, Sendable {
    var hostName: String
    var hosts: [String]
    var port: UInt16
}

enum SyncConnectionState: Equatable, Sendable {
    case unpaired
    case disconnected
    case connecting
    case synced(hostName: String)
    case failed(String)
}

@MainActor
@Observable
final class SyncClient {
    private static let macConfigDefaultsKey = "com.clippy.ios.pairedMacConfig.v1"
    private static let keychainService = "com.clippy.ios.credential"
    private static let keychainAccount = "mac.v1"

    private(set) var state: SyncConnectionState = .unpaired
    private(set) var pairedMac: PairedMacConfig?
    private(set) var discoveredEndpoints: [String: NWEndpoint] = [:]
    private(set) var lastSyncedAt: Date?
    private(set) var isPairing = false

    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored private var credential: PairedCredential?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    private let networkQueue = DispatchQueue(label: "com.clippy.ios.sync.client", qos: .userInitiated)
    private let bonjourQueue = DispatchQueue(label: "com.clippy.ios.bonjour", qos: .utility)

    init(store: ClipStore) {
        self.store = store
        self.pairedMac = Self.loadMacConfig()
        self.credential = Self.loadCredential()
        if pairedMac != nil && credential != nil {
            self.state = .disconnected
        } else {
            self.state = .unpaired
        }
    }

    var isPaired: Bool {
        pairedMac != nil && credential != nil
    }

    func startDiscoveryAndConnect() {
        startBonjourBrowser()
        if isPaired {
            connect()
        }
    }

    func stop() {
        stopBonjourBrowser()
        disconnect(keepState: true)
    }

    func updateHosts(_ hosts: [String], port: UInt16) {
        guard var config = pairedMac else { return }
        config.hosts = hosts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        config.port = port
        pairedMac = config
        Self.saveMacConfig(config)
        connect()
    }

    func unpair() {
        disconnect(keepState: false)
        pairedMac = nil
        credential = nil
        lastSyncedAt = nil
        UserDefaults.standard.removeObject(forKey: Self.macConfigDefaultsKey)
        ClipKeychain.delete(service: Self.keychainService, account: Self.keychainAccount)
        state = .unpaired
    }

    func pair(using payload: PairingPayload) async throws {
        isPairing = true
        defer { isPairing = false }

        let deviceName = UIDevice.current.name
        var candidates: [NWEndpoint] = []
        for host in payload.hosts {
            if let port = NWEndpoint.Port(rawValue: payload.port) {
                candidates.append(.hostPort(host: NWEndpoint.Host(host), port: port))
            }
        }
        // Fallback to any Bonjour-discovered Mac matching the hostName
        if let matched = discoveredEndpoints[payload.hostName] {
            candidates.append(matched)
        }
        guard !candidates.isEmpty else {
            throw SyncError.connectionFailed("No reachable Mac address found in pairing QR.")
        }

        var lastError: Error = SyncError.connectionFailed("Unable to reach Mac.")
        for endpoint in candidates {
            do {
                let approved = try await Self.performPairingHandshake(
                    endpoint: endpoint,
                    token: payload.token,
                    deviceName: deviceName
                )
                let newCredential = approved.credential
                let config = PairedMacConfig(
                    hostName: approved.hostName,
                    hosts: payload.hosts,
                    port: payload.port
                )
                Self.saveCredential(newCredential)
                Self.saveMacConfig(config)
                credential = newCredential
                pairedMac = config
                state = .disconnected
                connect()
                return
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func connect() {
        guard let config = pairedMac, let credential else {
            state = .unpaired
            return
        }
        disconnect(keepState: true)
        state = .connecting

        var candidates: [NWEndpoint] = []
        if let bonjour = discoveredEndpoints[config.hostName] {
            candidates.append(bonjour)
        }
        for host in config.hosts {
            if let port = NWEndpoint.Port(rawValue: config.port) {
                candidates.append(.hostPort(host: NWEndpoint.Host(host), port: port))
            }
        }
        guard !candidates.isEmpty else {
            state = .failed("Mac address not set. Update host in Settings.")
            return
        }

        let queue = networkQueue
        sessionTask = Task { [weak self] in
            guard let self else { return }
            var lastFailure = "Mac is offline or unreachable."

            for endpoint in candidates {
                guard !Task.isCancelled else { return }
                let params = ClipTLS.makeClientParameters(authMode: .device(credential))
                let conn = NWConnection(to: endpoint, using: params)
                self.connection = conn
                let reader = FramedStreamReader(connection: conn)

                do {
                    try await SyncTransport.waitForReady(connection: conn, queue: queue, timeoutSeconds: 5.0)
                    let (challengeType, challengeData) = try await reader.readPacket()
                    guard challengeType == .authChallenge else {
                        throw SyncError.invalidPacket("Expected auth challenge.")
                    }
                    let challenge = try SyncCodec.decodeJSON(AuthChallengePayload.self, from: challengeData)
                    let proof = ClipTLS.computeDeviceProof(
                        deviceKey: credential.key,
                        challenge: challenge.challenge,
                        deviceID: credential.deviceID
                    )
                    let authPacket = try SyncCodec.encodeJSON(
                        type: .deviceAuth,
                        value: DeviceAuthPayload(deviceID: credential.deviceID, proof: proof)
                    )
                    try await SyncTransport.send(authPacket, on: conn)

                    let (resType, resData) = try await reader.readPacket()
                    guard resType == .authResult else {
                        throw SyncError.invalidPacket("Expected auth result.")
                    }
                    let authResult = try SyncCodec.decodeJSON(AuthResultPayload.self, from: resData)
                    guard authResult.ok else {
                        let msg = authResult.message ?? "Device is no longer paired."
                        conn.cancel()
                        self.state = .failed(msg)
                        return
                    }

                    let resolvedName = authResult.hostName ?? config.hostName
                    self.state = .synced(hostName: resolvedName)
                    self.lastSyncedAt = Date()

                    // Trigger initial bidirectional delta sync.
                    let syncReq = try SyncCodec.encodeJSON(
                        type: .syncRequest,
                        value: SyncRequestPayload(knownDigests: self.store.knownDigests)
                    )
                    try await SyncTransport.send(syncReq, on: conn)

                    while !Task.isCancelled {
                        let (type, payload) = try await reader.readPacket()
                        try await self.handlePacket(type: type, payload: payload, on: conn)
                    }
                    return
                } catch is CancellationError {
                    conn.cancel()
                    return
                } catch {
                    conn.cancel()
                    lastFailure = error.localizedDescription
                }
            }

            if !Task.isCancelled {
                self.connection = nil
                self.state = .failed(lastFailure)
            }
        }
    }

    func disconnect(keepState: Bool = false) {
        sessionTask?.cancel()
        sessionTask = nil
        connection?.cancel()
        connection = nil
        if !keepState && isPaired {
            state = .disconnected
        }
    }

    func requestSyncNow() {
        guard let connection else {
            connect()
            return
        }
        Task {
            guard let packet = try? SyncCodec.encodeJSON(
                type: .syncRequest,
                value: SyncRequestPayload(knownDigests: store.knownDigests)
            ) else { return }
            try? await SyncTransport.send(packet, on: connection)
        }
    }

    func pushUpsert(_ item: ClipItem, imageData: Data?) {
        guard let connection else { return }
        let inlineData = (item.kind == .image && (imageData?.count ?? 0) <= ClipConstants.maxImageBytes) ? imageData : nil
        let meta = ItemUpsertPayload(item: item, hasInlineImage: inlineData != nil)
        guard let packet = try? SyncCodec.encodeCompound(type: .itemUpsert, meta: meta, binary: inlineData ?? Data()) else {
            return
        }
        SyncTransport.sendFireAndForget(packet, on: connection)
    }

    func pushDelete(id: UUID, updatedAt: Date) {
        guard let connection else { return }
        guard let packet = try? SyncCodec.encodeJSON(type: .itemDelete, value: ItemDeletePayload(id: id, updatedAt: updatedAt)) else {
            return
        }
        SyncTransport.sendFireAndForget(packet, on: connection)
    }

    // MARK: - Packet Handling

    private func handlePacket(type: SyncPacketType, payload: Data, on conn: NWConnection) async throws {
        switch type {
        case .syncDelta:
            let delta = try SyncCodec.decodeJSON(SyncDeltaPayload.self, from: payload)
            var imageIDsToRequest = Set(delta.neededImageIDs)
            for item in delta.items {
                store.applyRemoteItem(item)
                if !item.isDeleted && item.kind == .image && !store.hasImageFile(for: item) {
                    imageIDsToRequest.insert(item.id)
                }
            }
            // Send any items Mac is missing or has an older copy of.
            for id in delta.neededItemIDs {
                guard let record = store.record(for: id) else { continue }
                if record.isDeleted {
                    let delPacket = try SyncCodec.encodeJSON(
                        type: .itemDelete,
                        value: ItemDeletePayload(id: record.id, updatedAt: record.updatedAt)
                    )
                    try await SyncTransport.send(delPacket, on: conn)
                } else {
                    let imgData = record.kind == .image ? store.loadImageData(for: record) : nil
                    let meta = ItemUpsertPayload(item: record, hasInlineImage: imgData != nil)
                    let upsertPacket = try SyncCodec.encodeCompound(
                        type: .itemUpsert,
                        meta: meta,
                        binary: imgData ?? Data()
                    )
                    try await SyncTransport.send(upsertPacket, on: conn)
                }
            }
            // Fetch missing image files from Mac.
            for itemID in imageIDsToRequest {
                if let record = store.record(for: itemID), !record.isDeleted, !store.hasImageFile(for: record) {
                    let req = try SyncCodec.encodeJSON(type: .imageRequest, value: ImageRequestPayload(itemID: itemID))
                    try await SyncTransport.send(req, on: conn)
                }
            }
            lastSyncedAt = Date()

        case .itemUpsert:
            let (meta, binary) = try SyncCodec.decodeCompound(ItemUpsertPayload.self, from: payload)
            store.applyRemoteItem(meta.item, inlineImage: meta.hasInlineImage ? binary : nil)
            if !meta.item.isDeleted && meta.item.kind == .image && !store.hasImageFile(for: meta.item) {
                let req = try SyncCodec.encodeJSON(type: .imageRequest, value: ImageRequestPayload(itemID: meta.item.id))
                try await SyncTransport.send(req, on: conn)
            }
            lastSyncedAt = Date()

        case .itemDelete:
            let del = try SyncCodec.decodeJSON(ItemDeletePayload.self, from: payload)
            store.applyRemoteDelete(id: del.id, updatedAt: del.updatedAt)
            lastSyncedAt = Date()

        case .imageResponse:
            let (meta, binary) = try SyncCodec.decodeCompound(ImageMetaPayload.self, from: payload)
            if meta.found && !binary.isEmpty {
                store.saveRemoteImage(itemID: meta.itemID, filename: meta.filename, data: binary)
            }
            lastSyncedAt = Date()

        default:
            break
        }
    }

    // MARK: - Pairing Handshake

    private static func performPairingHandshake(
        endpoint: NWEndpoint,
        token: Data,
        deviceName: String
    ) async throws -> PairApprovedPayload {
        let queue = DispatchQueue(label: "com.clippy.ios.pair", qos: .userInitiated)
        let conn = NWConnection(to: endpoint, using: ClipTLS.makeClientParameters(authMode: .pairing(token: token, deviceName: deviceName)))
        let reader = FramedStreamReader(connection: conn)
        defer { conn.cancel() }

        try await SyncTransport.waitForReady(connection: conn, queue: queue, timeoutSeconds: 6.0)
        let (challengeType, challengeData) = try await reader.readPacket()
        guard challengeType == .authChallenge else {
            throw SyncError.invalidPacket("Unexpected handshake packet from Mac.")
        }
        let challenge = try SyncCodec.decodeJSON(AuthChallengePayload.self, from: challengeData)
        guard challenge.protocolVersion == ClipConstants.protocolVersion else {
            throw SyncError.connectionFailed("Mac and iPhone Clippy protocol versions do not match.")
        }

        let proof = ClipTLS.computePairProof(pairingToken: token, challenge: challenge.challenge, deviceName: deviceName)
        let reqPacket = try SyncCodec.encodeJSON(
            type: .pairRequest,
            value: PairRequestPayload(deviceName: deviceName, proof: proof)
        )
        try await SyncTransport.send(reqPacket, on: conn)

        let (respType, respData) = try await reader.readPacket()
        switch respType {
        case .pairApproved:
            return try SyncCodec.decodeJSON(PairApprovedPayload.self, from: respData)
        case .authResult:
            let res = try SyncCodec.decodeJSON(AuthResultPayload.self, from: respData)
            throw SyncError.connectionFailed(res.message ?? "Pairing rejected by Mac.")
        default:
            throw SyncError.invalidPacket("Unexpected response during pairing.")
        }
    }

    // MARK: - Bonjour Discovery

    private func startBonjourBrowser() {
        stopBonjourBrowser()
        let params = NWParameters()
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: ClipConstants.bonjourServiceType, domain: "local.")
        let nwBrowser = NWBrowser(for: descriptor, using: params)
        browser = nwBrowser

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            var map: [String: NWEndpoint] = [:]
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    map[name] = result.endpoint
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.discoveredEndpoints = map
                if self.isPaired && self.connection == nil {
                    self.connect()
                }
            }
        }
        nwBrowser.start(queue: bonjourQueue)
    }

    private func stopBonjourBrowser() {
        browser?.cancel()
        browser = nil
    }

    // MARK: - Persistence

    private static func loadMacConfig() -> PairedMacConfig? {
        guard let data = UserDefaults.standard.data(forKey: macConfigDefaultsKey) else { return nil }
        return try? JSONDecoder.clippy.decode(PairedMacConfig.self, from: data)
    }

    private static func saveMacConfig(_ config: PairedMacConfig) {
        guard let data = try? JSONEncoder.clippy.encode(config) else { return }
        UserDefaults.standard.set(data, forKey: macConfigDefaultsKey)
    }

    private static func loadCredential() -> PairedCredential? {
        guard let data = try? ClipKeychain.loadData(service: keychainService, account: keychainAccount) else {
            return nil
        }
        return try? JSONDecoder.clippy.decode(PairedCredential.self, from: data)
    }

    private static func saveCredential(_ credential: PairedCredential) {
        guard let data = try? JSONEncoder.clippy.encode(credential) else { return }
        try? ClipKeychain.saveData(data, service: keychainService, account: keychainAccount)
    }
}
