import AppKit

enum InstalledApplications {
    static func normalizedApplicationName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutExtension = (trimmed as NSString).deletingPathExtension
        return withoutExtension
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .filter { !$0.isWhitespace }
    }

    /// ユーザー・システム双方の標準アプリ配置先です。
    private static var applicationSearchRootURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    /// Utilities などのサブフォルダも含め、表示名から引けるアプリ URL の索引を一度だけ作ります。
    static func installedApplicationURLsByName() -> [String: URL] {
        let fileManager = FileManager.default
        var applicationsByName: [String: URL] = [:]

        for rootURL in applicationSearchRootURLs {
            guard let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            for case let url as URL in enumerator {
                guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame else { continue }
                let fileName = url.deletingPathExtension().lastPathComponent
                let bundle = Bundle(url: url)
                let displayNames = [
                    bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String,
                    bundle?.localizedInfoDictionary?["CFBundleName"] as? String,
                    bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                    bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
                    fileName
                ].compactMap { $0 }

                for displayName in displayNames {
                    let normalizedName = normalizedApplicationName(displayName)
                    if !normalizedName.isEmpty, applicationsByName[normalizedName] == nil {
                        applicationsByName[normalizedName] = url
                    }
                }
            }
        }

        return applicationsByName
    }
}
