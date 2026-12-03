import CryptoKit
import Foundation
import Network
import Security

/// Matches the Mac app's authenticated TLS-PSK transport configuration.
enum MusicDeckTransportSecurity {
    static let keyLength = 32
    private static let pskIdentity = Data("musicdeck-local-v3".utf8)
    // TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256 (RFC 7905).
    private static let cipherSuite = tls_ciphersuite_t(rawValue: 0xCCAC)!

    static func discoveryID(for secret: Data) -> String {
        let digest = Data(SHA256.hash(data: secret))
        return String(urlSafeBase64(digest).prefix(16))
    }

    private static func urlSafeBase64(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeURLSafeBase64(_ value: String) -> Data? {
        let base64 = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.count == keyLength else { return nil }
        return data
    }

    static func parameters(secret: Data, tcp: NWProtocolTCP.Options) -> NWParameters {
        precondition(secret.count == keyLength)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, cipherSuite)
        let key = secret.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t
        let identity = pskIdentity.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, key, identity)
        return NWParameters(tls: tls, tcp: tcp)
    }
}
