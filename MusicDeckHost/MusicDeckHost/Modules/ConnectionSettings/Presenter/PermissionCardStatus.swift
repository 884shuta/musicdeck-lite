import SwiftUI

enum PermissionCardStatus {
    case granted
    case actionRequired
    case systemSettings
    case requesting

    var title: String {
        switch self {
        case .granted: "許可済み"
        case .actionRequired: "許可する"
        case .systemSettings: "設定を開く"
        case .requesting: "確認中"
        }
    }

    var helpText: String {
        switch self {
        case .granted: "この機能へのアクセスは許可されています。"
        case .actionRequired: "クリックしてアクセスを許可します。"
        case .systemSettings: "クリックしてシステム設定を開きます。"
        case .requesting: "macOSの確認を待っています。"
        }
    }

    var tint: Color {
        switch self {
        case .granted: .green
        case .actionRequired, .requesting: .orange
        case .systemSettings: .red
        }
    }

    var systemImage: String {
        switch self {
        case .granted: "checkmark.circle.fill"
        case .actionRequired: "arrow.right.circle.fill"
        case .systemSettings: "exclamationmark.triangle.fill"
        case .requesting: "clock.fill"
        }
    }
}
