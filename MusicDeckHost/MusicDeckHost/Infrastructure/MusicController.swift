import AppKit
import ApplicationServices
import Foundation

/// Apple Music / Spotify を Apple Events で操作するための権限状態です。
enum MusicAutomationPermissionState: Equatable {
    case granted
    case actionRequired
    case denied
}

/// AppleScript と Apple Events 権限を使って Apple Music / Spotify の状態取得・操作を行います。
final class MusicController {
    private enum Player: String, CaseIterable, Hashable {
        case music
        case spotify

        var applicationName: String {
            switch self {
            case .music: return "Music"
            case .spotify: return "Spotify"
            }
        }

        var bundleIdentifier: String {
            switch self {
            case .music: return "com.apple.Music"
            case .spotify: return "com.spotify.client"
            }
        }
    }

    private struct PlayerSnapshot {
        let player: Player
        var track: TrackInfo
        let artworkURL: URL?
    }

    private var activePlayer: Player?
    private var lastAutomationError: String?
    private var artworkCache: [Player: [String: Data]] = [:]
    private var spotifyArtworkWaiters: [String: [(Data?) -> Void]] = [:]
    private let scriptQueue: DispatchQueue
    private let nowPlayingReader: ((String?, Bool) -> TrackInfo)?
    private let scriptQueueKey = DispatchSpecificKey<Void>()

    init(
        scriptQueue: DispatchQueue = DispatchQueue(label: "MusicDeckHost.MusicController.ScriptQueue", qos: .userInitiated),
        nowPlayingReader: ((String?, Bool) -> TrackInfo)? = nil
    ) {
        self.scriptQueue = scriptQueue
        self.nowPlayingReader = nowPlayingReader
        scriptQueue.setSpecific(key: scriptQueueKey, value: ())
    }

    /// Apple Music へのオートメーション権限を、許可ダイアログを出さずに確認します。
    var automationPermissionState: MusicAutomationPermissionState {
        automationPermissionState(for: .music, promptIfNeeded: false)
    }

    /// Apple Music のオートメーション許可を明示的に要求します。
    ///
    /// `AEDeterminePermissionToAutomateTarget` だけでは、macOS のバージョンや
    /// TCC の状態によって確認ダイアログが表示されないことがあります。その場合も
    /// 実際の Apple Event を 1 回送ることで、Music を操作するための確認を確実に
    /// 発火させます。
    func requestAutomationPermission() {
        performOnScriptQueue {
            let permissionState = automationPermissionState(for: .music, promptIfNeeded: true)
            guard permissionState != .granted else { return }

            _ = runScript(
                "tell application id \"com.apple.Music\" to get player state",
                player: .music
            )
        }
    }

    /// 音楽アプリへのオートメーション権限がない場合に UI へ表示するエラーです。
    enum MusicAccessError: LocalizedError {
        case notAuthorized(applicationName: String)

        var errorDescription: String? {
            switch self {
            case .notAuthorized(let applicationName):
                return "\(applicationName)へのApple Events権限がありません。\n初回起動時の許可ダイアログで許可するか、システム設定 > プライバシーとセキュリティ > オートメーション で \(applicationName) 制御を許可してください。\nXcodeからデバッグ実行中は MusicDeckHost ではなく Xcode の項目に表示される場合があります。許可後にアプリを再起動してください。"
            }
        }
    }

    /// iPhone 側から届いたコマンド名を、現在使われている音楽アプリまたはシステム音量操作へ変換します。
    func execute(command: String, value: Double? = nil) {
        scriptQueue.async { [self] in executeSynchronously(command: command, value: value) }
    }

