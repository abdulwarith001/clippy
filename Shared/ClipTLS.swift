import CryptoKit
import Foundation
import Network
import Security

enum ClipAuthMode: Sendable {
    case pairing(token: Data, deviceName: String)
    case device(PairedCredential)
}

/// Native TLS 1.2 ECDHE-PSK (ChaCha20-Poly1305) transport with domain-separated
/// 256-bit one-time QR pairing tokens, permanent per-device 256-bit keys, and
/// app-layer HMAC-SHA256 challenge-response binding every session to its exact key.
enum ClipTLS {
    static let pairingIdentity = "clippy.pair.v1"

    static func makeServerParameters(pairingToken: Data?, pairedDevices: [PairedCredential]) -> NWParameters {
        let (params, secOptions) = baseTLSParameters()

        if let pairingToken, pairingToken.count == ClipConstants.pairingTokenByteCount {
            addPSK(key: derivePairingPSK(from: pairingToken), identity: pairingIdentity, to: secOptions)
        }
        for device in pairedDevices where device.key.count == ClipConstants.deviceKeyByteCount {
            addPSK(key: device.key, identity: device.tlsIdentity, to: secOptions)
        }

        return params
    }

    static func makeClientParameters(authMode: ClipAuthMode) -> NWParameters {
        let (params, secOptions) = baseTLSParameters()

        switch authMode {
        case .pairing(let token, _):
            addPSK(key: derivePairingPSK(from: token), identity: pairingIdentity, to: secOptions)
        case .device(let credential):
            addPSK(key: credential.key, identity: credential.tlsIdentity, to: secOptions)
        }

        return params
    }

    static func derivePairingPSK(from token: Data) -> Data {
        var input = Data("clippy.tls.pair.v1:".utf8)
        input.append(token)
        return Data(SHA256.hash(data: input))
    }

    static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed with status \(status)")
        return Data(bytes)
    }

    static func generatePairingToken() -> Data {
        randomBytes(count: ClipConstants.pairingTokenByteCount)
    }

    static func generateDeviceKey() -> Data {
        randomBytes(count: ClipConstants.deviceKeyByteCount)
    }

    static func generateChallenge() -> Data {
        randomBytes(count: ClipConstants.challengeByteCount)
    }

    /// Computes HMAC-SHA256 proof binding a pairing request strictly to the active one-time pairing token.
    static func computePairProof(pairingToken: Data, challenge: Data, deviceName: String) -> Data {
        let key = SymmetricKey(data: derivePairingPSK(from: pairingToken))
        var message = Data("clippy.proof.pair.v1:".utf8)
        message.append(challenge)
        message.append(Data(":".utf8))
        message.append(Data(deviceName.utf8))
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
    }

    /// Computes HMAC-SHA256 proof binding a device reconnect strictly to that device's 256-bit key.
    static func computeDeviceProof(deviceKey: Data, challenge: Data, deviceID: String) -> Data {
        let key = SymmetricKey(data: deviceKey)
        var message = Data("clippy.proof.dev.v1:".utf8)
        message.append(challenge)
        message.append(Data(":".utf8))
        message.append(Data(deviceID.utf8))
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
    }

    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        constantTimeEquals(Data(lhs.utf8), Data(rhs.utf8))
    }

    private static func baseTLSParameters() -> (NWParameters, sec_protocol_options_t) {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true

        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(
            secOptions,
            tls_ciphersuite_t(rawValue: UInt16(TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256))!
        )

        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        parameters.includePeerToPeer = true
        parameters.allowLocalEndpointReuse = true
        return (parameters, secOptions)
    }

    private static func addPSK(key: Data, identity: String, to secOptions: sec_protocol_options_t) {
        let keyDispatch = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let idDispatch = Data(identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(
            secOptions,
            keyDispatch as __DispatchData,
            idDispatch as __DispatchData
        )
    }
}
