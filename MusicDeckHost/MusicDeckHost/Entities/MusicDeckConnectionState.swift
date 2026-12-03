import Foundation

/// ホストが iPhone 接続を受け付けているかを UI に伝える状態です。
enum MusicDeckConnectionState: Equatable {
    case stopped
    case starting
    case advertising
    case connected
    case failed(String)
}
