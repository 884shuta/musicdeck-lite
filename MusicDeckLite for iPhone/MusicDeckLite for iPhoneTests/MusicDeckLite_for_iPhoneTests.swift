import Foundation
import Testing
@testable import MusicDeckLite_for_iPhone

struct MusicDeckLiteProtocolTests {
    private let testPSK = Data(repeating: 0x42, count: MusicDeckTransportSecurity.keyLength)
    private var testPSKText: String {
        testPSK.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    private var testSession: String { MusicDeckTransportSecurity.discoveryID(for: testPSK) }

    @Test("アプリがMusicDeckのBonjourサービスを宣言する")
    func appDeclaresMusicDeckBonjourService() {
        let services = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]
        #expect(services?.contains("_musicdeck._tcp") == true)
    }

    @Test("MusicDeck QRから接続先とコードを取得できる")
    func parsesConnectionQR() throws {
        var components = URLComponents()
        components.scheme = "musicdeck"
        components.host = "connect"
        components.queryItems = [
            URLQueryItem(name: "host", value: "192.168.1.20"),
            URLQueryItem(name: "port", value: "17650"),
            URLQueryItem(name: "code", value: "123456"),
            URLQueryItem(name: "psk", value: testPSKText),
            URLQueryItem(name: "name", value: "Studio Mac")
        ]

        let result = MusicDeckQRParser.parse(try #require(components.string))
        guard case .success(let connection) = result else {
            Issue.record("有効な接続QRが拒否されました")
            return
        }

        let endpoint = try #require(connection.endpoint)
        #expect(endpoint.host == "192.168.1.20")
        #expect(endpoint.port == 17650)
        #expect(endpoint.displayName == "Studio Mac")
        #expect(connection.pairingCode == "123456")
        #expect(connection.transportSecret == testPSK)
    }

    @Test("優先度の高い接続候補を選択する")
    func selectsHighestPriorityCandidate() throws {
        let candidates = """
        [
          {"host":"10.0.0.8","port":17651,"priority":20,"interfaceDisplayName":"Wi-Fi"},
          {"host":"172.20.10.2","port":17652,"priority":5,"interfaceDisplayName":"Peer-to-Peer"}
        ]
        """
        var components = URLComponents()
        components.scheme = "musicdeck"
        components.host = "connect"
        components.queryItems = [
            URLQueryItem(name: "host", value: "192.168.1.20"),
            URLQueryItem(name: "port", value: "17650"),
            URLQueryItem(name: "code", value: "654321"),
            URLQueryItem(name: "psk", value: testPSKText),
            URLQueryItem(name: "connectionCandidates", value: candidates)
        ]

        let result = MusicDeckQRParser.parse(try #require(components.string))
        guard case .success(let connection) = result else {
            Issue.record("接続候補を含むQRが拒否されました")
            return
        }

        let endpoint = try #require(connection.endpoint)
        #expect(endpoint.host == "172.20.10.2")
        #expect(endpoint.port == 17652)
        #expect(endpoint.displayName == "Peer-to-Peer")
    }

    @Test("公開探索IDと非公開認証情報を分離してパースできる")
    func parsesSecureConnectionQR() throws {
        let result = MusicDeckQRParser.parse(
            "musicdeck://connect?session=\(testSession)&code=privateCode&psk=\(testPSKText)"
        )
        guard case .success(let connection) = result else {
            Issue.record("session形式の接続QRが拒否されました")
            return
        }

        #expect(connection.session == testSession)
        #expect(connection.endpoint == nil)
        #expect(connection.requiresNearbyDiscovery)
        #expect(connection.pairingCode == "privateCode")
        #expect(connection.transportSecret == testPSK)
    }

    @Test("不正なsessionまたは旧形式のQRを拒否する")
    func rejectsMissingSession() {
        for raw in ["musicdeck://connect", "musicdeck://connect?session=",
                    "musicdeck://connect?session=AbCdEf123_-Z&code=privateCode",
                    "musicdeck://connect?session=wrong&code=privateCode&psk=\(testPSKText)"] {
            guard case .failure = MusicDeckQRParser.parse(raw) else {
                Issue.record("sessionのないQRを受理しました: \(raw)")
                continue
            }
        }
    }

    @Test("discoveryInfoのsessionが完全一致する広告だけを選ぶ")
    func selectsOnlyExactDiscoverySession() throws {
        let matching = MusicDeckNearbyAdvertisement.matching(
            session: "AbCdEf123_-Z",
            discoveryInfo: [
                "session": "AbCdEf123_-Z",
                "host": "192.168.1.20",
                "port": "17650"
            ]
        )
        let different = MusicDeckNearbyAdvertisement.matching(
            session: "AbCdEf123_-Z",
            discoveryInfo: [
                "session": "AbCdEf123_-Y",
                "host": "192.168.1.21",
                "port": "17650"
            ]
        )

        #expect(try #require(matching).host == "192.168.1.20")
        #expect(matching?.port == 17650)
        #expect(different == nil)
    }

    @Test("QRの認証コードを認証リクエストへ設定できる")
    func usesCodeAsAuthenticationPairingCode() throws {
        let payload = AuthRequestPayload(
            deviceName: "Test iPhone",
            token: nil,
            pairingCode: "privateCode"
        )
        let data = try JSONEncoder().encode(payload)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["pairingCode"] as? String == "privateCode")
    }

    @Test("別サービスのQRを拒否する")
    func rejectsUnrelatedQR() {
        let result = MusicDeckQRParser.parse("https://example.com/connect?code=123456")
        guard case .failure = result else {
            Issue.record("MusicDeck以外のQRを受理しました")
            return
        }
    }

    @Test("分割されたフレームを受信完了まで保持する")
    func extractsFragmentedFrame() throws {
        let payload = Data(#"{"type":"ping"}"#.utf8)
        let encoded = try MusicDeckMessageFrame(type: .legacyServerMessage, payload: payload).encoded()
        var buffer = Data(encoded.prefix(3))

        #expect(try MusicDeckMessageFrame.extractFrames(from: &buffer).isEmpty)
        buffer.append(encoded.dropFirst(3))
        let frames = try MusicDeckMessageFrame.extractFrames(from: &buffer)

        #expect(frames.count == 1)
        #expect(frames.first?.type == .legacyServerMessage)
        #expect(frames.first?.payload == payload)
        #expect(buffer.isEmpty)
    }

    @Test("連続した複数フレームを順番どおり取り出す")
    func extractsMultipleFrames() throws {
        let first = try MusicDeckMessageFrame(type: .ping, payload: Data()).encoded()
        let secondPayload = Data("ok".utf8)
        let second = try MusicDeckMessageFrame(type: .pong, payload: secondPayload).encoded()
        var buffer = first + second

        let frames = try MusicDeckMessageFrame.extractFrames(from: &buffer)

        #expect(frames.map(\.type) == [.ping, .pong])
        #expect(frames.last?.payload == secondPayload)
        #expect(buffer.isEmpty)
    }

    @Test("Macから受け取った再生情報を安全な範囲へ補正する")
    func sanitizesTrackInfo() {
        let track = TrackInfo(
            title: "Track",
            artist: "Artist",
            album: "Album",
            duration: -20,
            position: 200,
            isPlaying: true,
            volume: 140,
            brightness: -10,
            shuffleEnabled: false,
            repeatMode: "off",
            artworkBase64: nil
        ).sanitized()

        #expect(track.duration == 0)
        #expect(track.position == 0)
        #expect(track.volume == 100)
        #expect(track.brightness == 0)
    }

    @Test("アプリ起動枠を8枠へ正規化し、重複は後勝ちにする")
    func normalizesAppSlots() {
        let slots = [
            LiteAppSlot(slot: 2, title: "Old", target: "/Old.app", iconDataBase64: nil),
            LiteAppSlot(slot: 2, title: "New", target: "/New.app", iconDataBase64: nil),
            LiteAppSlot(slot: 99, title: "Ignored", target: "/Ignored.app", iconDataBase64: nil)
        ]

        let normalized = LiteAppSlot.normalized(slots)

        #expect(normalized.count == LiteAppSlot.slotCount)
        #expect(normalized.map(\.slot) == Array(0..<LiteAppSlot.slotCount))
        #expect(normalized[2].title == "New")
        #expect(normalized[0].isConfigured == false)
    }
}