    private func executeSynchronously(command: String, value: Double?) {
        performOnScriptQueue {
            switch command {
            case "setPlayback":
                executePlayerCommand(music: value == 1 ? "play" : "pause", spotify: value == 1 ? "play" : "pause")
            case "playPause":
                executePlayerCommand(music: "playpause", spotify: "playpause")
            case "nextTrack":
                executePlayerCommand(music: "next track", spotify: "next track")
            case "previousTrack":
                executePlayerCommand(music: "previous track", spotify: "previous track")
            case "seek":
                guard let value else { return }
                executePlayerCommand(
                    music: "set player position to \(value)",
                    spotify: "set player position to \(value)"
                )
            case "setVolume":
                if let value { setSystemVolume(to: Int(value)) }
            case "volumeUp":
                adjustSystemVolume(by: 10)
            case "volumeDown":
                adjustSystemVolume(by: -10)
            case "toggleShuffle":
                executePlayerCommand(
                    music: "set shuffle enabled to not shuffle enabled",
                    spotify: "set shuffling to not shuffling"
                )
            case "toggleRepeat":
                executePlayerCommand(
                    music: "if song repeat is off then set song repeat to all else set song repeat to off",
                    spotify: "set repeating to not repeating"
                )
            default:
                break
            }
        }
    }

    /// 選択中のプレイヤー向け AppleScript を組み立てて実行します。
    private func executePlayerCommand(music: String, spotify: String) {
        let player = commandPlayer()
        guard hasAutomationPermission(for: player, promptIfNeeded: true) else { return }
        let command = player == .spotify ? spotify : music
        runScript("tell application \"\(player.applicationName)\" to \(command)", player: player)
    }

    /// 最後に曲情報を取得できたプレイヤーを優先し、未選択時は起動中アプリから決めます。
    private func commandPlayer() -> Player {
        if let activePlayer, isRunning(activePlayer) {
            return activePlayer
        }
        if let frontmost = frontmostPlayer() {
            return frontmost
        }
        if isRunning(.spotify) {
            return .spotify
        }
        if isRunning(.music) {
            return .music
        }
        return .music
    }

    /// システム音量は 0...100 に丸めて AppleScript へ渡します。
    private func setSystemVolume(to rawValue: Int) {
        let value = min(max(rawValue, 0), 100)
        runScript("set volume output volume \(value)")
    }

    /// 音量の相対変更も AppleScript 側で範囲外に出ないように制限します。
    private func adjustSystemVolume(by delta: Int) {
        let script = "set currentVolume to output volume of (get volume settings)\nset targetVolume to currentVolume + (\(delta))\nif targetVolume > 100 then set targetVolume to 100\nif targetVolume < 0 then set targetVolume to 0\nset volume output volume targetVolume"
        runScript(script)
    }

    /// Apple Music / Spotify から曲情報を取得し、再生中のプレイヤーを優先して返します。
    func fetchNowPlaying(previousTrackID: String?, promptIfNeeded: Bool = false) -> TrackInfo {
        performOnScriptQueue {
            lastAutomationError = nil
            let snapshots = playerCandidates().compactMap {
                fetchSnapshot(from: $0, promptIfNeeded: promptIfNeeded)
            }

            guard var selected = selectSnapshot(from: snapshots) else {
                return .empty
            }

            activePlayer = selected.player
            let trackID = selected.track.trackID
            if let trackID {
                switch selected.player {
                case .music:
                    selected.track.artworkBase64 = cachedMusicArtwork(
                        trackID: trackID,
                        shouldFetch: trackID != previousTrackID
                    )
                case .spotify:
                    selected.track.artworkBase64 = cachedSpotifyArtwork(
                        trackID: trackID,
                        artworkURL: selected.artworkURL
                    )
                }
            }

            lastAutomationError = nil
            return selected.track
        }
    }

    /// Keep BLE delegates and UI responsive while Apple Events or artwork retrieval waits.
    func fetchNowPlayingAsync(
        previousTrackID: String?, promptIfNeeded: Bool,
        completion: @escaping (TrackInfo, String?) -> Void
    ) {
        scriptQueue.async { [self] in
            let track = nowPlayingReader?(previousTrackID, promptIfNeeded)
                ?? fetchNowPlaying(previousTrackID: previousTrackID, promptIfNeeded: promptIfNeeded)
            completion(track, lastAutomationError)
        }
    }

    /// 現在曲を再確認した上で、保持画像・キャッシュ・プレイヤー API の順にジャケットを非同期取得します。
    func requestArtwork(
        for expectedTrack: TrackInfo,
        preferredArtworkBase64: String?,
        completion: @escaping (Data?) -> Void
    ) {
        let preferredData = preferredArtworkBase64.flatMap { Data(base64Encoded: $0) }
        scriptQueue.async { [weak self] in
            guard let self else {
                completion(nil)
                return
            }
            self.resolveArtwork(
                for: expectedTrack,
                preferredData: preferredData,
                completion: completion
            )
        }
    }

