import Foundation

struct MusicDeckEndpoint: Codable, Equatable {
    let host: String
    let port: UInt16
    let displayName: String
    /// Windows版ホストの互換TCP接続を保存するためのフラグです。
    var usesPlainTCP: Bool = false
    var usesWindowsTLS: Bool = false
    var certificateFingerprint: String? = nil

    var key: String { "\(host.lowercased()):\(port)" }
}

struct MusicDeckScannedConnection: Equatable {
    let session: String?
    let pairingSessionID: String?
    let macCode: String?
    let expiresAt: Date?
    let endpoint: MusicDeckEndpoint?
    let pairingCode: String
    let transportSecret: Data
    let usesPlainTCP: Bool
    let usesWindowsTLS: Bool
    let certificateFingerprint: String?

    var requiresNearbyDiscovery: Bool { session != nil }
}

/// MusicDeckHost の Multipeer 広告から、QR セッションに対応する接続情報だけを取り出す。
struct MusicDeckNearbyAdvertisement: Equatable {
    let session: String
    let host: String?
    let port: UInt16?
    let supportsSecureNearby: Bool

    static func matching(
        session expectedSession: String,
        discoveryInfo: [String: String]?
    ) -> MusicDeckNearbyAdvertisement? {
        guard let discoveryInfo,
              discoveryInfo["session"] == expectedSession else {
            return nil
        }

        let host = nonEmpty(discoveryInfo["host"])
        let port = discoveryInfo["port"]
            .flatMap(UInt16.init)
            .flatMap { $0 > 0 ? $0 : nil }
        return MusicDeckNearbyAdvertisement(
            session: expectedSession,
            host: host,
            port: port,
            supportsSecureNearby: discoveryInfo["nearbySecure"] == "1"
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}

/// MusicDeckHost が生成する `musicdeck://connect` QR URL を読み取る。
