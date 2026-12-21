#if os(iOS)
import AVFoundation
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
        // Keep the origin fixed if the system shifts the accessory mid-gesture.
        let source = phase == .tracking ? motion.source : motion.barFrame(at: drag.startLocation)
        let p = VinylPlayerGeometry.liftProgress(translation: drag.translation,
                                               sourceY: source?.minY ?? drag.startLocation.y)
        guard p > 0 else { cancelTracking(); return }
        motion.preview(at: p, source: source, velocityY: drag.velocity.height)
        if phase != .tracking { phase = .tracking }
    }

    func commit(_ drag: DragGesture.Value) {
        guard phase == .tracking else { return }
        // The last change may predate a long hold at the top.
        update(drag)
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

/// Match the presented player's layout through the last point of travel.
/// Keep the live lyrics panel, video and system route controls out of the dock.
struct VinylLiftPreview: View {
    @ObservedObject var lift: VinylMiniPlayerLift
    @EnvironmentObject private var player: PlayerService
    @Environment(\.colorScheme) private var scheme
    @AppStorage(NowPlayingControlMetrics.volumePreferenceKey)
    private var showsVolume = NowPlayingControlMetrics.mobileVolumeDefault

    var body: some View {
        if lift.visible {
            GeometryReader { geo in
                let insets = geo.safeAreaInsets
                let size = CGSize(width: geo.size.width, height: geo.size.height + insets.top + insets.bottom)
                let layout = VinylPlayerGeometry(size: size, top: insets.top, bottom: insets.bottom, showsVolume: showsVolume)
                let url = player.currentTrack?.album.picUrl?.resizedImageURL(1536)
                let image = url.flatMap { ImageCache.shared.cachedImage(for: $0) }
                VinylPlayerStage(motion: lift.motion, layout: layout, scheme: scheme, image: image,
                                 showsRecord: true, previewOnly: true, close: {}, toggle: {}) {
                    Color.clear
                } panel: {
                    EmptyView()
                } footer: {
                    VinylPlayerControls(layout: layout, ink: IOSMiniPlayerBar.fixedInk(for: scheme),
                                        showsRecord: true, showsLyrics: false, showsQueue: false,
                                        showsComments: false, previewOnly: true,
                                        onToggle: {}, onQueue: {}, onComments: {}, onCollect: {}, onOpen: { _ in }) {
                        VinylVolumePreview()
                    }
                } wide: { EmptyView() }
                .position(x: size.width / 2, y: size.height / 2 - insets.top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transaction { $0.animation = nil }
        }
    }
}

private struct VinylVolumePreview: View {
    var body: some View {
        let volume = Double(AVAudioSession.sharedInstance().outputVolume)
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            PlayerSliderRail(fraction: volume, trackHeight: 5)
            PlayerVolumeIcon(volume: volume)
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(height: 32)
    }
}
#endif
