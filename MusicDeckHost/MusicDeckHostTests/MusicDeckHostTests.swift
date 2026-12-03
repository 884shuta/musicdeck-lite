//
//  MusicDeckHostTests.swift
//  MusicDeckHostTests
//
//  Created by 林修多 on 2026/05/10.
//

import Testing
import AppKit
import Foundation
import MultipeerConnectivity
@testable import MusicDeckHost

/// Lite ホストの接続、認証、再生情報、アプリ起動枠のテストです。
@MainActor
struct MusicDeckHostTests {
    @Test func displayedQRPreservesUnexpiredSessionAndAuthorization() {
        let host = HostInteractor()
        let sessionID = host.pairingManager.connectionSessionID
        let payload = host.qrConnectionPayload
        host.pendingAuthorizationCode = "123456"

        host.refreshExpiredQRConnectionPayload(
            now: host.pairingManager.connectionSessionExpiresAt.addingTimeInterval(-1)
        )

        #expect(host.pairingManager.connectionSessionID == sessionID)
        #expect(host.qrConnectionPayload == payload)
        #expect(host.pendingAuthorizationCode == "123456")
    }

    @Test(arguments: [0.0, 120.0])
    func displayedQRRenewsExpiredSessionWithoutDisconnecting(secondsAfterExpiration: TimeInterval) throws {
        let host = HostInteractor()
        host.pairingManager.beginConnectionSession(
            now: Date().addingTimeInterval(-PairingManager.connectionSessionLifetime - secondsAfterExpiration)
        )
        host.refreshQRConnectionPayload()
        let sessionID = host.pairingManager.connectionSessionID
        let expiresAt = host.pairingManager.connectionSessionExpiresAt
        let payload = host.qrConnectionPayload
        let secret = host.pairingManager.connectionTransportSecret
        let peer = MCPeerID(displayName: "Connected iPhone")
        host.connectedPeers = [peer]
        host.pendingAuthorizationCode = "123456"

        host.refreshExpiredQRConnectionPayload(now: expiresAt.addingTimeInterval(secondsAfterExpiration))

        #expect(host.pairingManager.connectionSessionID != sessionID)
        #expect(host.pairingManager.connectionSessionExpiresAt > expiresAt)
        #expect(host.pairingManager.isConnectionSessionActive)
        #expect(host.qrConnectionPayload != payload)
        #expect(host.pendingAuthorizationCode.isEmpty)
        #expect(host.connectedPeers == [peer])
        #expect(host.pairingManager.connectionTransportSecret == secret)
        #expect(!host.isAdvertising)
        let query = try #require(URLComponents(string: host.qrConnectionPayload)?.queryItems)
        #expect(query.first(where: { $0.name == "authSession" })?.value == host.pairingManager.connectionSessionID)
        #expect(query.first(where: { $0.name == "expires" })?.value == String(Int(host.pairingManager.connectionSessionExpiresAt.timeIntervalSince1970)))

        let renewedPayload = host.qrConnectionPayload
        host.refreshExpiredQRConnectionPayload()
        #expect(host.qrConnectionPayload == renewedPayload)
    }

