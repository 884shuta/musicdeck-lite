import Foundation
import Combine
import Security

/// iPhone との初回ペアリングコード、認可トークン、保存済み端末を管理します。
final class PairingManager: ObservableObject {
    /// QR にだけ含める使い捨てのペアリングコードです。
    @Published var currentCode: String
    /// QR接続でMac画面に表示する一時3桁コードです。currentCodeは旧クライアント互換用に保持します。
    @Published private(set) var currentMacCode: String
    @Published private(set) var connectionSessionID: String
    @Published private(set) var connectionSessionExpiresAt: Date
    private(set) var connectionTransportSecret: Data
    @Published var pairedDevices: [PairedDevice]
    private let tokenStore: TokenStore
    private var failedSessionAttempts = 0
    private var approvedClientCode: String?
    private var consumedClientCodes = Set<String>()
    static let connectionSessionLifetime: TimeInterval = 60
    static let maximumSessionAttempts = 5

    init(tokenStore: TokenStore = .shared) {
        self.tokenStore = tokenStore
        self.currentCode = Self.makePairingSessionID()
        self.currentMacCode = Self.makeShortCode()
        self.connectionSessionID = UUID().uuidString
        self.connectionSessionExpiresAt = Date().addingTimeInterval(Self.connectionSessionLifetime)
        self.connectionTransportSecret = Self.makeTransportSecret()
        self.pairedDevices = tokenStore.load()
    }

    func regenerateCode() {
        currentCode = Self.makePairingSessionID()
        beginConnectionSession()
    }

    func beginConnectionSession(now: Date = Date()) {
        currentMacCode = Self.makeShortCode()
        connectionSessionID = UUID().uuidString
        connectionSessionExpiresAt = now.addingTimeInterval(Self.connectionSessionLifetime)
        failedSessionAttempts = 0
        approvedClientCode = nil
        consumedClientCodes.removeAll()
    }

    func endConnectionSession(now: Date = Date()) {
        connectionSessionExpiresAt = now
        currentMacCode = "000"
        approvedClientCode = nil
        consumedClientCodes.removeAll()
        failedSessionAttempts = Self.maximumSessionAttempts
    }

    var isConnectionSessionActive: Bool {
        Date() < connectionSessionExpiresAt && failedSessionAttempts < Self.maximumSessionAttempts
    }

    /// Mac利用者が入力した6桁コードを、認証要求の承認待ちとして登録します。
    @discardableResult
    func approveClientCode(_ code: String, now: Date = Date()) -> Bool {
        guard isValidClientCode(code), now < connectionSessionExpiresAt else {
            failedSessionAttempts += 1
            return false
        }
        approvedClientCode = code
        return true
    }

    /// iPhoneから届いた6桁コードを一度だけ消費します。
    @discardableResult
    func consumeApprovedClientCode(_ code: String, now: Date = Date()) -> Bool {
        guard isConnectionSessionActive, now < connectionSessionExpiresAt,
              approvedClientCode == code, !consumedClientCodes.contains(code) else {
            if approvedClientCode == nil && isConnectionSessionActive { return false }
            failedSessionAttempts += 1
            return false
        }
        consumedClientCodes.insert(code)
        approvedClientCode = nil
        return true
    }

    @discardableResult
    func consumeApprovedClientCode(_ code: String, sessionID: String?, now: Date = Date()) -> Bool {
        guard sessionID == connectionSessionID else {
            failedSessionAttempts += 1
            return false
        }
        return consumeApprovedClientCode(code, now: now)
    }

    func isValidClientCode(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isNumber)
            && code.hasPrefix(currentMacCode)
    }

    var connectionSessionRemainingSeconds: Int {
        max(0, Int(ceil(connectionSessionExpiresAt.timeIntervalSinceNow)))
    }

    func verify(code: String) -> Bool { code == currentCode }

    /// ペアリング成功時に、最後に接続した iPhone を新しい token で置き換えます。
    ///
    /// 複数端末は記憶せず、以前の iPhone は次回の接続時に QR で再ペアリングが必要です。
    func issueToken(name: String = "iPhone") -> String {
        let token = Self.makeToken()
        let displayName = Self.normalizedDisplayName(name)
        let createdAt = Date()
        pairedDevices = [PairedDevice(id: UUID(), token: token, displayName: displayName, createdAt: createdAt)]
        tokenStore.save(pairedDevices)
        return token
    }

    /// 既存トークンの有効性を検証します。端末名がある場合は同じ端末として扱えるかも確認します。
    func isValid(token: String, for name: String? = nil) -> Bool {
        guard !token.isEmpty else { return false }

        guard let name, !Self.normalizedDisplayName(name).isEmpty else {
            return pairedDevices.contains(where: { $0.token == token })
        }

        let displayName = Self.normalizedDisplayName(name)
        return pairedDevices.contains {
            $0.token == token && Self.isSameDeviceName($0.displayName, displayName)
        }
    }

    func device(for token: String) -> PairedDevice? {
        pairedDevices.first(where: { $0.token == token })
    }

    func removeDevice(_ device: PairedDevice) { pairedDevices.removeAll { $0.id == device.id }; tokenStore.save(pairedDevices) }

    /// `SecRandomCopyBytes` で URL セーフなトークンを作り、失敗時は UUID 連結にフォールバックします。
    private static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return Data(bytes)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(UUID().uuidString)\(UUID().uuidString)"
    }

    /// QR にだけ入れる 256-bit の認証用秘密値です。探索広告には載せません。
    private static func makePairingSessionID() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return Data(bytes)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return UUID().uuidString + UUID().uuidString
    }

    private static func makeShortCode() -> String {
        var bytes = [UInt8](repeating: 0, count: 2)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return String(format: "%03d", Int.random(in: 0...999))
        }
        let value = Int(bytes[0]) << 8 | Int(bytes[1])
        return String(format: "%03d", value % 1000)
    }

    private static func makeTransportSecret() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return Data((UUID().uuidString + UUID().uuidString).utf8)
        }
        return Data(bytes)
    }

    /// 空名は iPhone として保存し、大文字小文字違いの重複を避けます。
    private static func normalizedDisplayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "iPhone" : trimmed
    }

    private static func isSameDeviceName(_ lhs: String, _ rhs: String) -> Bool {
        normalizedDisplayName(lhs).caseInsensitiveCompare(normalizedDisplayName(rhs)) == .orderedSame
    }
}
