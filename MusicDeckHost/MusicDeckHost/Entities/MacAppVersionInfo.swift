import Foundation

struct MacAppVersionInfo {
    let version: String
    let versionCode: Int

    static func current(in bundle: Bundle = .main) -> Self? {
        guard let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let rawCode = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let versionCode = Int(rawCode), versionCode > 0 else { return nil }
        return Self(version: version, versionCode: versionCode)
    }
}
