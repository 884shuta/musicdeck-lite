import Foundation

enum LiteConnectionState: Equatable {
    case disconnected
    case connecting
    case pairing
    case connected
    case failed

    var isConnected: Bool {
        self == .connected
    }

    var label: String {
        switch self {
        case .disconnected: "未接続"
        case .connecting: "接続中"
        case .pairing: "認証中"
        case .connected: "接続済み"
        case .failed: "接続できません"
        }
    }
}

/// Mac から届く再生情報。Remote と同じ JSON 形状を使う。
