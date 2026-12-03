import Foundation

/// 最後にペアリングした iPhone だけを UserDefaults の JSON として保存します。
///
/// Keychain にはアクセスしません。接続 token は同じ Mac の他プロセスから読み取られる
/// 可能性があるため、これは利便性を優先した保存方式です。
final class TokenStore {
    static let shared = TokenStore()

    private let defaults: UserDefaults
    private let storageKey: String
    private let legacyDevicesKey: String

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "lastPairedDevice.v1",
        legacyDevicesKey: String = "pairedDevices"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.legacyDevicesKey = legacyDevicesKey
    }

    /// 保存済みの最後の 1 台を復元します。
    ///
    /// 旧 UserDefaults 形式に複数台が残っている場合は、最も新しくペアリングした 1 台だけを
    /// 現在の形式へ移行します。Keychain の既存項目は読み出しも削除も行いません。
    func load() -> [PairedDevice] {
        if let data = defaults.data(forKey: storageKey),
           let device = try? JSONDecoder().decode(PairedDevice.self, from: data) {
            return [device]
        }

        return migrateLegacyDefaultsIfNeeded()
    }

    /// 指定された端末のうち最後の 1 台だけを保存します。
    func save(_ devices: [PairedDevice]) {
        guard let lastDevice = devices.max(by: { $0.createdAt < $1.createdAt }) else {
            defaults.removeObject(forKey: storageKey)
            return
        }

        guard let data = try? JSONEncoder().encode(lastDevice) else { return }
        defaults.set(data, forKey: storageKey)
        defaults.removeObject(forKey: legacyDevicesKey)
    }

    private func migrateLegacyDefaultsIfNeeded() -> [PairedDevice] {
        guard let data = defaults.data(forKey: legacyDevicesKey),
              let devices = try? JSONDecoder().decode([PairedDevice].self, from: data),
              let lastDevice = devices.max(by: { $0.createdAt < $1.createdAt }) else {
            return []
        }

        save([lastDevice])
        return [lastDevice]
    }
}
