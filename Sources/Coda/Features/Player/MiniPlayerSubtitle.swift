import SwiftUI

/// The bar follows the same focused line and time offset as the full player.
/// It never starts a separate lyric fetch or advances on a wall-clock timer.
struct MiniPlayerLyric: Equatable {
    static let preferenceKey = "settings.showMiniPlayerLyrics"
    let text: String
    let start: TimeInterval
    let end: TimeInterval

    static func current(_ lyrics: ParsedLyrics?, index: Int?, enabled: Bool) -> Self? {
        guard enabled, let lyrics, !lyrics.isInstrumental, let index, lyrics.lines.indices.contains(index) else {
            return nil
        }
        let line = lyrics.lines[index]
        let text = line.text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty, line.time.isFinite else { return nil }
        let next = lyrics.lines.dropFirst(index + 1).first { $0.time.isFinite && $0.time > line.time }?.time
        let lastWord = line.words?.last?.end
        let end = next ?? lastWord ?? (line.time + 5)
        return Self(text: text, start: line.time, end: end.isFinite && end > line.time ? end : line.time + 5)
    }

    /// Hold the beginning and end briefly. Scrubbing and pausing use the
    /// cursor's actual playback time, including any user timing correction.
    func progress(at time: TimeInterval) -> Double {
        guard time.isFinite, end > start else { return 0 }
        let duration = min(end - start, 8)
        let hold = min(0.38, duration * 0.14)
        return min(1, max(0, (time - start - hold) / (duration - 2 * hold)))
    }
}

/// Only the second line observes the lyric cursor. The track title and the
/// tab bar's zoom source keep their identities across line changes.
struct MiniPlayerSubtitle: View {
    @ObservedObject private var cursor: LyricsCursor
    @AppStorage(MiniPlayerLyric.preferenceKey) private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var measured: Measurement?
    let player: PlayerService
    let fallback: String
    var inline: Bool
    var ink: Color?

    private struct Measurement: Equatable {
        var text: String
        var width: CGFloat
    }

    init(player: PlayerService, fallback: String, inline: Bool = false, ink: Color? = nil) {
        self.player = player
        self.fallback = fallback
        self.inline = inline
        self.ink = ink
        _cursor = ObservedObject(wrappedValue: player.lyricsCursor)
    }

    var body: some View {
        if let line = MiniPlayerLyric.current(player.lyrics, index: cursor.activeIndex, enabled: enabled) {
            lyric(line)
                .foregroundStyle(ink?.opacity(0.88) ?? Color.primary.opacity(0.84))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: line.text))
        } else if !inline {
            PlaybackMarqueeText(fallback)
                .foregroundStyle(ink?.opacity(0.62) ?? Color.secondary)
        }
    }

    @ViewBuilder
    private func lyric(_ line: MiniPlayerLyric) -> some View {
        let label = Text(verbatim: line.text).lineLimit(1).truncationMode(.tail)
        if reduceMotion {
            label.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            label.frame(maxWidth: .infinity, alignment: .leading)
                .hidden()
                .overlay {
                    GeometryReader { proxy in
                        let natural = measured?.text == line.text ? (measured?.width ?? 0) : 0
                        let overflow = max(0, natural - proxy.size.width)
                        if overflow > 1 {
                            TimelineView(.animation(minimumInterval: 1.0 / 24,
                                                    paused: phase != .active || !player.isPlaying || player.isBuffering || player.showNowPlaying)) { _ in
                                label.fixedSize(horizontal: true, vertical: false)
                                    .offset(x: -overflow * CGFloat(line.progress(at: cursor.playbackTime)))
                            }
                        } else {
                            label
                        }
                    }
                    .clipped()
                    .allowsHitTesting(false)
                }
                .background(alignment: .leading) {
                    label.fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: Measurement.self) { proxy in
                            Measurement(text: line.text, width: proxy.size.width)
                        } action: { measured = $0 }
                        .hidden().accessibilityHidden(true).allowsHitTesting(false)
                }
        }
    }
}
