#if os(iOS)
import SwiftUI

private struct MiniPlayerLiftKey: EnvironmentKey {
    static let defaultValue: VinylMiniPlayerLift? = nil
}

extension EnvironmentValues {
    var miniPlayerLift: VinylMiniPlayerLift? {
        get { self[MiniPlayerLiftKey.self] }
        set { self[MiniPlayerLiftKey.self] = newValue }
    }
}

/// Keep the original gesture in the dock's window until the finger lifts.
/// A UIKit presentation during tracking would cancel that gesture.
@MainActor
final class VinylMiniPlayerLift: ObservableObject {
    let motion = VinylCoverMotion()
    private enum Phase { case idle, tracking, returning, committing }
    @Published private var phase: Phase = .idle
    var visible: Bool { phase != .idle }

    func update(_ drag: DragGesture.Value) {
        guard phase != .committing, motion.canPreview else { return }
        let hit = CGRect(origin: drag.startLocation, size: CGSize(width: 1, height: 1))
        let source = NowPlayingZoomSource.source(within: hit)?.frame
        let p = VinylPlayerGeometry.liftProgress(translation: drag.translation,
                                               sourceY: source?.minY ?? drag.startLocation.y)
        guard p > 0 else { cancelTracking(); return }
        motion.preview(at: p, source: source)
        if phase != .tracking { phase = .tracking }
    }

    func commit() {
        if phase == .tracking { phase = .committing }
    }

    func cancelTracking() {
        guard phase == .tracking else { return }
        phase = .returning
        motion.returnToBar { [weak self] in self?.phase = .idle }
    }

    func handOff() -> Bool {
        let continueFromFinger = phase == .committing
        if visible { phase = .idle }
        return continueFromFinger
    }
}

/// The same mask, label and grooves are drawn in both windows. Only the
/// presented player mounts lyrics, video, scrubber and audio route views.
struct VinylLiftPreview: View {
    @ObservedObject var lift: VinylMiniPlayerLift
    @Environment(\.colorScheme) private var scheme
    @AppStorage(NowPlayingControlMetrics.volumePreferenceKey)
    private var showsVolume = NowPlayingControlMetrics.mobileVolumeDefault

    var body: some View {
        if lift.visible {
            GeometryReader { geo in
                let insets = geo.safeAreaInsets
                let size = CGSize(width: geo.size.width, height: geo.size.height + insets.top + insets.bottom)
                let layout = VinylPlayerGeometry(size: size, top: insets.top, bottom: insets.bottom, showsVolume: showsVolume)
                VinylPlayerStage(motion: lift.motion, layout: layout, scheme: scheme, image: nil,
                                 showsRecord: true, close: {}, toggle: {}) {
                    Color.clear
                } panel: { EmptyView() } footer: { EmptyView() } wide: { EmptyView() }
                .position(x: size.width / 2, y: size.height / 2 - insets.top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transaction { $0.animation = nil }
        }
    }
}
#endif
