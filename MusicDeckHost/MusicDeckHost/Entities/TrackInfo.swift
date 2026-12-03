import Foundation

/// iPhone 側へ同期する Apple Music / Spotify の再生状態です。
struct TrackInfo: Codable, Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var position: Double?
    var isPlaying: Bool
    var volume: Int
    var brightness: Double?
    var shuffleEnabled: Bool
    var repeatMode: String
    var trackID: String?
    var artworkBase64: String?

    /// 対応プレイヤーが未起動または再生対象がないときに使う基準値です。
    static let empty = TrackInfo(title: nil, artist: nil, album: nil, duration: nil, position: nil, isPlaying: false, volume: 50, brightness: nil, shuffleEnabled: false, repeatMode: "off", trackID: nil, artworkBase64: nil)

    /// 画面更新や送信スキップ時に、実質的に空の状態かどうかを判定します。
    var isEmpty: Bool {
        title == nil &&
        artist == nil &&
        album == nil &&
        duration == nil &&
        position == nil &&
        isPlaying == false &&
        volume == 50 &&
        brightness == nil &&
        shuffleEnabled == false &&
        repeatMode == "off" &&
        trackID == nil &&
        artworkBase64 == nil
    }
}
