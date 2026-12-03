import Foundation

/// iPhone から Mac へ送られる JSON メッセージです。
///
/// `type` ごとに使うフィールドが異なるため、共通の受信 DTO として Optional を多く持たせています。
struct ClientMessage: Decodable {
    var requestID: String? = nil
    var isPlaying: Bool? = nil
    var replacesDirectConnectionID: String? = nil
    let type: String
    let clientName: String?
    let pairingCode: String?
    let pairingSessionID: String?
    let token: String?
    let command: String?
    let value: Double?
    let target: String?
    let title: String?
    let artist: String?
    let album: String?
}

extension ClientMessage {
    /// 認証済み接続では、古い iPhone クライアントが操作メッセージへ token を載せない場合があります。
    /// その場合は接続単位で確認済みの token を補完し、以降の認可処理を同じ経路に揃えます。
    func withTokenIfMissing(_ fallbackToken: String?) -> ClientMessage {
        guard (token?.isEmpty ?? true),
              let fallbackToken,
              !fallbackToken.isEmpty else {
            return self
        }

        return ClientMessage(
            requestID: requestID,
            isPlaying: isPlaying,
            replacesDirectConnectionID: replacesDirectConnectionID,
            type: type,
            clientName: clientName,
            pairingCode: pairingCode,
            pairingSessionID: pairingSessionID,
            token: fallbackToken,
            command: command,
            value: value,
            target: target,
            title: title,
            artist: artist,
            album: album
        )
    }

    /// 旧 JSON 経路の artworkRequest を型付き TCP と同じ DTO に変換します。
    var artworkRequestPayload: MusicDeckArtworkRequestPayload? {
        guard type == "artworkRequest",
              let token,
              let title,
              let artist,
              let album else {
            return nil
        }
        return MusicDeckArtworkRequestPayload(
            token: token,
            title: title,
            artist: artist,
            album: album
        )
    }
}
