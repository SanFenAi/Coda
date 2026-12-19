import SwiftUI

/// Measure only the visible line. Use a second pass solely when it overflows.
/// The same wrapper also works around individual artist navigation buttons.
struct PlaybackMarquee<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var naturalWidth: CGFloat = 0
    @State private var started = Date()
    let identity: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        if reduceMotion {
            content().lineLimit(1).truncationMode(.tail)
        } else {
            content()
                .lineLimit(1)
                .hidden()
                .accessibilityHidden(true)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        let distance = max(0, naturalWidth - proxy.size.width)
                        if distance > 1 && phase == .active {
                            TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
                                content()
                                    .fixedSize(horizontal: true, vertical: false)
                                    .offset(x: -Self.shift(distance, elapsed: time.date.timeIntervalSince(started)))
                                    .frame(height: proxy.size.height, alignment: .leading)
                            }
                        } else {
                            content()
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(height: proxy.size.height, alignment: .leading)
                        }
                    }
                    .clipped()
                }
                .background(alignment: .leading) {
                    content().fixedSize(horizontal: true, vertical: false)
                        .background(GeometryReader { proxy in
                            Color.clear.onAppear { naturalWidth = proxy.size.width }
                                .onChange(of: proxy.size.width) { naturalWidth = $0; started = Date() }
                        })
                        .hidden().accessibilityHidden(true).allowsHitTesting(false)
                }
                .onChange(of: identity) { _ in started = Date() }
                .onChange(of: phase) { _ in started = Date() }
        }
    }

    nonisolated static func shift(_ width: CGFloat, elapsed: TimeInterval) -> CGFloat {
        let travel = max(1.2, Double(width) / 28)
        let cycle = travel + 1.8
        let t = max(0, elapsed).truncatingRemainder(dividingBy: 2 * cycle)
        let progress = min(1, max(0, (t.truncatingRemainder(dividingBy: cycle) - 1.8) / travel))
        return width * CGFloat(t < cycle ? progress : 1 - progress)
    }
}
struct PlaybackMarqueeText: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        PlaybackMarquee(identity: value) { Text(verbatim: value) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: value))
    }
}

enum BarSwipe {
    enum Direction { case previous, next }
    static func direction(translation: CGSize, predicted: CGSize) -> Direction? {
        let x = translation.width
        guard abs(x) > abs(translation.height) * 1.4, abs(x) >= 22,
              abs(x) >= 48 || (abs(predicted.width) > 100 && predicted.width * x > 0) else { return nil }
        return x < 0 ? .next : .previous
    }
}

extension PlayerService {
    @MainActor
    func routeBarSwipe(_ value: DragGesture.Value) -> Bool {
        guard let direction = BarSwipe.direction(translation: value.translation,
                                                 predicted: value.predictedEndTranslation) else { return false }
        guard hasCurrentTrack else { return true }
        switch direction {
        case .previous:
            if !isFMMode { previous() }
        case .next: next()
        }
        return true
    }
}