    /// 最後に使ったプレイヤー、前面アプリ、Apple Music、Spotify の順で重複なく候補化します。
    private func playerCandidates() -> [Player] {
        var candidates: [Player] = []
        func append(_ player: Player?) {
            guard let player, isRunning(player), !candidates.contains(player) else { return }
            candidates.append(player)
        }

        append(activePlayer)
        append(frontmostPlayer())
        append(.music)
        append(.spotify)
        return candidates
    }

    /// 再生中を最優先し、同条件なら候補順を維持します。
    private func selectSnapshot(from snapshots: [PlayerSnapshot]) -> PlayerSnapshot? {
        if let activePlayer,
           let activePlaying = snapshots.first(where: { $0.player == activePlayer && $0.track.isPlaying }) {
            return activePlaying
        }
        if let playing = snapshots.first(where: \.track.isPlaying) {
            return playing
        }
        if let activePlayer,
           let active = snapshots.first(where: { $0.player == activePlayer }) {
            return active
        }
        return snapshots.first
    }

    /// 非同期取得の開始時と完了時に、要求された曲が実際の現在曲かを確認します。
    private func currentSnapshot(matching expectedTrack: TrackInfo) -> PlayerSnapshot? {
        let snapshots = playerCandidates().compactMap {
            fetchSnapshot(from: $0, promptIfNeeded: false)
        }
        guard let selected = selectSnapshot(from: snapshots),
              Self.matchesArtworkTrack(expectedTrack, selected.track) else {
            return nil
        }
        activePlayer = selected.player
        return selected
    }

    private static func matchesArtworkTrack(_ expected: TrackInfo, _ current: TrackInfo) -> Bool {
        guard expected.title == current.title,
              expected.artist == current.artist,
              expected.album == current.album else {
            return false
        }
        guard let expectedTrackID = expected.trackID, !expectedTrackID.isEmpty else {
            return true
        }
        return current.trackID == expectedTrackID
    }

    /// 画像データを PNG/JPEG へ正規化し、取得完了時にも現在曲が変わっていない場合だけ返します。
    private func resolveArtwork(
        for expectedTrack: TrackInfo,
        preferredData: Data?,
        completion: @escaping (Data?) -> Void
    ) {
        guard let snapshot = currentSnapshot(matching: expectedTrack),
              let trackID = snapshot.track.trackID,
              !trackID.isEmpty else {
            completion(nil)
            return
        }

        if let preferredData,
           let encoded = ArtworkImageEncoder.encodeForRemote(preferredData) {
            artworkCache[snapshot.player, default: [:]][trackID] = encoded
            completion(encoded)
            return
        }

        if let cached = artworkCache[snapshot.player]?[trackID] {
            completion(cached)
            return
        }

        switch snapshot.player {
        case .music:
            guard let sourceData = fetchMusicArtworkData(),
                  let encoded = ArtworkImageEncoder.encodeForRemote(sourceData),
                  currentSnapshot(matching: expectedTrack) != nil else {
                completion(nil)
                return
            }
            artworkCache[.music, default: [:]][trackID] = encoded
            completion(encoded)
        case .spotify:
            guard let artworkURL = snapshot.artworkURL else {
                completion(nil)
                return
            }
            loadSpotifyArtwork(trackID: trackID, artworkURL: artworkURL) { [weak self] data in
                guard let self,
                      let data,
                      self.currentSnapshot(matching: expectedTrack) != nil else {
                    completion(nil)
                    return
                }
                completion(data)
            }
        }
    }

    /// プレイヤーごとの AppleScript を実行し、共通の TrackInfo へ変換します。
    private func fetchSnapshot(from player: Player, promptIfNeeded: Bool) -> PlayerSnapshot? {
        guard hasAutomationPermission(for: player, promptIfNeeded: promptIfNeeded) else { return nil }
        let source = player == .spotify ? spotifyNowPlayingScript : musicNowPlayingScript
        guard let raw = runScript(source, player: player),
              raw != "NOT_RUNNING",
              raw != "NO_TRACK",
              let track = Self.trackInfo(from: raw, source: player.rawValue) else {
            return nil
        }

        let artworkURL = Self.keyValuePayload(from: raw)["artworkURL"].flatMap(URL.init(string:))
        return PlayerSnapshot(player: player, track: track, artworkURL: artworkURL)
    }

