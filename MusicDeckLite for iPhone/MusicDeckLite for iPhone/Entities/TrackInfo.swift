import Foundation

struct TrackInfo: Codable, Equatable {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let position: Double
    let isPlaying: Bool
    let volume: Int
    let brightness: Double?
    let shuffleEnabled: Bool
    let repeatMode: String
    let artworkBase64: String?

    static let empty = TrackInfo(
        title: "再生中の曲はありません",
        artist: "",
        album: "",
        duration: 0,
        position: 0,
        isPlaying: false,
        volume: 50,
        brightness: nil,
        shuffleEnabled: false,
        repeatMode: "off",
        artworkBase64: nil
    )

    func replacingPlayback(isPlaying: Bool) -> TrackInfo {
        TrackInfo(title: title, artist: artist, album: album, duration: duration,
                  position: position, isPlaying: isPlaying, volume: volume, brightness: brightness,
                  shuffleEnabled: shuffleEnabled, repeatMode: repeatMode, artworkBase64: artworkBase64)
    }

    func sanitized() -> TrackInfo {
        let safeDuration = max(duration, 0)
        return TrackInfo(
            title: title,
            artist: artist,
            album: album,
            duration: safeDuration,
            position: min(max(position, 0), safeDuration),
            isPlaying: isPlaying,
            volume: min(max(volume, 0), 100),
            brightness: brightness.map { min(max($0, 0), 100) },
            shuffleEnabled: shuffleEnabled,
            repeatMode: repeatMode,
            artworkBase64: artworkBase64
        )
    }

    func replacingArtwork(_ artworkBase64: String?) -> TrackInfo {
        TrackInfo(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            isPlaying: isPlaying,
            volume: volume,
            brightness: brightness,
            shuffleEnabled: shuffleEnabled,
            repeatMode: repeatMode,
            artworkBase64: artworkBase64
        ).sanitized()
    }
}

/// MusicDeckHost が管理する、Lite のアプリ起動ボタン1枠分の設定です。
///
/// Lite ではレイアウト編集を提供しないため、常に8枠をHost側から受け取ります。
/// 未設定枠は `title` と `target` が nil のままになり、Deck上では枠線だけを表示します。
