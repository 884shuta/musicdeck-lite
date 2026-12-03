import Foundation

enum LiteCredentialStore {
    enum StoreError: Error { case invalidSecret }

    struct Credential: Codable {
        let token: String
        let transportSecret: Data
    }

    private static func fileURL() throws -> URL {
        let manager = FileManager.default
        let base = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent("MusicDeckLite", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("credentials-v1.json")
    }

    private static func loadAll() -> [String: Credential] {
        guard let url = try? fileURL(),
              let data = try? Data(contentsOf: url),
              let credentials = try? JSONDecoder().decode([String: Credential].self, from: data) else {
            return [:]
        }
        return credentials
    }

    static func credential(for endpoint: MusicDeckEndpoint) -> Credential? {
        guard let credential = loadAll()[endpoint.key],
              !credential.token.isEmpty,
              credential.transportSecret.count == MusicDeckTransportSecurity.keyLength else { return nil }
        return credential
    }

    static func save(token: String, transportSecret: Data, for endpoint: MusicDeckEndpoint) throws {
        guard transportSecret.count == MusicDeckTransportSecurity.keyLength else {
            throw StoreError.invalidSecret
        }
        var credentials = loadAll()
        credentials[endpoint.key] = Credential(token: token, transportSecret: transportSecret)
        try write(credentials)
    }

    static func deleteToken(for endpoint: MusicDeckEndpoint) {
        var credentials = loadAll()
        credentials.removeValue(forKey: endpoint.key)
        try? write(credentials)
    }

    static func deleteAll() {
        guard let url = try? fileURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func write(_ credentials: [String: Credential]) throws {
        let url = try fileURL()
        let data = try JSONEncoder().encode(credentials)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        var resourceURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try resourceURL.setResourceValues(values)
    }
}

enum LastMusicDeckStore {
    private static let key = "MusicDeckLite.lastEndpoint"

    static func load() -> MusicDeckEndpoint? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(MusicDeckEndpoint.self, from: data)
    }

    static func save(_ endpoint: MusicDeckEndpoint) {
        guard let data = try? JSONEncoder().encode(endpoint) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// QRで別のMacへ切り替えたときに、ひとつ前の接続先へ戻るための履歴。
enum PreviousMusicDeckStore {
    private static let key = "MusicDeckLite.previousEndpoint"

    static func load() -> MusicDeckEndpoint? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(MusicDeckEndpoint.self, from: data)
    }

    static func save(_ endpoint: MusicDeckEndpoint) {
        guard let data = try? JSONEncoder().encode(endpoint) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

enum LiteAppReset {
    static func reset() {
        LiteCredentialStore.deleteAll()
        LastMusicDeckStore.clear()
        PreviousMusicDeckStore.clear()

        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "MusicDeckLite.macSetup.completed")
        defaults.removeObject(forKey: "MusicDeckLite.background.mode")
        defaults.removeObject(forKey: "MusicDeckLite.background.solidColor")
        defaults.removeObject(forKey: "MusicDeckLite.design.standardizeDeckLandscape")
    }
}