    private var musicNowPlayingScript: String {
        """
        if application "Music" is not running then return "NOT_RUNNING"
        set tVol to output volume of (get volume settings)

        tell application "Music"
          if player state is stopped then return "NO_TRACK"
          try
            set currentTrack to current track
          on error
            return "NO_TRACK"
          end try
          if currentTrack is missing value then return "NO_TRACK"

          set tName to ""
          try
            set tName to name of currentTrack as text
          end try

          set tArtist to ""
          try
            set tArtist to artist of currentTrack as text
          end try

          set tAlbum to ""
          try
            set tAlbum to album of currentTrack as text
          end try

          set tDuration to 0
          try
            set tDuration to duration of currentTrack
          end try

          set tPos to 0
          try
            set tPos to player position
          end try

          set tState to "stopped"
          try
            set tState to (player state as text)
          end try

          set tShuffle to "false"
          try
            set tShuffle to (shuffle enabled as text)
          end try

          set tRepeat to "off"
          try
            set tRepeat to (song repeat as text)
          end try

          set tID to ""
          try
            set tID to persistent ID of currentTrack as text
          end try

          return "title=" & tName & linefeed & ¬
                 "artist=" & tArtist & linefeed & ¬
                 "album=" & tAlbum & linefeed & ¬
                 "duration=" & tDuration & linefeed & ¬
                 "position=" & tPos & linefeed & ¬
                 "state=" & tState & linefeed & ¬
                 "volume=" & tVol & linefeed & ¬
                 "shuffle=" & tShuffle & linefeed & ¬
                 "repeat=" & tRepeat & linefeed & ¬
                 "trackID=" & tID
        end tell
        """
    }

    private var spotifyNowPlayingScript: String {
        """
        if application "Spotify" is not running then return "NOT_RUNNING"
        set tVol to output volume of (get volume settings)

        tell application "Spotify"
          if player state is stopped then return "NO_TRACK"
          try
            set currentTrack to current track
          on error
            return "NO_TRACK"
          end try

          set tName to ""
          try
            set tName to name of currentTrack as text
          end try

          set tArtist to ""
          try
            set tArtist to artist of currentTrack as text
          end try

          set tAlbum to ""
          try
            set tAlbum to album of currentTrack as text
          end try

          set tDuration to 0
          try
            set tDuration to duration of currentTrack
          end try

          set tPos to 0
          try
            set tPos to player position
          end try

          set tState to "stopped"
          try
            set tState to (player state as text)
          end try

          set tShuffle to "false"
          try
            set tShuffle to (shuffling as text)
          end try

          set tRepeat to "false"
          try
            set tRepeat to (repeating as text)
          end try

          set tID to ""
          try
            set tID to (spotify url of currentTrack) as text
          end try

          set tArtworkURL to ""
          try
            set tArtworkURL to (artwork url of currentTrack) as text
          end try

          return "title=" & tName & linefeed & ¬
                 "artist=" & tArtist & linefeed & ¬
                 "album=" & tAlbum & linefeed & ¬
                 "duration=" & tDuration & linefeed & ¬
                 "position=" & tPos & linefeed & ¬
                 "state=" & tState & linefeed & ¬
                 "volume=" & tVol & linefeed & ¬
                 "shuffle=" & tShuffle & linefeed & ¬
                 "repeat=" & tRepeat & linefeed & ¬
                 "trackID=" & tID & linefeed & ¬
                 "artworkURL=" & tArtworkURL
        end tell
        """
    }

    /// AppleScript の key=value 複数行を辞書へ変換します。
    static func keyValuePayload(from raw: String) -> [String: String] {
        var parsed: [String: String] = [:]
        raw.components(separatedBy: .newlines).forEach { line in
            guard let separator = line.firstIndex(of: "=") else { return }
            let key = String(line[..<separator])
            let valueStart = line.index(after: separator)
            parsed[key] = String(line[valueStart...])
        }
        return parsed
    }

