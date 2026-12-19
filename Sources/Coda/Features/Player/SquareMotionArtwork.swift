import SwiftUI
import AVFoundation

/// Shares the album cache with the Lock Screen but keeps the square and tall cuts separate.
struct SquareMotionArtwork: View {
    let track: Track
    let playing: Bool
    @Environment(\.scenePhase) private var phase
    @State private var url: URL?
    @State private var loadedKey: String?
    private var key: String? { MotionCoverStore.albumKey(track) }

    var body: some View {
        Color.clear
            .overlay {
                if let url, let key, key == loadedKey {
                    LoopingVideo(url: url, playing: playing && phase == .active, onReady: {})
                        .id(url)
                }
            }
            .task(id: track.id) {
                if loadedKey != key { url = nil; loadedKey = nil }
                guard let key else { return }
                if let cached = MotionCoverStore.shared.cached(for: track, format: .square) {
                    loadedKey = key
                    url = cached
                    return
                }
                do { try await Task.sleep(for: .milliseconds(480)) } catch { return }
                let result = await MotionCoverStore.shared.video(for: track, format: .square)
                guard !Task.isCancelled else { return }
                loadedKey = key
                url = result
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .clipped()
    }
}

#if os(macOS)
import AppKit

private struct LoopingVideo: NSViewRepresentable {
    let url: URL
    let playing: Bool
    let onReady: () -> Void

    func makeNSView(context: Context) -> SilentVideoView { SilentVideoView(url: url) }
    func updateNSView(_ view: SilentVideoView, context: Context) { view.playing = playing }
    static func dismantleNSView(_ view: SilentVideoView, coordinator: ()) { view.stop() }

    final class SilentVideoView: NSView {
        private let queue = AVQueuePlayer()
        private var looper: AVPlayerLooper?
        private let video = AVPlayerLayer()
        var playing = false {
            didSet { if oldValue != playing { updateRate() } }
        }

        init(url: URL) {
            super.init(frame: .zero)
            queue.isMuted = true
            queue.allowsExternalPlayback = false
            queue.preventsDisplaySleepDuringVideoPlayback = false
            video.videoGravity = .resizeAspectFill
            video.player = queue
            layer = video
            wantsLayer = true
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateRate()
        }
        private func updateRate() {
            if window != nil && playing { queue.play() } else { queue.pause() }
        }
        func stop() {
            looper?.disableLooping()
            queue.pause()
            queue.removeAllItems()
            video.player = nil
        }
    }
}
#endif
