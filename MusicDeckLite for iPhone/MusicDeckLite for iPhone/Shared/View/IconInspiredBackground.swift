//
//  IconInspiredBackground.swift
//  MusicDeckLite for iPhone
//

import SwiftUI

/// アプリアイコンの淡いブルーとガラスの質感を、Deck以外の画面に展開する背景。
struct IconInspiredBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.690, green: 0.833, blue: 0.980),
                        Color(red: 0.420, green: 0.670, blue: 0.985),
                        Color(red: 0.035, green: 0.090, blue: 0.180)
                    ],
                    startPoint: UnitPoint(x: 0.18, y: 0.02),
                    endPoint: UnitPoint(x: 0.82, y: 1.0)
                )

                RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.12, style: .continuous)
                    .fill(.white.opacity(0.20))
                    .frame(width: size.width * 1.14, height: size.height * 0.84)
                    .rotationEffect(.degrees(-8))
                    .offset(y: -size.height * 0.22)
                    .blur(radius: 18)

                RadialGradient(
                    colors: [.white.opacity(0.48), .white.opacity(0)],
                    center: UnitPoint(x: 0.15, y: 0.08),
                    startRadius: 8,
                    endRadius: max(size.width, size.height) * 0.72
                )

                RadialGradient(
                    colors: [Color(red: 0.18, green: 0.48, blue: 0.96).opacity(0.22), .clear],
                    center: UnitPoint(x: 0.86, y: 0.82),
                    startRadius: 10,
                    endRadius: max(size.width, size.height) * 0.68
                )

                LinearGradient(
                    colors: [.white.opacity(0.18), .clear, .white.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
