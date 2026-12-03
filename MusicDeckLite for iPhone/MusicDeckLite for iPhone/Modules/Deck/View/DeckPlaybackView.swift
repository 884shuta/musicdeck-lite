//
//  DeckPlaybackView.swift
//  MusicDeckLite for iPhone
//

import SwiftUI
import UIKit

struct DeckArtworkView: View {
    let artworkBase64: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var decodeID: UUID?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else {
                DeckArtworkPlaceholder()
                    .transition(.opacity)
            }
        }
        .clipShape(Rectangle())
        .overlay {
            Rectangle()
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        .background {
            DeckArtworkBacklight(image: image)
        }
        .accessibilityHidden(true)
        .animation(
            .easeInOut(duration: reduceMotion ? 0.2 : DeckDesign.artworkTransitionDuration),
            value: artworkBase64
        )
        .onAppear(perform: decodeArtwork)
        .onChange(of: artworkBase64) { _, _ in decodeArtwork() }
    }

    private func decodeArtwork() {
        let requestID = UUID()
        decodeID = requestID

        guard let artworkBase64 else {
            withAnimation(.easeInOut(duration: DeckDesign.artworkTransitionDuration)) {
                image = nil
            }
            return
        }

        Task.detached(priority: .utility) {
            let decodedImage = ArtworkImagePipeline.image(from: artworkBase64)
            await MainActor.run {
                guard decodeID == requestID else { return }
                withAnimation(.easeInOut(duration: DeckDesign.artworkTransitionDuration)) {
                    image = decodedImage
                }
            }
        }
    }
}

/// ジャケットの色をぼかし、背面から光が漏れるような二層のバックライト。
/// 表面の写真だけを矩形に切り抜き、光はその外側へ広げます。
private struct DeckArtworkBacklight: View {
    let image: UIImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                lightSource
                    .blur(radius: max(12, side * 0.055))
                    .opacity(colorScheme == .dark ? 0.85 : 0.60)

                lightSource
                    .scaleEffect(1.08)
                    .blur(radius: max(20, side * 0.13))
                    .opacity(colorScheme == .dark ? 0.55 : 0.32)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var lightSource: some View {
        GeometryReader { geometry in
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .saturation(1.45)
                        .brightness(0.10)
                } else {
                    // 写真のない時も、淡い青・紫の光で背面の奥行きを保ちます。
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.76, blue: 0.91),
                                 Color(red: 0.57, green: 0.49, blue: 0.92),
                                 Color(red: 0.91, green: 0.61, blue: 0.73)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
    }
}

