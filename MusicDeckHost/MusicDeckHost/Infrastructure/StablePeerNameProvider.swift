import Foundation
import SystemConfiguration

enum StablePeerNameProvider {
    private static let identifierKey = "MusicDeckHost.stablePeerIdentifier.v1"
    private static let peerNameKey = "MusicDeckHost.stablePeerName.v1"
    private static let maximumDisplayNameByteCount = 63

    static func loadOrCreate(
        defaults: UserDefaults = .standard,
        hostName: String = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    ) -> String {
        if let storedPeerName = defaults.string(forKey: peerNameKey),
           !storedPeerName.isEmpty,
           storedPeerName.utf8.count <= maximumDisplayNameByteCount {
            return storedPeerName
        }

        let identifier: String
        if let stored = defaults.string(forKey: identifierKey), !stored.isEmpty {
            identifier = stored
        } else {
            identifier = String(UUID().uuidString.prefix(8)).uppercased()
            defaults.set(identifier, forKey: identifierKey)
        }
        let displayName = makeDisplayName(hostName: hostName, identifier: identifier)
        // Mac の表示名が後から変わっても、QR の `name` と広告名が変化しないよう
        // 実際に利用する表示名そのものを永続化する。
        defaults.set(displayName, forKey: peerNameKey)
        return displayName
    }

    static func makeDisplayName(hostName: String, identifier: String) -> String {
        let trimmedHostName = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedHostName.isEmpty ? "Mac" : trimmedHostName
        let suffix = "-MusicDeck-\(identifier)"
        var prefix = baseName

        while !prefix.isEmpty,
              (prefix + suffix).utf8.count > maximumDisplayNameByteCount {
            prefix.removeLast()
        }

        let displayName = prefix + suffix
        if displayName.utf8.count <= maximumDisplayNameByteCount {
            return displayName
        }
        return String(identifier.prefix(maximumDisplayNameByteCount))
    }
}
