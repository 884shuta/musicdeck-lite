import Foundation

/// アプリ内の表示文言を `Localizable.strings` から取得する薄いラッパーです。
enum L10n {
    /// 引数なしの文言キーを現在のロケールに合わせて解決します。
    static func tr(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    /// `%@` や `%d` を含む文言キーへ値を差し込んで返します。
    static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), locale: Locale.current, arguments: arguments)
    }
}