private struct DeckArtworkPlaceholder: View {
    var body: some View {
        Color.primary.opacity(0.045)
        .overlay {
            Image(systemName: "music.note")
                .font(.system(size: 56, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
        }
    }
}

struct DeckTrackControls: View {
    let track: TrackInfo
    let usesCompactControls: Bool
    var stacksPlaybackVertically = false
    var showsSettings = true
    var isPerformingCommand = false
    let onSettings: () -> Void
    let onCommand: (String, Double?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var playbackFeedback = false
    @State private var navigationFeedback = false
    @Environment(\.deckButtonColorTheme) private var buttonColorTheme

    private var subtitle: String {
        [track.artist, track.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: stacksPlaybackVertically ? DeckDesign.xs : usesCompactControls ? 6 : 8) {
            HStack(alignment: .center, spacing: DeckDesign.sm) {
                VStack(alignment: .leading, spacing: 3) {
                    DeckMarqueeText(text: track.title)
                        .font(usesCompactControls ? .headline : .title2.weight(.bold))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if !subtitle.isEmpty {
                        DeckMarqueeText(text: subtitle)
                            .font(usesCompactControls ? .caption : .subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if showsSettings {
                    DeckSettingsControl(contentColorScheme: colorScheme, isPerformingCommand: isPerformingCommand, action: onSettings)
                }
            }

            if usesCompactControls && !stacksPlaybackVertically {
                HStack(spacing: DeckDesign.md) {
                    DeckSeekBar(track: track, onCommand: onCommand)
                        .disabled(isPerformingCommand)
                    transportControls
                        .frame(width: 156)
                }
            } else {
                DeckSeekBar(track: track, usesCompactLayout: stacksPlaybackVertically, onCommand: onCommand)
                    .disabled(isPerformingCommand)
                transportControls
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: playbackFeedback)
        .sensoryFeedback(.selection, trigger: navigationFeedback)
    }

    private var transportControls: some View {
        HStack(spacing: 8) {
            playbackButton(systemName: "backward.fill", accessibilityLabel: "前の曲", primary: false) {
                navigationFeedback.toggle()
                onCommand("previousTrack", nil)
            }
            playbackButton(systemName: track.isPlaying ? "pause.fill" : "play.fill", accessibilityLabel: track.isPlaying ? "一時停止" : "再生", primary: true) {
                playbackFeedback.toggle()
                onCommand("playPause", nil)
            }
            playbackButton(systemName: "forward.fill", accessibilityLabel: "次の曲", primary: false) {
                navigationFeedback.toggle()
                onCommand("nextTrack", nil)
            }
        }
    }

    private func playbackButton(
        systemName: String,
        accessibilityLabel: String,
        primary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(
                    .system(
                        size: stacksPlaybackVertically ? (primary ? 36 : 32) : primary
                            ? (usesCompactControls ? 26 : 32)
                            : (usesCompactControls ? 23 : 28),
                        weight: .semibold
                    )
                )
                .symbolRenderingMode(.hierarchical)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity)
                .frame(height: stacksPlaybackVertically ? 52 : usesCompactControls ? 48 : 60)
                .foregroundStyle(buttonColorTheme.icon)
                .contentShape(Rectangle())
        }
        .disabled(isPerformingCommand)
        .buttonStyle(DeckPressableButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .frame(maxWidth: .infinity)
    }

}

private struct DeckSeekBar: View {
    let track: TrackInfo
    var isInteractive = true
    var usesCompactLayout = false
    let onCommand: (String, Double?) -> Void

    @State private var position: Double = 0
    @State private var isEditing = false
    @State private var editingFeedback = false
    @Environment(\.deckButtonColorTheme) private var buttonColorTheme

    private let seekStep = 1.0
    private let accessibilitySeekStep = 10.0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if isInteractive {
                    GeometryReader { geometry in
                        progressBar
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        if !isEditing { handleEditingChanged(true) }
                                        updatePosition(at: value.location.x, width: geometry.size.width)
                                    }
                                    .onEnded { value in
                                        updatePosition(at: value.location.x, width: geometry.size.width)
                                        handleEditingChanged(false)
                                    }
                            )
                    }
                        .frame(height: 44)
                        .disabled(track.duration <= 0)
                        .accessibilityHint("上下にスワイプすると10秒ずつ変更します")
                        .accessibilityAdjustableAction { direction in
                            guard track.duration > 0 else { return }
                            let delta = direction == .increment ? accessibilitySeekStep : -accessibilitySeekStep
                            let value = min(max(position + delta, 0), track.duration)
                            position = value
                            onCommand("seek", value)
                        }
                } else {
                    progressBar
                        .frame(height: 5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("再生位置")
            .accessibilityValue("現在 \(formattedTime(position))、総時間 \(formattedTime(track.duration))")
            .overlay(alignment: .bottom) {
                if usesCompactLayout {
                    // 横向きでは44ptの操作領域内に時刻を収め、写真用の高さを確保する。
                    timeLabels
                        .allowsHitTesting(false)
                }
            }

            if !usesCompactLayout {
                timeLabels
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .onAppear { position = track.position }
        .onChange(of: track.position) { _, newPosition in
            guard !isEditing else { return }
            position = newPosition
        }
        .onChange(of: track.duration) { _, duration in
            guard !isEditing else { return }
            position = min(position, duration)
        }
        .sensoryFeedback(.selection, trigger: editingFeedback)
    }

    private var timeLabels: some View {
        HStack {
            Text(formattedTime(position))
            Spacer(minLength: 4)
            Text("-\(formattedTime(max(track.duration - position, 0)))")
        }
        .accessibilityHidden(true)
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            let progress = min(max(position / max(track.duration, 1), 0), 1)
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.gray.opacity(0.35))
                Rectangle()
                    .fill(buttonColorTheme.icon)
                    .frame(width: geometry.size.width * progress)
            }
            .frame(height: 5)
            .frame(maxHeight: .infinity, alignment: usesCompactLayout ? .top : .center)
            .padding(.top, usesCompactLayout ? 16 : 0)
            .contentShape(Rectangle())
        }
    }

    private func handleEditingChanged(_ editing: Bool) {
        isEditing = editing
        editingFeedback.toggle()

        guard !editing else { return }
        let value = min(max(position.rounded(), 0), track.duration)
        position = value
        onCommand("seek", value)
    }

    private func updatePosition(at x: CGFloat, width: CGFloat) {
        guard width > 0, track.duration > 0 else { return }
        let fraction = min(max(Double(x / width), 0), 1)
        position = min((fraction * track.duration / seekStep).rounded() * seekStep, track.duration)
    }

    private func formattedTime(_ seconds: Double) -> String {
        let wholeSeconds = max(Int(seconds.rounded(.down)), 0)
        let minutes = wholeSeconds / 60
        return String(format: "%d:%02d", minutes, wholeSeconds % 60)
    }
}
