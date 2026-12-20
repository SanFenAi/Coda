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
                            TimelineView(.animation) { time in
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

/// A recognized drag never becomes a tap, even if the finger returns to its
/// starting point. Short drags and diagonal motions intentionally do nothing.
enum MiniPlayerInput {
    case tap
    case drag(translation: CGSize, predicted: CGSize)

    enum Action: Equatable { case open, previous, next }

    static let dragDistance: CGFloat = 10

    func action(canGoBack: Bool) -> Action? {
        switch self {
        case .tap:
            return .open
        case let .drag(translation, predicted):
            let x = translation.width, y = translation.height
            let dx = abs(x), dy = abs(y)
            if dx > dy * 1.8 {
                // Require actual movement even for a high-velocity flick.
                let flick = dx >= 36 && abs(predicted.width) >= 130 && predicted.width * x > 0
                guard dx >= 56 || flick else { return nil }
                if x < 0 { return .next }
                return canGoBack ? .previous : nil
            }
            // Preserve pull-up to open, without promoting a diagonal song swipe.
            if y < 0, dy > dx * 2, dy >= 44 || (dy >= 32 && predicted.height <= -115) {
                return .open
            }
            return nil
        }
    }
}

/// Apply only to the cover and text. The transport controls, favorite button
/// and scrubber are siblings, so a drag on them cannot also skip a track.
struct MiniPlayerButtonStyle: PrimitiveButtonStyle {
    let player: PlayerService

    func makeBody(configuration: Configuration) -> some View {
        MiniPlayerInputSurface(configuration: configuration, player: player)
    }
}

private struct MiniPlayerInputSurface: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let player: PlayerService
    @Environment(\.isEnabled) private var enabled
    @GestureState private var dragging = false
    #if os(iOS)
    @Environment(\.miniPlayerLift) private var lift
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif

    var body: some View {
        configuration.label
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: MiniPlayerInput.dragDistance, coordinateSpace: .global)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in
                        #if os(iOS)
                        guard enabled, player.hasCurrentTrack, !player.showNowPlaying,
                              verticalSize != .compact, !reduceMotion else { return }
                        lift?.update(value)
                        #endif
                    }
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        guard enabled, player.hasCurrentTrack else { return }
                        let input: MiniPlayerInput
                        switch result {
                        case .first(let drag):
                            input = .drag(translation: drag.translation, predicted: drag.predictedEndTranslation)
                        case .second:
                            input = .tap
                        }
                        let action = input.action(canGoBack: !player.isFMMode)
                        #if os(iOS)
                        if action == .open, case .first(let drag) = result {
                            lift?.commit(drag)
                        } else {
                            lift?.cancelTracking()
                        }
                        #endif
                        switch action {
                        case .open: configuration.trigger()
                        case .previous: player.previous()
                        case .next: player.next()
                        case nil: break
                        }
                    }
            )
            #if os(iOS)
            // Cancellation resets GestureState without delivering onEnded.
            .onChange(of: dragging) { active in
                if !active { lift?.cancelTracking() }
            }
            .onDisappear { lift?.cancelTracking() }
            .accessibilityAction(named: Text("上一首")) {
                if enabled && player.hasCurrentTrack && !player.isFMMode { player.previous() }
            }
            .accessibilityAction(named: Text("下一首")) {
                if enabled && player.hasCurrentTrack { player.next() }
            }
            #endif
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if enabled && player.hasCurrentTrack { configuration.trigger() }
            }
    }
}