    @Test func legacyMultipeerControlInvitationsAreRejected() {
        let host = HostInteractor()
        #expect(host.session.delegate == nil)
        let advertiser = MCNearbyServiceAdvertiser(
            peer: MCPeerID(displayName: "Test Mac"),
            discoveryInfo: nil,
            serviceType: "musicdeck"
        )
        let remote = MCPeerID(displayName: "Legacy Remote")

        for context in [nil, Data(#"{"v":1,"clientName":"Legacy Remote","token":"old-token"}"#.utf8)] {
            var accepted: Bool?
            var session: MCSession?
            host.advertiser(advertiser, didReceiveInvitationFromPeer: remote, withContext: context) {
                accepted = $0
                session = $1
            }
            #expect(accepted == false)
            #expect(session == nil)
        }
    }

    @Test func nearbyInvitationRequiresPSKAndCreatesFreshHostChallenge() async throws {
        let host = HostInteractor()
        let secret = host.pairingManager.connectionTransportSecret
        let advertiser = MCNearbyServiceAdvertiser(peer: host.peerID, discoveryInfo: nil, serviceType: "musicdeck")
        host.isAdvertising = true
        host.advertiser = advertiser
        defer { host.stopAdvertising() }
        let remote = MCPeerID(displayName: "Nearby Test iPhone")
        let invitation = MusicDeckNearbySecurity.Invitation()
        let wrongContext = try MusicDeckNearbySecurity.sealInvitation(invitation, secret: Data(repeating: 0xAA, count: 32))
        let rejected = await withCheckedContinuation { continuation in
            host.advertiser(advertiser, didReceiveInvitationFromPeer: remote, withContext: wrongContext) { accepted, _ in
                continuation.resume(returning: accepted)
            }
        }
        #expect(!rejected)
        #expect(host.nearbySecureChannels.isEmpty)
        let context = try MusicDeckNearbySecurity.sealInvitation(invitation, secret: secret)
        let accepted = await withCheckedContinuation { continuation in
            host.advertiser(advertiser, didReceiveInvitationFromPeer: remote, withContext: context) { accepted, _ in
                continuation.resume(returning: accepted)
            }
        }
        #expect(accepted)
        #expect(host.nearbyWelcomes[remote]?.clientNonce == invitation.clientNonce)
        #expect(host.nearbySecureChannels[remote] != nil)
        #expect(host.authenticatedMultipeerPeerNames.isEmpty)
        #expect(host.session.delegate != nil)
        let duplicate = await withCheckedContinuation { continuation in
            host.advertiser(advertiser, didReceiveInvitationFromPeer: remote, withContext: context) { accepted, _ in
                continuation.resume(returning: accepted)
            }
        }
        #expect(!duplicate)
    }

    @Test func helloDecodesRequiredMacVersionCode() throws {
        let data = #"{"deviceName":"iPhone","platform":"iOS","protocolVersion":2,"requiredMacVersionCode":7}"#
            .data(using: .utf8)!

        let hello = try JSONDecoder().decode(MusicDeckHelloPayload.self, from: data)

        #expect(hello.requiredMacVersionCode == 7)
        #expect(!hello.requiredMacVersionCodeIsInvalid)
    }

    @Test func helloEncodesMacAppVersionForCompatibilityCheck() throws {
        let hello = MusicDeckHelloPayload(
            deviceName: "Studio Mac",
            platform: "macOS",
            protocolVersion: 2,
            macAppVersion: "1.4.0",
            macAppVersionCode: 42
        )

        let object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(hello)) as? [String: Any]
        )
        #expect(object["macAppVersion"] as? String == "1.4.0")
        #expect(object["macAppVersionCode"] as? Int == 42)
    }

    @Test func macVersionServerMessageUsesStableWireFields() throws {
        let object = try jsonObject(
            from: .macVersion(
                version: "1.4.0",
                versionCode: 42,
                downloadURL: nil
            )
        )

        #expect(object["type"] as? String == "macVersion")
        #expect(object["version"] as? String == "1.4.0")
        #expect(object["versionCode"] as? Int == 42)
        #expect(object["downloadURL"] == nil)
    }

    @Test func authRequestDecodesRequiredMacVersionCode() throws {
        let data = #"{"deviceName":"iPhone","token":null,"pairingCode":"123456","protocolVersion":2,"requiredMacVersionCode":8}"#
            .data(using: .utf8)!

        let auth = try JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: data)

        #expect(auth.requiredMacVersionCode == 8)
        #expect(!auth.requiredMacVersionCodeIsInvalid)
    }

    @Test func multipeerInvitationContextDecodesRequiredMacVersionCode() throws {
        let data = #"{"v":1,"clientName":"iPhone","token":"saved-token","requiredMacVersionCode":9}"#
            .data(using: .utf8)!

        let context = try JSONDecoder().decode(MusicDeckInvitationContext.self, from: data)

        #expect(context.requiredMacVersionCode == 9)
        #expect(!context.requiredMacVersionCodeIsInvalid)
    }

    @Test func legacyCompatibilityPayloadsDecodeWithoutUpdateRequirement() throws {
        let helloData = #"{"deviceName":"iPhone","platform":"iOS","protocolVersion":2}"#
            .data(using: .utf8)!
        let authData = #"{"deviceName":"iPhone","token":"saved-token","pairingCode":null,"protocolVersion":2}"#
            .data(using: .utf8)!
        let invitationData = #"{"v":1,"clientName":"iPhone","pairingCode":"123456"}"#
            .data(using: .utf8)!

        #expect(try JSONDecoder().decode(MusicDeckHelloPayload.self, from: helloData).requiredMacVersionCode == nil)
        #expect(try JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: authData).requiredMacVersionCode == nil)
        #expect(try JSONDecoder().decode(MusicDeckInvitationContext.self, from: invitationData).requiredMacVersionCode == nil)
    }

    @Test func clientMessageUsesAuthenticatedTokenWhenMissing() throws {
        let data = #"{"type":"command","command":"playPause"}"#.data(using: .utf8)!
        let message = try JSONDecoder().decode(ClientMessage.self, from: data)

        let authenticated = message.withTokenIfMissing("trusted-token")

        #expect(authenticated.token == "trusted-token")
        #expect(authenticated.command == "playPause")
    }

    /// 明示 token がある場合は、別の接続 token で上書きしません。
    @Test func clientMessageKeepsExplicitTokenOverFallback() throws {
        let data = #"{"type":"command","token":"message-token","command":"next"}"#.data(using: .utf8)!
        let message = try JSONDecoder().decode(ClientMessage.self, from: data)

        let authenticated = message.withTokenIfMissing("trusted-token")

        #expect(authenticated.token == "message-token")
        #expect(authenticated.command == "next")
    }

    /// QR は接続候補 JSON を含めず、短いセッション ID だけを持ちます。
    @Test func qrConnectionPayloadSeparatesDiscoveryAndAuthenticationSecrets() throws {
        let hostCandidates: [LocalIPAddressProvider.Candidate] = [
            .init(
                host: "192.168.1.24",
                interfaceName: "en0",
                interfaceDisplayName: "Wi-Fi",
                kind: .wifi
            ),
            .init(
                host: "172.20.10.2",
                interfaceName: "en5",
                interfaceDisplayName: "iPhone USB",
                kind: .wired
            )
        ]
        let payload = MultipeerHostService.makeQRConnectionPayloadForTesting(
            host: "172.20.10.2",
            port: 17650,
            code: "AbC_def-1234",
            peerName: "Studio Mac MusicDeck",
            hostCandidates: hostCandidates
        )

        #expect(payload.count < 180)

        let components = try #require(URLComponents(string: payload))
        #expect(components.scheme == "musicdeck")
        #expect(components.host == "connect")

        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        let testSecret = Data(repeating: 0x42, count: MusicDeckTransportSecurity.keyLength)
        #expect(queryItems == [
            "session": MusicDeckTransportSecurity.discoveryID(for: testSecret),
            "code": "AbC_def-1234",
            "psk": MusicDeckTransportSecurity.urlSafeBase64(testSecret)
        ])
        #expect(!payload.contains("connectionCandidates"))
        #expect(!payload.contains("192.168"))
    }

    /// 経路候補が変わっても、同じ接続セッションの QR は変化しません。
    @Test func qrConnectionPayloadIsIndependentFromNetworkRoutes() throws {
        let firstPayload = MultipeerHostService.makeQRConnectionPayloadForTesting(
            host: "studio-mac.local",
            port: 17650,
            code: "session12345",
            peerName: "Studio-MusicDeck-A1B2C3D4",
            hostCandidates: [
                .init(
                    host: "192.168.1.24",
                    interfaceName: "en0",
                    interfaceDisplayName: "Wi-Fi",
                    kind: .wifi
                ),
                .init(
                    host: "studio-mac.local",
                    interfaceName: "hostname",
                    interfaceDisplayName: "Mac (.local)",
                    kind: .hostname
                )
            ]
        )
        let secondPayload = MultipeerHostService.makeQRConnectionPayloadForTesting(
            host: "172.20.10.2",
            port: 17650,
            code: "session12345",
            peerName: "Renamed Mac",
            hostCandidates: []
        )

        #expect(firstPayload.contains("code=session12345"))
        #expect(secondPayload == firstPayload)
    }

    @Test func pairingSessionRefreshCreatesNewShortURLSafeID() throws {
        let suiteName = "MusicDeckHostTests.PairingSession.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = PairingManager(tokenStore: TokenStore(defaults: defaults))
        let first = manager.currentCode

        manager.regenerateCode()
        let second = manager.currentCode

        #expect(first.count >= 43)
        #expect(second.count >= 43)
        #expect(first != second)
        #expect(first.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(second.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func localIPAddressProviderPrioritizesWiredCandidates() {
        let sorted = LocalIPAddressProvider.sortedCandidates([
            .init(host: "192.168.1.24", interfaceName: "en0", interfaceDisplayName: "Wi-Fi", kind: .wifi),
            .init(host: "10.0.0.8", interfaceName: "utun1", interfaceDisplayName: "VPN", kind: .other),
            .init(host: "172.20.10.2", interfaceName: "en5", interfaceDisplayName: "iPhone USB", kind: .wired),
            .init(host: "172.20.10.2", interfaceName: "en6", interfaceDisplayName: "Duplicate USB", kind: .wired)
        ])

        #expect(sorted.map(\.host) == ["172.20.10.2", "192.168.1.24", "10.0.0.8"])
        #expect(sorted.first?.kind == .wired)
    }

    @Test func localIPAddressProviderClassifiesWiredAndWifiInterfaces() {
        #expect(
            LocalIPAddressProvider.classifyInterface(
                name: "en0",
                type: "IEEE80211",
                displayName: "Wi-Fi"
            ) == .wifi
        )
        #expect(
            LocalIPAddressProvider.classifyInterface(
                name: "en5",
                type: "Ethernet",
                displayName: "iPhone USB"
            ) == .wired
        )
    }

    /// DHCP のない Ethernet / USB 直結で使う自己割当 IPv4 は、有線候補に限って採用します。
    @Test func localIPAddressProviderAcceptsLinkLocalOnlyForWiredRoutes() {
        #expect(LocalIPAddressProvider.isUsableIPv4Address("169.254.42.8", for: .wired))
        #expect(!LocalIPAddressProvider.isUsableIPv4Address("169.254.42.8", for: .wifi))
        #expect(!LocalIPAddressProvider.isUsableIPv4Address("169.254.42.8", for: .localNetwork))
        #expect(LocalIPAddressProvider.isUsableIPv4Address("192.168.1.24", for: .wifi))
    }

    /// 招待に無効 token と有効 pairing code の両方がある場合は code で受理します。
    @Test func multipeerInvitationFallsBackFromInvalidTokenToValidPairingCode() throws {
        let context = MusicDeckInvitationContext(
            v: 1,
            clientName: "iPhone",
            pairingCode: "123456",
            token: "expired-token"
        )
        let data = try JSONEncoder().encode(context)

        #expect(
            MultipeerHostService.invitationAuthenticationMethodForTesting(
                context: data,
                validToken: "current-token",
                validPairingCode: "123456"
            ) == "pairingCode"
        )
    }

    /// 認証情報がない招待や、token/code が両方無効な招待は拒否します。
    @Test func multipeerInvitationRejectsMissingOrInvalidAuthentication() throws {
        let invalidContext = MusicDeckInvitationContext(
            v: 1,
            clientName: "iPhone",
            pairingCode: "000000",
            token: "expired-token"
        )

        #expect(
            MultipeerHostService.invitationAuthenticationMethodForTesting(
                context: nil,
                validToken: nil,
                validPairingCode: nil
            ) == "rejected"
        )
        #expect(
            MultipeerHostService.invitationAuthenticationMethodForTesting(
                context: try JSONEncoder().encode(invalidContext),
                validToken: "current-token",
                validPairingCode: "123456"
            ) == "rejected"
        )
    }

    /// direct TCP 昇格後に古い Multipeer が切断されても primary は direct のままです。
    @Test func directPrimarySurvivesOldMultipeerDisconnect() {
        let deviceIdentity = "device-1"
        let multipeer = ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: .multipeer,
            generation: 1
        )
        let direct = ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: .directTCP,
            generation: 2
        )
        var ownership = ClientConnectionOwnership()

        _ = ownership.activate(multipeer)
        _ = ownership.activate(direct)
        let removal = ownership.remove(multipeer)

        #expect(removal.removed)
        #expect(ownership.isPrimary(direct))
        #expect(ownership.primaryTransport(for: deviceIdentity) == .directTCP)
    }

    /// BLE は低帯域 fallback なので、Multipeer が生きている間は primary を奪わず、切断後だけ fallback します。
    @Test func bluetoothFallbackDoesNotOverrideMultipeerPrimary() {
        let deviceIdentity = "device-1"
        let bluetooth = ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: .bluetoothLE,
            generation: 1
        )
        let multipeer = ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: .multipeer,
            generation: 2
        )
        var ownership = ClientConnectionOwnership()

        _ = ownership.activate(bluetooth)
        _ = ownership.activate(multipeer)

        #expect(ownership.isPrimary(multipeer))
        #expect(!ownership.isPrimary(bluetooth))

        let removal = ownership.remove(multipeer)

        #expect(removal.removed)
        #expect(ownership.isPrimary(bluetooth))
        #expect(ownership.primaryTransport(for: deviceIdentity) == .bluetoothLE)
    }

    /// 同じ transport の古い世代から来た切断 callback は現在接続を削除しません。
    @Test func staleTransportGenerationCannotRemoveCurrentConnection() {
        let old = ClientConnectionID(
            deviceIdentity: "device-1",
            transport: .multipeer,
            generation: 1
        )
        let current = ClientConnectionID(
            deviceIdentity: "device-1",
            transport: .multipeer,
            generation: 2
        )
        var ownership = ClientConnectionOwnership()

        _ = ownership.activate(old)
        _ = ownership.activate(current)
        let removal = ownership.remove(old)

        #expect(!removal.removed)
        #expect(ownership.isPrimary(current))
    }

    /// Multipeer displayName は同じ識別子で安定し、MCPeerID の長さ上限内に収まります。
    @Test func stablePeerNameIsStableUniqueAndBounded() {
        let longHostName = String(repeating: "長いMac名", count: 20)
        let first = StablePeerNameProvider.makeDisplayName(
            hostName: longHostName,
            identifier: "A1B2C3D4"
        )
        let second = StablePeerNameProvider.makeDisplayName(
            hostName: longHostName,
            identifier: "A1B2C3D4"
        )
        let other = StablePeerNameProvider.makeDisplayName(
            hostName: longHostName,
            identifier: "E5F6G7H8"
        )

        #expect(first == second)
        #expect(first != other)
        #expect(first.utf8.count <= 63)
    }

    /// 保存済みの peer 名は Mac の表示名が変わっても変化しません。
    @Test func stablePeerNamePersistsActualAdvertisedName() throws {
        let suiteName = "MusicDeckHostTests.stablePeerName.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = StablePeerNameProvider.loadOrCreate(defaults: defaults, hostName: "Studio Mac")
        let afterHostRename = StablePeerNameProvider.loadOrCreate(defaults: defaults, hostName: "Renamed Mac")

        #expect(first == afterHostRename)
        #expect(first.utf8.count <= 63)
    }

    @Test func stableLocalHostnameOnlyAcceptsDNSCompatibleNames() {
        #expect(LocalIPAddressProvider.stableLocalHostName(hostName: "Studio-Mac") == "Studio-Mac.local")
        #expect(LocalIPAddressProvider.stableLocalHostName(hostName: "studio-mac.local") == "studio-mac.local")
        #expect(LocalIPAddressProvider.stableLocalHostName(hostName: "Studio Mac") == nil)
    }

    /// 新しい失敗コードを理解しない旧 Remote でも、`code` 欠落の authResult は復元できます。
    @Test func authResultSupportsMachineReadableFailureCodeAndLegacyPayload() throws {
        let failed = MusicDeckAuthResultPayload(
            success: false,
            token: nil,
            message: "The saved pairing token is no longer valid.",
            code: "token_invalid"
        )
        let decoded = try JSONDecoder().decode(
            MusicDeckAuthResultPayload.self,
            from: JSONEncoder().encode(failed)
        )
        let legacy = try JSONDecoder().decode(
            MusicDeckAuthResultPayload.self,
            from: #"{"success":true,"token":"existing-token","message":null}"#.data(using: .utf8)!
        )

        #expect(decoded.success == false)
        #expect(decoded.code == "token_invalid")
        #expect(legacy.success)
        #expect(legacy.code == nil)
    }

    /// UserDefaults に保存するのは最後にペアリングした 1 台だけです。
    @Test func latestPairedDevicePersistsAndReplacesPreviousDevice() throws {
        let identifier = UUID().uuidString
        let suiteName = "MusicDeckHostTests.pairing.\(identifier)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let store = TokenStore(
            defaults: defaults,
            storageKey: "lastPairedDevice.\(identifier)"
        )
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let initialManager = PairingManager(tokenStore: store)
        let firstToken = initialManager.issueToken(name: "First iPhone")
        initialManager.regenerateCode()
        let secondToken = initialManager.issueToken(name: "Second iPhone")

        let restartedManager = PairingManager(tokenStore: store)
        #expect(!restartedManager.isValid(token: firstToken))
        #expect(restartedManager.isValid(token: secondToken))
        #expect(restartedManager.pairedDevices.count == 1)
        #expect(restartedManager.pairedDevices.first?.displayName == "Second iPhone")
    }

    /// 分割・結合された型付き TCP フレームでも、種別とペイロードを失わず順番に復元します。
    @Test func streamDecoderPreservesFramedMessageTypesAcrossTCPChunks() throws {
        let helloPayload = #"{"deviceName":"iPhone","platform":"iOS","protocolVersion":2}"#.data(using: .utf8)!
        let hello = try MusicDeckMessageFrame(type: .hello, payload: helloPayload).encoded()
        let ping = try MusicDeckMessageFrame(type: .ping, payload: Data()).encoded()
        let combined = hello + ping
        var decoder = MusicDeckStreamDecoder()

        let firstChunk = try decoder.append(Data(combined.prefix(3)))
        let remainingChunk = try decoder.append(Data(combined.dropFirst(3)))

        #expect(firstChunk.isEmpty)
        #expect(remainingChunk.count == 2)
        guard case .frame(let decodedHello) = remainingChunk[0],
              case .frame(let decodedPing) = remainingChunk[1] else {
            Issue.record("Expected two typed frames")
            return
        }
        #expect(decodedHello.type == .hello)
        #expect(decodedHello.payload == helloPayload)
        #expect(decodedPing.type == .ping)
        #expect(decodedPing.payload.isEmpty)
        #expect(decoder.usesFramedProtocol)
    }

    /// 旧クライアントの newline JSON は、新形式フレームへ誤判定せず分割受信を復元します。
    @Test func streamDecoderKeepsLegacyNewlineJSONCompatibility() throws {
        let first = #"{"type":"command","command":"playPause"}"#
        let second = #"{"type":"command","command":"next"}"#
        let bytes = Data("\(first)\n\(second)\n".utf8)
        var decoder = MusicDeckStreamDecoder()

        let firstChunk = try decoder.append(Data(bytes.prefix(11)))
        let remainingChunk = try decoder.append(Data(bytes.dropFirst(11)))

        #expect(firstChunk.isEmpty)
        #expect(remainingChunk.count == 2)
        guard case .legacyJSON(let firstPayload) = remainingChunk[0],
              case .legacyJSON(let secondPayload) = remainingChunk[1] else {
            Issue.record("Expected two legacy JSON messages")
            return
        }
        #expect(String(decoding: firstPayload, as: UTF8.self) == first)
        #expect(String(decoding: secondPayload, as: UTF8.self) == second)
        #expect(!decoder.usesFramedProtocol)
    }

    /// 不正な接続先からの曖昧な先頭バイト列は JSON として保持せず、早期に拒否します。
    @Test func streamDecoderRejectsInvalidPrefix() {
        var decoder = MusicDeckStreamDecoder()

        do {
            _ = try decoder.append(Data([1, 2, 3, 4, 5]))
            Issue.record("Expected invalid stream prefix error")
        } catch MusicDeckFrameError.invalidStreamPrefix {
            return
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    /// heartbeat を有効化するバージョンは、現在のプロトコルバージョン以下に保ちます。
    @Test func currentProtocolSupportsHeartbeat() {
        #expect(MusicDeckProtocol.currentVersion >= MusicDeckProtocol.heartbeatVersion)
    }

    /// authRequest の追加バージョンは、旧フィールドを変えずに protocol v2 を交渉できます。
    @Test func authRequestDecodesOptionalProtocolVersion() throws {
        let data = #"{"deviceName":"My iPhone","token":null,"pairingCode":"123456","protocolVersion":2}"#.data(using: .utf8)!

        let auth = try JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: data)

        #expect(auth.deviceName == "My iPhone")
        #expect(auth.pairingCode == "123456")
        #expect(auth.protocolVersion == 2)
    }

    /// typed TCP の artworkRequest は token と曲メタデータを欠落なく復元します。
    @Test func artworkRequestFramePayloadDecodesExpectedFields() throws {
        let data = #"{"token":"trusted-token","title":"Track","artist":"Artist","album":"Album"}"#
            .data(using: .utf8)!

        let request = try JSONDecoder().decode(MusicDeckArtworkRequestPayload.self, from: data)

        #expect(request.token == "trusted-token")
        #expect(request.title == "Track")
        #expect(request.artist == "Artist")
        #expect(request.album == "Album")
        #expect(request.isAuthorized(authenticatedToken: "trusted-token", tokenIsValid: true))
        #expect(!request.isAuthorized(authenticatedToken: "other-token", tokenIsValid: true))
        #expect(!request.isAuthorized(authenticatedToken: "trusted-token", tokenIsValid: false))
    }

    /// 旧 JSON の artworkRequest も共通 DTO へ変換され、ServerMessage は artworkData を返します。
    @Test func legacyArtworkRequestAndResponseUseExpectedJSON() throws {
        let requestData = #"{"type":"artworkRequest","token":"trusted-token","title":"Track","artist":"Artist","album":"Album"}"#
            .data(using: .utf8)!
        let message = try JSONDecoder().decode(ClientMessage.self, from: requestData)
        let request = try #require(message.artworkRequestPayload)
        #expect(request.title == "Track")

        let response = try jsonObject(
            from: .artworkData(
                payload: MusicDeckArtworkDataPayload(
                    title: request.title,
                    artist: request.artist,
                    album: request.album,
                    artworkBase64: "aW1hZ2U="
                )
            )
        )
        #expect(response["type"] as? String == "artworkData")
        #expect(response["title"] as? String == "Track")
        #expect(response["artist"] as? String == "Artist")
        #expect(response["album"] as? String == "Album")
        #expect(response["artworkBase64"] as? String == "aW1hZ2U=")
    }

    /// 同じ曲への3要求は一つの取得開始へまとまり、完了時に3件すべてを取り出せます。
    @Test func artworkRequestQueueCoalescesThreeRequests() throws {
        let identity = try #require(
            MusicDeckArtworkTrackIdentity(
                track: makeTrack(title: "Track", artist: "Artist", album: "Album", trackID: "track-1")
            )
        )
        var queue = MusicDeckArtworkRequestQueue<Int>()

        let shouldStartFirst = queue.enqueue(1, for: identity)
        let shouldStartSecond = queue.enqueue(2, for: identity)
        let shouldStartThird = queue.enqueue(3, for: identity)
        #expect(shouldStartFirst)
        #expect(!shouldStartSecond)
        #expect(!shouldStartThird)
        #expect(queue.pendingTrackCount == 1)
        #expect(queue.takeRecipients(for: identity) == [1, 2, 3])
        #expect(queue.pendingTrackCount == 0)
    }

    /// 要求開始後に現在曲が変わった場合、前曲の identity は一致しません。
    @Test func artworkIdentityRejectsChangedTrack() throws {
        let requestedTrack = makeTrack(
            title: "Track",
            artist: "Artist",
            album: "Album",
            trackID: "track-1"
        )
        let identity = try #require(MusicDeckArtworkTrackIdentity(track: requestedTrack))
        let request = MusicDeckArtworkRequestPayload(
            token: "token",
            title: "Track",
            artist: "Artist",
            album: "Album"
        )

        #expect(identity.matches(request))
        #expect(identity.matches(requestedTrack))
        #expect(
            !identity.matches(
                makeTrack(
                    title: "Next Track",
                    artist: "Artist",
                    album: "Album",
                    trackID: "track-2"
                )
            )
        )
        #expect(
            !identity.matches(
                makeTrack(
                    title: "Track",
                    artist: "Artist",
                    album: "Album",
                    trackID: "track-2"
                )
            )
        )
    }

    /// artworkData は type 7、8 MiB 以下、PNG/JPEG、data URL 接頭辞なしで復元できます。
    @Test func artworkDataFrameIsBoundedAndImageDecodable() throws {
        let sourceData = try makeTestArtworkData(width: 1_600, height: 1_000)
        let imageData = try #require(ArtworkImageEncoder.encodeForRemote(sourceData))
        let base64 = imageData.base64EncodedString()
        #expect(!base64.hasPrefix("data:image/"))
        #expect(imageData.count <= MusicDeckArtworkLimits.maxImageDataLength)
        #expect(NSImage(data: imageData) != nil)
        #expect(isPNGOrJPEG(imageData))

        let payload = MusicDeckArtworkDataPayload(
            title: "Track",
            artist: "Artist",
            album: "Album",
            artworkBase64: base64
        )
        let payloadData = try JSONEncoder().encode(payload)
        #expect(payloadData.count <= MusicDeckMessageFrame.maxPayloadLength)

        var buffer = try MusicDeckMessageFrame(type: .artworkData, payload: payloadData).encoded()
        let frames = try MusicDeckMessageFrame.extractFrames(from: &buffer)
        let frame = try #require(frames.first)
        #expect(frame.type == .artworkData)
        let decoded = try JSONDecoder().decode(MusicDeckArtworkDataPayload.self, from: frame.payload)
        #expect(decoded.title == "Track")
        #expect(decoded.artist == "Artist")
        #expect(decoded.album == "Album")
        #expect(Data(base64Encoded: decoded.artworkBase64) == imageData)
        #expect(buffer.isEmpty)
    }

    @Test func liteAppSlotsNormalizeToEightSlotsAndEncodeForLite() throws {
        let legacySlots = (0..<4).map { slot in
            LiteAppSlot(
                slot: slot,
                title: "App \(slot + 1)",
                target: "/Applications/App\(slot + 1).app",
                iconDataBase64: nil
            )
        }

        let normalizedSlots = LiteAppSlot.normalized(legacySlots)
        let payload = try jsonObject(from: ServerMessage.liteAppSlots(slots: normalizedSlots))
        let encodedSlots = try #require(payload["slots"] as? [[String: Any]])
        let firstFourConfigured = normalizedSlots.prefix(4).allSatisfy { $0.isConfigured }
        let finalFourEmpty = normalizedSlots.suffix(4).allSatisfy { !$0.isConfigured }

        #expect(LiteAppSlot.slotCount == 8)
        #expect(normalizedSlots.count == 8)
        #expect(normalizedSlots.map(\.slot) == Array(0..<8))
        #expect(firstFourConfigured)
        #expect(finalFourEmpty)
        #expect(payload["type"] as? String == "liteAppSlots")
        #expect(encodedSlots.count == 8)
    }

    /// 全候補がある場合は各カテゴリの第1候補を選び、Notionで4枠に達した時点で停止します。
    @Test func liteDefaultAppSlotsUsePrimaryPrioritiesAndStopAtFour() {
        let slots = MultipeerHostService.defaultLiteAppSlotsForTesting(
            availableApplications: [
                "Spotify": "/Applications/Spotify.app",
                "Apple Music": "/System/Applications/Music.app",
                "Google Chrome": "/Applications/Google Chrome.app",
                "Safari": "/System/Applications/Safari.app",
                "ChatGPT": "/Applications/ChatGPT.app",
                "Claude": "/Applications/Claude.app",
                "Antigravity IDE": "/Applications/Antigravity IDE.app",
                "Notion": "/Applications/Notion.app",
                "Calendar": "/System/Applications/Calendar.app"
            ]
        )

        #expect(slots.compactMap(\.title) == ["Spotify", "Chrome", "ChatGPT", "Notion"])
        #expect(slots.prefix(4).allSatisfy { $0.isConfigured })
        #expect(slots.suffix(4).allSatisfy { !$0.isConfigured })
    }

    /// 第1候補がないカテゴリでは次候補へ進み、同じカテゴリから複数アプリを入れません。
    @Test func liteDefaultAppSlotsUseCategoryFallbacks() {
        let slots = MultipeerHostService.defaultLiteAppSlotsForTesting(
            availableApplications: [
                "Music": "/System/Applications/Music.app",
                "Safari": "/System/Applications/Safari.app",
                "Claude": "/Applications/Claude.app",
                "Antigravity": "/Applications/Antigravity.app",
                "Notion": "/Applications/Notion.app"
            ]
        )

        #expect(slots.compactMap(\.title) == ["Apple Music", "Safari", "Claude", "Notion"])
        #expect(!slots.compactMap(\.title).contains("Antigravity"))
    }

    /// 候補が4件未満なら存在するアプリだけを詰め、残りの枠は未設定に保ちます。
    @Test func liteDefaultAppSlotsOnlyConfigureInstalledApplications() {
        let slots = MultipeerHostService.defaultLiteAppSlotsForTesting(
            availableApplications: [
                "Antigravity IDE": "/Applications/Antigravity IDE.app",
                "Calendar": "/System/Applications/Calendar.app",
                "Notes": "/System/Applications/Notes.app"
            ]
        )

        #expect(slots.compactMap(\.title) == ["Antigravity", "カレンダー", "メモ"])
        #expect(slots.filter(\.isConfigured).count == 3)
        #expect(slots.count == LiteAppSlot.slotCount)
    }

    /// Spotify の duration はミリ秒なので、iPhone 側へ送る秒へ変換します。
    @Test func spotifyNowPlayingPayloadConvertsDurationAndPlaybackState() throws {
        let raw = """
        title=Test Track
        artist=Test Artist
        album=Test Album
        duration=245500
        position=42.25
        state=playing
        volume=68
        shuffle=true
        repeat=true
        trackID=spotify:track:abc123
        artworkURL=https://i.scdn.co/image/test
        """

        let track = try #require(MusicController.trackInfo(from: raw, source: "spotify"))

        #expect(track.title == "Test Track")
        #expect(track.artist == "Test Artist")
        #expect(track.duration == 245.5)
        #expect(track.position == 42.25)
        #expect(track.isPlaying)
        #expect(track.volume == 68)
        #expect(track.shuffleEnabled)
        #expect(track.repeatMode == "all")
        #expect(track.trackID == "spotify:track:abc123")
    }

    /// Apple Music は従来どおり秒単位の duration と persistent ID を保持します。
    @Test func appleMusicNowPlayingPayloadPreservesDurationAndTrackID() throws {
        let raw = """
        title=Music Track
        artist=Music Artist
        album=Music Album
        duration=180.75
        position=12
        state=paused
        volume=50
        shuffle=false
        repeat=one
        trackID=A1B2C3
        """

        let track = try #require(MusicController.trackInfo(from: raw, source: "music"))

        #expect(track.duration == 180.75)
        #expect(!track.isPlaying)
        #expect(!track.shuffleEnabled)
        #expect(track.repeatMode == "one")
        #expect(track.trackID == "A1B2C3")
    }
}

