import SwiftUI

/// 収まる文字列は静止し、長い文字列だけを1行のまま左へ送る。
struct DeckMarqueeText: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var cycleStartedAt = Date()

    private let pauseDuration: TimeInterval = 3
    private let pointsPerSecond: CGFloat = 30

    private var overflows: Bool {
        viewportWidth > 0 && textWidth > viewportWidth + 1
    }

    var body: some View {
        // このTextで1行分の高さを確保。表示と計測はoverlayに置き、
        // 長い文字列の自然幅が親のレイアウトを押し広げるのを防ぐ。
        Text(text)
            .lineLimit(1)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                viewportWidth = width
                cycleStartedAt = Date()
            }
            .overlay(alignment: .leading) {
                TimelineView(.animation(paused: !overflows || reduceMotion)) { context in
                    let offset = horizontalOffset(at: context.date)
                    Text(text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            textWidth = width
                            cycleStartedAt = Date()
                        }
                        .offset(x: offset)
                        .frame(width: viewportWidth, alignment: .leading)
                        .clipped()
                        .mask {
                            if overflows {
                                // 実際の文字領域の端でフェードし、空白の途中では切らない。
                                HStack(spacing: 0) {
                                    if offset < 0 {
                                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                            .frame(width: min(12, -offset))
                                    }
                                    Color.black
                                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                        .frame(width: min(12, viewportWidth / 4))
                                }
                            } else {
                                Color.black
                            }
                        }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .onChange(of: text) { _, _ in cycleStartedAt = Date() }
            .onChange(of: reduceMotion) { _, _ in cycleStartedAt = Date() }
    }

    private func horizontalOffset(at date: Date) -> CGFloat {
        guard overflows, !reduceMotion else { return 0 }
        let exitDuration = TimeInterval(textWidth / pointsPerSecond)
        let entryDuration = TimeInterval(viewportWidth / pointsPerSecond)
        let cycleDuration = pauseDuration + exitDuration + entryDuration
        let elapsed = max(0, date.timeIntervalSince(cycleStartedAt))
            .truncatingRemainder(dividingBy: cycleDuration)

        if elapsed < pauseDuration {
            return 0
        }
        let movingTime = elapsed - pauseDuration
        if movingTime < exitDuration {
            return -CGFloat(movingTime) * pointsPerSecond
        }
        // 全文が左端を抜けたら右端へ移す。画面内ではジャンプせず、
        // そのまま左揃えの位置まで流して次の3秒停止へ戻る。
        return viewportWidth - CGFloat(movingTime - exitDuration) * pointsPerSecond
    }
}
