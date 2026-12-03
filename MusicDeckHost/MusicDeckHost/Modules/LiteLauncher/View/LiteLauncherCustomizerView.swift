import AppKit
import SwiftUI
import Combine
import Foundation
import MultipeerConnectivity

struct LiteLauncherCustomizerView: View {
    @StateObject private var presenter: LiteLauncherPresenter
    init(presenter: LiteLauncherPresenter) {
        _presenter = StateObject(wrappedValue: presenter)
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("いつものアプリを、ワンタップで。")
                            .font(.system(size: 24, weight: .semibold))
                        Text("8つのショートカットを選択。変更は接続中のiPhoneにすぐ反映されます。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                        ForEach(presenter.liteAppSlots) { slot in
                            slotRow(slot)
                        }
                    }
                }
                .frame(maxWidth: 1100, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
            .background(DesignTokens.parchment)
            .navigationTitle("アプリのショートカット")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                        .buttonStyle(ActionBlueCompactPillStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .tint(DesignTokens.linkBlue)
        .frame(minWidth: 360, minHeight: 400)
    }

    private func slotRow(_ slot: LiteAppSlot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                icon(for: slot)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ショートカット \(slot.slot + 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(slot.isConfigured ? (slot.title ?? "App") : "アプリを追加")
                        .font(.headline)
                        .lineLimit(1)
                        .help(slot.isConfigured ? (slot.title ?? "App") : "アプリを追加")
                }
                Spacer(minLength: 0)
            }

            HStack {
                Button(slot.isConfigured ? "アプリを変更" : "アプリを選択") {
                    presenter.chooseApplication(for: slot.slot)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("ショートカット \(slot.slot + 1)のアプリを選択")
                Spacer()
                if slot.isConfigured {
                    Button(role: .destructive) {
                        presenter.clearLiteApplication(slot: slot.slot)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .frame(width: 32, height: 32)
                    .help("この枠を空にする")
                    .accessibilityLabel("ショートカット \(slot.slot + 1)を空にする")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DesignTokens.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private func icon(for slot: LiteAppSlot) -> some View {
        if let base64 = slot.iconDataBase64,
           let data = Data(base64Encoded: base64),
           let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(DesignTokens.actionBlue.opacity(0.07))
                .frame(width: 42, height: 42)
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(DesignTokens.linkBlue)
                }
        }
    }

}
