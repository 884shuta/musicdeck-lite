import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

/// 認証前でも返してよいサーバーメッセージを限定します。
extension ServerMessage {
    var canSendWithoutAuthentication: Bool {
        switch self {
        case .pairingSuccess, .error, .codedError, .macVersion:
            return true
        case .commandResult, .nowPlaying, .artworkData, .liteAppSlots, .liteAppIcon:
            return false
        }
    }

    var requiresLightweightBluetoothBroadcastForBLE: Bool {
        guard case .nowPlaying(let track) = self else { return false }
        return track.artworkBase64?.isEmpty == false
    }

    /// Base64 などの本文をログへ展開せず、メッセージ種別だけを返します。
    var logName: String {
        switch self {
        case .pairingSuccess: return "pairingSuccess"
        case .error: return "error"
        case .codedError: return "codedError"
        case .commandResult: return "commandResult"
        case .nowPlaying: return "nowPlaying"
        case .artworkData: return "artworkData"
        case .liteAppSlots: return "liteAppSlots"
        case .liteAppIcon: return "liteAppIcon"
        case .macVersion: return "macVersion"
        }
    }
}
