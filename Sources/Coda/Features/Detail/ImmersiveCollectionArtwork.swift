import SwiftUI

private struct ImmersiveCollectionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var immersiveCollection: Bool {
        get { self[ImmersiveCollectionKey.self] }
        set { self[ImmersiveCollectionKey.self] = newValue }
    }
}

#if os(iOS)
/// The still cover stays behind the muted movie until its first frame is ready.
struct ImmersiveCollectionArtwork: View {
    let artworkURL: String?
    let songs: [Track]
    let artist: ArtistMotionTarget?
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var video: URL?
    @State private var visible: URL?
    @State private var fetched: Request?

    private struct Request: Hashable {
        let enabled: Bool
        let artist: ArtistMotionTarget?
        let songs: [Int]
        let artwork: String?
    }
    private var request: Request {
        Request(enabled: settings.motionCoverEnabled && !reduceMotion, artist: artist,
                songs: songs.prefix(3).map(\.id), artwork: artworkURL)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.2)
                CachedAsyncImage(url: artworkURL?.resizedImageURL(1536), animated: false)
                    .scaledToFill()
                if request.enabled, request == fetched, let video {
                    LoopingVideo(url: video, playing: phase == .active, onReady: { visible = video })
                        .id(video)
                        .opacity(visible == video ? 1 : 0)
                        .animation(.easeInOut(duration: 0.35), value: visible)
                }
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.33), location: 0),
                    .init(color: .clear, location: 0.36),
                    .init(color: .black.opacity(0.08), location: 0.52),
                    .init(color: .black.opacity(0.83), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task(id: request) {
            let key = request
            fetched = nil
            video = nil
            visible = nil
            guard key.enabled else { return }
            do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
            var url: URL?
            if let artist {
                url = await MotionCoverStore.shared.artistVideo(for: artist)
            } else {
                // Another track can identify a release if the opening track cannot.
                for song in songs.prefix(3) {
                    guard !Task.isCancelled else { return }
                    if let result = await MotionCoverStore.shared.video(for: song) {
                        url = result
                        break
                    }
                }
            }
            guard !Task.isCancelled else { return }
            fetched = key
            video = url
        }
    }
}
#endif
