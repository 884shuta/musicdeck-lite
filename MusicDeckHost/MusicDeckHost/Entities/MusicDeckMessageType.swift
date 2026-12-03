import Foundation

/// TCP フレームの 1 バイト種別です。JSON の `type` とは別に、バイナリ層で用途を判定します。
enum MusicDeckMessageType: UInt8, Codable {
    case hello = 1
    case authRequest = 2
    case authResponse = 3
    case authResult = 4
    case nowPlayingState = 5
    case artworkRequest = 6
    case artworkData = 7
    case command = 8
    case ping = 9
    case pong = 10
    case error = 11
    case legacyServerMessage = 100
    case legacyClientMessage = 101
}