private func makeTrack(
    title: String,
    artist: String,
    album: String,
    trackID: String
) -> TrackInfo {
    TrackInfo(
        title: title,
        artist: artist,
        album: album,
        duration: 180,
        position: 0,
        isPlaying: true,
        volume: 50,
        brightness: nil,
        shuffleEnabled: false,
        repeatMode: "off",
        trackID: trackID,
        artworkBase64: nil
    )
}

/// 画像正規化と TCP payload 上限テストに使う透過 PNG を生成します。
@MainActor
private func makeTestArtworkData(width: Int, height: Int) throws -> Data {
    let bitmap = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
    )
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor(calibratedRed: 0.18, green: 0.42, blue: 0.76, alpha: 0.85).setFill()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

/// iPhone の UIImage(data:) が扱える返却形式に限定されていることを確認します。
private func isPNGOrJPEG(_ data: Data) -> Bool {
    let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let jpegSignature = Data([0xFF, 0xD8])
    return data.starts(with: pngSignature) || data.starts(with: jpegSignature)
}

/// ServerMessage の wire JSON を辞書として検証します。
@MainActor
private func jsonObject(from message: ServerMessage) throws -> [String: Any] {
    let data = try JSONEncoder().encode(message)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

/// pageIndex をキーにした辞書へ変換し、ページ解決の期待値を読みやすくします。
