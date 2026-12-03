import Foundation

enum MusicDeckQRParser {
    private struct Candidate: Decodable {
        let host: String?
        let port: Int?
        let priority: Int?
        let interfaceDisplayName: String?
    }

    static func parse(_ raw: String) -> Result<MusicDeckScannedConnection, MusicDeckQRParseError> {
        guard let components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "musicdeck",
              components.host?.lowercased() == "connect" else {
            return .failure(.message("MusicDeck for Mac の接続QRを読み取ってください。"))
        }

        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        if let rawExpiry = value("expires"),
           let expiry = Double(rawExpiry), expiry <= Date().timeIntervalSince1970 {
            return .failure(.message("接続QRの有効期限が切れています。Mac側でQRを表示し直してください。"))
        }
        guard let rawSecret = value("psk"),
              let transportSecret = MusicDeckTransportSecurity.decodeURLSafeBase64(rawSecret) else {
            return .failure(.message("この接続QRは安全な通信に対応していません。Mac版を更新してください。"))
        }

        if items.contains(where: { $0.name == "session" }) {
            guard let session = value("session")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !session.isEmpty else {
                return .failure(.message("セッションIDが見つかりません。Mac 側でQRを表示し直してください。"))
            }
            guard session == MusicDeckTransportSecurity.discoveryID(for: transportSecret) else {
                return .failure(.message("接続QRの情報が一致しません。Mac 側でQRを表示し直してください。"))
            }
            guard let code = value("code"), !code.isEmpty else {
                return .failure(.message("認証情報が見つかりません。Mac 側でQRを表示し直してください。"))
            }
            return .success(MusicDeckScannedConnection(
                session: session,
                pairingSessionID: value("authSession"),
                macCode: value("macCode"),
                expiresAt: value("expires").flatMap { Double($0) }.map(Date.init(timeIntervalSince1970:)),
                endpoint: nil,
                pairingCode: code,
                transportSecret: transportSecret,
                usesPlainTCP: false,
                usesWindowsTLS: false,
                certificateFingerprint: nil
            ))
        }

        guard let code = value("code")?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            return .failure(.message("セッションIDが見つかりません。Mac 側でQRを表示し直してください。"))
        }
        guard let fallbackHost = value("host")?.trimmingCharacters(in: .whitespacesAndNewlines), !fallbackHost.isEmpty,
              let rawPort = value("port"), let fallbackPort = UInt16(rawPort), fallbackPort > 0 else {
            return .failure(.message("接続先情報が不正です。Mac 側でQRを表示し直してください。"))
        }

        let fallbackName = value("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates: [Candidate] = {
            guard let rawCandidates = value("connectionCandidates"),
                  let data = rawCandidates.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([Candidate].self, from: data) else {
                return []
            }
            return decoded
        }()

        let selected = candidates
            .compactMap { candidate -> (host: String, port: UInt16, name: String?, priority: Int)? in
                let host = candidate.host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawPort = candidate.port ?? Int(fallbackPort)
                guard !host.isEmpty, rawPort > 0, rawPort <= Int(UInt16.max),
                      let port = UInt16(exactly: rawPort) else { return nil }
                return (host, port, candidate.interfaceDisplayName, candidate.priority ?? Int.max)
            }
            .sorted { $0.priority < $1.priority }
            .first

        let usesPlainTCP = value("transport")?.lowercased() == "plain"
        let usesWindowsTLS = value("transport")?.lowercased() == "tls"
        let rawCertificateFingerprint = value("cert")?.lowercased()
        let certificateFingerprint = rawCertificateFingerprint?.count == 64 && rawCertificateFingerprint?.allSatisfy { $0.isHexDigit } == true
            ? rawCertificateFingerprint
            : nil
        let endpoint = MusicDeckEndpoint(
            host: selected?.host ?? fallbackHost,
            port: selected?.port ?? fallbackPort,
            displayName: selected?.name?.isEmpty == false ? selected!.name! : (fallbackName?.isEmpty == false ? fallbackName! : fallbackHost),
            usesPlainTCP: usesPlainTCP,
            usesWindowsTLS: usesWindowsTLS,
            certificateFingerprint: certificateFingerprint
        )
        return .success(MusicDeckScannedConnection(
            session: nil,
            pairingSessionID: value("authSession"),
            macCode: value("macCode"),
            expiresAt: value("expires").flatMap { Double($0) }.map(Date.init(timeIntervalSince1970:)),
            endpoint: endpoint,
            pairingCode: code,
            transportSecret: transportSecret,
            usesPlainTCP: usesPlainTCP,
            usesWindowsTLS: usesWindowsTLS,
            certificateFingerprint: certificateFingerprint
        ))
    }
}

enum MusicDeckQRParseError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}