    /// Apple Music / Spotify の値の単位差を吸収して TrackInfo を作ります。
    static func trackInfo(from raw: String, source: String) -> TrackInfo? {
        let parsed = keyValuePayload(from: raw)
        guard parsed["title"] != nil || parsed["trackID"] != nil else { return nil }

        let isSpotify = source.lowercased() == Player.spotify.rawValue
        let rawTrackID = parsed["trackID"] ?? ""
        let trackID: String?
        if rawTrackID.isEmpty {
            trackID = nil
        } else if isSpotify, !rawTrackID.hasPrefix("spotify:") {
            trackID = "spotify:\(rawTrackID)"
        } else {
            trackID = rawTrackID
        }
        let rawDuration = Double(parsed["duration"] ?? "")
        let state = parsed["state"]?.lowercased() ?? ""

        return TrackInfo(
            title: parsed["title"] ?? "",
            artist: parsed["artist"] ?? "",
            album: parsed["album"] ?? "",
            duration: rawDuration.map { isSpotify ? $0 / 1_000 : $0 },
            position: Double(parsed["position"] ?? ""),
            isPlaying: state.contains("playing") || state.contains("再生"),
            volume: Int(parsed["volume"] ?? "") ?? 50,
            brightness: nil,
            shuffleEnabled: Self.booleanValue(parsed["shuffle"]),
            repeatMode: Self.normalizedRepeatMode(parsed["repeat"]),
            trackID: trackID,
            artworkBase64: nil
        )
    }

    private static func booleanValue(_ rawValue: String?) -> Bool {
        let value = rawValue?.lowercased() ?? ""
        return value == "true" || value == "yes" || value == "1"
    }

    /// プレイヤー間の表記揺れを iPhone 側の `off/one/all` に正規化します。
    private static func normalizedRepeatMode(_ rawValue: String?) -> String {
        let value = rawValue?.lowercased() ?? "off"
        if value.contains("one") || value.contains("1") || value.contains("single") || value.contains("ひとつ") || value.contains("1曲") {
            return "one"
        }
        if value.contains("all") || value.contains("すべて") || booleanValue(value) {
            return "all"
        }
        return "off"
    }

    /// Apple Music の埋め込みアートワークを曲単位でキャッシュします。
    private func cachedMusicArtwork(trackID: String, shouldFetch: Bool) -> String? {
        if let cached = artworkCache[.music]?[trackID] {
            return cached.base64EncodedString()
        }
        guard shouldFetch,
              let sourceData = fetchMusicArtworkData(),
              let artwork = ArtworkImageEncoder.encodeForRemote(sourceData) else {
            return nil
        }
        artworkCache[.music, default: [:]][trackID] = artwork
        return artwork.base64EncodedString()
    }

    /// Spotify の HTTPS アートワークを非同期取得し、次回ポーリングから返します。
    private func cachedSpotifyArtwork(trackID: String, artworkURL: URL?) -> String? {
        if let cached = artworkCache[.spotify]?[trackID] {
            return cached.base64EncodedString()
        }
        guard let artworkURL else { return nil }
        loadSpotifyArtwork(trackID: trackID, artworkURL: artworkURL)
        return nil
    }

