import Foundation
import Network

enum SyncPacketType: UInt8, Sendable {
    // Handshake & Auth
    case authChallenge = 1
    case pairRequest = 2
    case pairApproved = 3
    case deviceAuth = 4
    case authResult = 5

    // Sync
    case syncRequest = 10
    case syncDelta = 11
    case itemUpsert = 12
    case itemDelete = 13
    case imageRequest = 14
    case imageResponse = 15

    // Diagnostics / Keepalive
    case ping = 20
    case pong = 21
    case error = 250
}

enum SyncError: LocalizedError, Sendable {
    case connectionClosed
    case connectionFailed(String)
    case timedOut
    case invalidPacket(String)
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .connectionClosed:
            return "Connection was closed."
        case .connectionFailed(let reason):
            return reason
        case .timedOut:
            return "Connection timed out."
        case .invalidPacket(let reason):
            return "Protocol error: \(reason)"
        case .encodingFailed:
            return "Failed to encode sync message."
        }
    }
}

enum SyncCodec {
    static func encodePacket(type: SyncPacketType, payload: Data = Data()) throws -> Data {
        guard payload.count <= ClipConstants.maxPayloadSize else {
            throw SyncError.invalidPacket("Payload too large (\(payload.count) bytes).")
        }
        var packet = Data(capacity: ClipConstants.headerSize + payload.count)
        packet.append(type.rawValue)
        let lengthBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: lengthBE) { packet.append(contentsOf: $0) }
        packet.append(payload)
        return packet
    }

    static func encodeJSON<T: Encodable>(type: SyncPacketType, value: T) throws -> Data {
        let json = try JSONEncoder.clippy.encode(value)
        return try encodePacket(type: type, payload: json)
    }

    static func decodeJSON<T: Decodable>(_ type: T.Type, from payload: Data) throws -> T {
        try JSONDecoder.clippy.decode(type, from: payload)
    }

    /// Packs a JSON metadata frame followed by raw binary bytes: `[4-byte jsonLen BE][json][binary]`.
    static func encodeCompound<T: Encodable>(type: SyncPacketType, meta: T, binary: Data) throws -> Data {
        let metaData = try JSONEncoder.clippy.encode(meta)
        var payload = Data(capacity: 4 + metaData.count + binary.count)
        let metaLenBE = UInt32(metaData.count).bigEndian
        withUnsafeBytes(of: metaLenBE) { payload.append(contentsOf: $0) }
        payload.append(metaData)
        payload.append(binary)
        return try encodePacket(type: type, payload: payload)
    }

    static func decodeCompound<T: Decodable>(_ metaType: T.Type, from payload: Data) throws -> (meta: T, binary: Data) {
        guard payload.count >= 4 else {
            throw SyncError.invalidPacket("Compound frame shorter than 4 bytes.")
        }
        let s = payload.startIndex
        let metaLen = Int(
            (UInt32(payload[s]) << 24)
            | (UInt32(payload[s + 1]) << 16)
            | (UInt32(payload[s + 2]) << 8)
            | UInt32(payload[s + 3])
        )
        guard metaLen >= 0, payload.count >= 4 + metaLen else {
            throw SyncError.invalidPacket("Compound metadata length out of bounds.")
        }
        let metaSlice = payload[(s + 4)..<(s + 4 + metaLen)]
        let binarySlice = payload[(s + 4 + metaLen)..<payload.endIndex]
        let meta = try JSONDecoder.clippy.decode(metaType, from: Data(metaSlice))
        return (meta, Data(binarySlice))
    }

    static func readHeader(_ header: Data) throws -> (type: SyncPacketType, length: Int) {
        guard header.count == ClipConstants.headerSize else {
            throw SyncError.invalidPacket("Invalid header length \(header.count).")
        }
        let s = header.startIndex
        guard let type = SyncPacketType(rawValue: header[s]) else {
            throw SyncError.invalidPacket("Unknown packet type \(header[s]).")
        }
        let length = Int(
            (UInt32(header[s + 1]) << 24)
            | (UInt32(header[s + 2]) << 16)
            | (UInt32(header[s + 3]) << 8)
            | UInt32(header[s + 4])
        )
        guard length >= 0, length <= ClipConstants.maxPayloadSize else {
            throw SyncError.invalidPacket("Payload length \(length) exceeds maximum.")
        }
        return (type, length)
    }
}

/// Buffered exact-length async packet reader over `NWConnection`.
final class FramedStreamReader: @unchecked Sendable {
    private let connection: NWConnection
    private let lock = NSLock()
    private var buffer = Data()
    private var cursor = 0

    init(connection: NWConnection) {
        self.connection = connection
    }

    func readPacket() async throws -> (type: SyncPacketType, payload: Data) {
        let header = try await readExact(ClipConstants.headerSize)
        let (type, length) = try SyncCodec.readHeader(header)
        let payload = try await readExact(length)
        return (type, payload)
    }

    func readExact(_ count: Int) async throws -> Data {
        if count == 0 {
            return Data()
        }
        while true {
            if let slice = takeBuffered(count) {
                return slice
            }
            let chunk = try await receiveChunk()
            append(chunk)
        }
    }

    private func takeBuffered(_ count: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let available = buffer.count - cursor
        guard available >= count else { return nil }
        let start = buffer.startIndex + cursor
        let end = start + count
        let slice = Data(buffer[start..<end])
        cursor += count

        if cursor == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            cursor = 0
        } else if cursor > 65_536 && cursor > buffer.count / 2 {
            buffer.removeFirst(cursor)
            cursor = 0
        }
        return slice
    }

    private func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
    }

    private func receiveChunk() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: SyncError.connectionFailed(error.localizedDescription))
                    return
                }
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                    return
                }
                if isComplete {
                    continuation.resume(throwing: SyncError.connectionClosed)
                    return
                }
                continuation.resume(throwing: SyncError.connectionClosed)
            }
        }
    }
}

enum SyncTransport {
    /// Sends data and awaits `.contentProcessed` so critical frames (e.g. `pairApproved`)
    /// are flushed before the connection is closed.
    static func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: SyncError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    static func sendFireAndForget(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    static func waitForReady(
        connection: NWConnection,
        queue: DispatchQueue,
        timeoutSeconds: TimeInterval
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let stateLock = NSLock()
            var didResume = false

            let finish: (Result<Void, Error>) -> Void = { result in
                stateLock.lock()
                guard !didResume else {
                    stateLock.unlock()
                    return
                }
                didResume = true
                stateLock.unlock()
                continuation.resume(with: result)
            }

            let timeoutWork = DispatchWorkItem {
                connection.cancel()
                finish(.failure(SyncError.timedOut))
            }
            queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWork)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timeoutWork.cancel()
                    finish(.success(()))
                case .failed(let error):
                    timeoutWork.cancel()
                    finish(.failure(SyncError.connectionFailed(error.localizedDescription)))
                case .cancelled:
                    timeoutWork.cancel()
                    finish(.failure(SyncError.connectionClosed))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }
}
