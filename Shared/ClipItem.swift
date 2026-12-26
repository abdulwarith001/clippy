import CryptoKit
import Foundation

enum ClipConstants {
    static let bonjourServiceType = "_clippy._tcp."
    static let defaultPort: UInt16 = 5920
    static let protocolVersion: UInt8 = 1
    static let pairingTokenByteCount = 32
    static let deviceKeyByteCount = 32
    static let challengeByteCount = 32
    static let pairingTokenLifetimeSeconds: TimeInterval = 300
    static let retentionSeconds: TimeInterval = 7 * 24 * 60 * 60
    static let maxPayloadSize = 25 * 1024 * 1024
    static let maxImageBytes = 20 * 1024 * 1024
    static let maxImageDimension = 2560
    static let headerSize = 5
    static let urlScheme = "clippy"
    static let appSupportFolderName = "Clippy"
}

enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text
    case url
    case image

    var displayName: String {
        switch self {
        case .text: return "Text"
        case .url: return "Links"
        case .image: return "Images"
        }
    }
}

enum ClipSourceDevice: String, Codable, Sendable {
    case mac
    case iphone

    var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .iphone: return "iPhone"
        }
    }
}

struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var kind: ClipKind
    var createdAt: Date
    var updatedAt: Date
    var textContent: String?
    var imageFilename: String?
    var imageWidth: Int?
    var imageHeight: Int?
    var byteSize: Int
    var contentHash: String
    var sourceDevice: ClipSourceDevice
    var sourceAppName: String?
    var isPinned: Bool
    var isDeleted: Bool

    init(
        id: UUID = UUID(),
        kind: ClipKind,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        textContent: String? = nil,
        imageFilename: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        byteSize: Int,
        contentHash: String,
        sourceDevice: ClipSourceDevice,
        sourceAppName: String? = nil,
        isPinned: Bool = false,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.textContent = textContent
        self.imageFilename = imageFilename
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.byteSize = byteSize
        self.contentHash = contentHash
        self.sourceDevice = sourceDevice
        self.sourceAppName = sourceAppName
        self.isPinned = isPinned
        self.isDeleted = isDeleted
    }

    var previewText: String {
        if let text = textContent, !text.isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count <= 280 {
                return trimmed
            }
            return String(trimmed.prefix(280)) + "…"
        }
        if kind == .image {
            if let w = imageWidth, let h = imageHeight {
                return "Image (\(w)×\(h))"
            }
            return "Image"
        }
        return ""
    }

    var validURL: URL? {
        guard kind == .url, let text = textContent?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            return nil
        }
        return url
    }

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    static func detectTextKind(_ text: String) -> ClipKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              host.contains(".") || host == "localhost" else {
            return .text
        }
        return .url
    }
}

struct PairedCredential: Codable, Equatable, Sendable {
    let deviceID: String
    let key: Data

    var tlsIdentity: String {
        "clippy.dev:\(deviceID)"
    }
}

/// One-time QR / deep-link pairing payload (`clippy://pair?v=1&t=...&p=...&h=...&n=...`).
struct PairingPayload: Equatable, Sendable {
    let version: UInt8
    let token: Data
    let port: UInt16
    let hosts: [String]
    let hostName: String

    init(
        version: UInt8 = ClipConstants.protocolVersion,
        token: Data,
        port: UInt16 = ClipConstants.defaultPort,
        hosts: [String],
        hostName: String
    ) {
        self.version = version
        self.token = token
        self.port = port
        self.hosts = hosts
        self.hostName = hostName
    }

    var uriString: String {
        var components = URLComponents()
        components.scheme = ClipConstants.urlScheme
        components.host = "pair"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "v", value: String(version)),
            URLQueryItem(name: "t", value: token.base64URLEncodedString()),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "n", value: hostName)
        ]
        for host in hosts where !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "h", value: host))
        }
        components.queryItems = items
        return components.string ?? ""
    }

    static func parse(from raw: String) -> PairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == ClipConstants.urlScheme,
              components.host?.lowercased() == "pair",
              let items = components.queryItems else {
            return nil
        }

        let versionRaw = items.first(where: { $0.name == "v" })?.value ?? "1"
        guard let version = UInt8(versionRaw), version == ClipConstants.protocolVersion else {
            return nil
        }
        guard let tokenB64 = items.first(where: { $0.name == "t" })?.value,
              let token = Data(base64URLEncoded: tokenB64),
              token.count == ClipConstants.pairingTokenByteCount else {
            return nil
        }
        let portRaw = items.first(where: { $0.name == "p" })?.value ?? String(ClipConstants.defaultPort)
        guard let port = UInt16(portRaw), port > 0 else {
            return nil
        }
        let hosts = items
            .filter { $0.name == "h" }
            .compactMap { $0.value?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hostName = items.first(where: { $0.name == "n" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PairingPayload(
            version: version,
            token: token,
            port: port,
            hosts: hosts,
            hostName: (hostName?.isEmpty == false) ? hostName! : "Mac"
        )
    }
}

// MARK: - Sync JSON Payloads

struct AuthChallengePayload: Codable, Sendable {
    let protocolVersion: UInt8
    let challenge: Data
    let hostName: String
}

struct PairRequestPayload: Codable, Sendable {
    let deviceName: String
    let proof: Data
}

struct PairApprovedPayload: Codable, Sendable {
    let deviceID: String
    let deviceKey: Data
    let hostName: String

    var credential: PairedCredential {
        PairedCredential(deviceID: deviceID, key: deviceKey)
    }
}

struct DeviceAuthPayload: Codable, Sendable {
    let deviceID: String
    let proof: Data
}

struct AuthResultPayload: Codable, Sendable {
    let ok: Bool
    let message: String?
    let hostName: String?
}

struct SyncRequestPayload: Codable, Sendable {
    let knownDigests: [String: Date] // UUID string -> updatedAt
}

struct SyncDeltaPayload: Codable, Sendable {
    let items: [ClipItem]
    let neededItemIDs: [UUID]
    let neededImageIDs: [UUID]
}

struct ItemUpsertPayload: Codable, Sendable {
    let item: ClipItem
    let hasInlineImage: Bool
}

struct ItemDeletePayload: Codable, Sendable {
    let id: UUID
    let updatedAt: Date
}

struct ImageRequestPayload: Codable, Sendable {
    let itemID: UUID
}

struct ImageMetaPayload: Codable, Sendable {
    let itemID: UUID
    let filename: String
    let found: Bool
    let byteCount: Int
}

struct SyncErrorPayload: Codable, Sendable {
    let message: String
}

// MARK: - Data Base64URL Helpers

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        self.init(base64Encoded: base64)
    }
}

extension JSONEncoder {
    static let clippy: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }()
}

extension JSONDecoder {
    static let clippy: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()
}

extension Date {
    func compactRelativeString(relativeTo now: Date = Date()) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(self)))
        if seconds < 45 {
            return "Just now"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}