    /// 同じ Spotify 曲の並行ダウンロードを一つにまとめ、完了待ちへ同じ画像を返します。
    private func loadSpotifyArtwork(
        trackID: String,
        artworkURL: URL,
        completion: ((Data?) -> Void)? = nil
    ) {
        if let cached = artworkCache[.spotify]?[trackID] {
            completion?(cached)
            return
        }
        if spotifyArtworkWaiters[trackID] != nil {
            if let completion {
                spotifyArtworkWaiters[trackID, default: []].append(completion)
            }
            return
        }

        spotifyArtworkWaiters[trackID] = completion.map { [$0] } ?? []
        var request = URLRequest(url: artworkURL)
        request.timeoutInterval = 8
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            self.scriptQueue.async {
                let encoded: Data?
                if let response = response as? HTTPURLResponse,
                   (200..<300).contains(response.statusCode),
                   let data,
                   !data.isEmpty,
                   data.count <= 32 * 1024 * 1024 {
                    encoded = ArtworkImageEncoder.encodeForRemote(data)
                } else {
                    encoded = nil
                }

                if let encoded {
                    self.artworkCache[.spotify, default: [:]][trackID] = encoded
                }
                let waiters = self.spotifyArtworkWaiters.removeValue(forKey: trackID) ?? []
                waiters.forEach { $0(encoded) }
            }
        }.resume()
    }

    /// Apple Music のアートワークを要求ごとの一時ファイルへ書き出して読み込みます。
    private func fetchMusicArtworkData() -> Data? {
        let tempPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("musicdeck-artwork-\(UUID().uuidString).bin")
            .path
        let script = """
        tell application "Music"
          try
            set currentTrack to current track
            if currentTrack is missing value then return ""
            if (count of artworks of currentTrack) is 0 then return ""

            set artData to raw data of artwork 1 of currentTrack
            set tempPath to "\(tempPath)"
            set outFile to open for access (POSIX file tempPath) with write permission
            try
              set eof outFile to 0
              write artData to outFile
            on error
              close access outFile
              error
            end try
            close access outFile

            set base64Value to do shell script "/usr/bin/base64 < " & quoted form of tempPath & " | tr -d '\n'"
            do shell script "/bin/rm -f " & quoted form of tempPath
            return base64Value
          on error
            try
              close access (POSIX file "\(tempPath)")
            end try
            return ""
          end try
        end tell
        """

        defer { try? FileManager.default.removeItem(atPath: tempPath) }
        guard let value = runScript(script, player: .music), !value.isEmpty else { return nil }
        return Data(base64Encoded: value)
    }

    private func isRunning(_ player: Player) -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == player.bundleIdentifier && !$0.isTerminated
        }
    }

    private func frontmostPlayer() -> Player? {
        guard let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
            return nil
        }
        return Player.allCases.first { $0.bundleIdentifier == bundleIdentifier }
    }

    /// Apple Events 権限をプレイヤー単位で確認し、必要に応じて macOS の許可ダイアログを出します。
    private func hasAutomationPermission(for player: Player, promptIfNeeded: Bool) -> Bool {
        let permissionState = automationPermissionState(for: player, promptIfNeeded: promptIfNeeded)
        if permissionState == .denied {
            lastAutomationError = MusicAccessError
                .notAuthorized(applicationName: player.applicationName)
                .localizedDescription
            return false
        }
        return true
    }

    private func automationPermissionState(
        for player: Player,
        promptIfNeeded: Bool
    ) -> MusicAutomationPermissionState {
        let target = NSAppleEventDescriptor(bundleIdentifier: player.bundleIdentifier)
        guard let aeDesc = target.aeDesc else {
            // 対象アプリが一度も起動されていない等の理由で aeDesc が取得できない場合、
            // 拒否されているわけではないため、利用時の確認ダイアログを待ちます。
            return .actionRequired
        }

        let status = AEDeterminePermissionToAutomateTarget(
            aeDesc,
            AEEventClass(kCoreEventClass),
            AEEventID(kAEOpenApplication),
            promptIfNeeded
        )
        switch status {
        case noErr:
            return .granted
        case -1743: // errAEEventNotAllowed (拒否)
            return .denied
        default:
            return .actionRequired
        }
    }

    /// AppleScript は直列キューで実行し、同時実行によるプレイヤー側の応答不安定さを避けます。
    @discardableResult
    private func runScript(_ source: String, player: Player? = nil) -> String? {
        let result = MusicScriptRunner.run(source)
        if result.error?.contains("(-1743)") == true, let player {
            lastAutomationError = MusicAccessError
                .notAuthorized(applicationName: player.applicationName)
                .localizedDescription
        }
        return result.output
    }

    private func performOnScriptQueue<T>(_ action: () -> T) -> T {
        if DispatchQueue.getSpecific(key: scriptQueueKey) != nil {
            return action()
        }
        return scriptQueue.sync(execute: action)
    }

    /// 権限エラーなど、最後に UI へ出すべき AppleScript エラー文を返します。
    func lastErrorMessage() -> String? {
        performOnScriptQueue { lastAutomationError }
    }
}
