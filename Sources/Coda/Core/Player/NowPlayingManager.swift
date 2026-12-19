import Combine
import Foundation
import MediaPlayer
#if os(iOS)
import AVFoundation
import UIKit
#endif

enum SystemPlaybackCaption {
    static func values(title: String, artist: String, lyrics: ParsedLyrics?, index: Int?, enabled: Bool)
        -> (title: String, artist: String) {
        guard enabled, let lyrics, !lyrics.isInstrumental, let index, lyrics.lines.indices.contains(index) else {
            return (title, artist)
        }
        let text = lyrics.lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (title, artist) }
        return (text, [title, artist].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

/// System Now Playing integration: media keys, Control Center, lock-screen metadata.
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    private weak var player: PlayerService?
    private var artworkTask: Task<Void, Never>?
    private var playbackStateCancellables: Set<AnyCancellable> = []
    private var info: [String: Any] = [:]
    private var metadataTrack: Track?
    private var generation = 0
    #if os(iOS)
    private var motionTask: Task<Void, Never>?
    #endif

    private init() {}

    func attach(to player: PlayerService) {
        self.player = player
        playbackStateCancellables.removeAll()
        let center = MPRemoteCommandCenter.shared()
        // Read after the Published setters commit. A seek or a new translation
        // may replace the text without changing the numeric line index.
        Publishers.Merge3(player.lyricsCursor.$activeIndex.removeDuplicates().map { _ in () },
                          player.$lyrics.map { _ in () },
                          SettingsManager.shared.$systemLyricsEnabled.removeDuplicates().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refreshCaption() }
            .store(in: &playbackStateCancellables)
        #if os(iOS)
        Publishers.Merge(SettingsManager.shared.$motionCoverEnabled.dropFirst().map { _ in () },
                         NotificationCenter.default.publisher(for: UIAccessibility.reduceMotionStatusDidChangeNotification).map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateMotionArtwork() }
            .store(in: &playbackStateCancellables)
        #endif

        center.playCommand.addTarget { [weak player] _ in
            PlaybackDiagnostics.note("remote play playing=\(player?.isPlaying == true)")
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if !player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            PlaybackDiagnostics.note("remote pause playing=\(player?.isPlaying == true)")
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            PlaybackDiagnostics.note("remote togglePlayPause playing=\(player?.isPlaying == true)")
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            player.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            player?.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            player?.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            player?.seek(to: event.positionTime)
            return .success
        }

        // Like feedback (Control Center long-press / CarPlay; isActive = hearted)
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = String(localized: "喜欢")
        center.likeCommand.localizedShortTitle = String(localized: "喜欢")
        center.likeCommand.addTarget { [weak player] _ in
            guard let track = player?.currentTrack else { return .noActionableNowPlayingItem }
            Task { @MainActor in
                await AccountStore.shared.toggleLike(trackID: track.id)
                NowPlayingManager.shared.refreshLikeState()
            }
            return .success
        }

        // NB: we deliberately do NOT register skipForward/skipBackward (±15s).
        // Enabling those commands makes iOS show "back 15s / forward 15s" on the
        // lock screen and Dynamic Island *instead of* previous/next track — a
        // podcast-style layout that's wrong for a music player and hid the
        // skip-track buttons (#83, #87). Previous/next above stay the system
        // media buttons everywhere, including CarPlay.

        // Shuffle / Repeat — backs the shuffle and repeat buttons on the CarPlay Now Playing screen.
        center.changeShuffleModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let wantOn = event.shuffleType != .off
            if player.shuffleEnabled != wantOn { player.toggleShuffle() }
            return .success
        }
        center.changeRepeatModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            // MPRepeatType: .off / .one / .all → RepeatMode: .off / .one / .all
            let target: RepeatMode? = switch event.repeatType {
                case .off:  .off
                case .one:  .one
                case .all:  .all
                default:    nil
            }
            if let target, player.repeatMode != target { player.repeatMode = target }
            return .success
        }

        #if os(macOS)
        // Shuffle is one of the queue orders on macOS (`shuffleEnabled` is
        // derived), so observe the order and map it back to on/off.
        player.$queueOrder
            .map { $0 == .shuffled }
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #else
        player.$shuffleEnabled
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #endif

        player.$repeatMode
            .removeDuplicates()
            .sink { mode in
                center.changeRepeatModeCommand.currentRepeatType = switch mode {
                case .off: .off
                case .one: .one
                case .all: .all
                }
            }
            .store(in: &playbackStateCancellables)
    }

    /// Reflects the current track's hearted state on the like command.
    func refreshLikeState() {
        guard let track = player?.currentTrack else {
            MPRemoteCommandCenter.shared().likeCommand.isActive = false
            return
        }
        MPRemoteCommandCenter.shared().likeCommand.isActive =
            AccountStore.shared.isLiked(track.id)
    }

    private func refreshCaption() {
        guard let player, let track = metadataTrack, player.currentTrack?.id == track.id, !info.isEmpty else { return }
        let caption = SystemPlaybackCaption.values(title: track.name, artist: track.artistNames,
            lyrics: player.lyrics, index: player.lyricsCursor.activeIndex, enabled: SettingsManager.shared.systemLyricsEnabled)
        guard info[MPMediaItemPropertyTitle] as? String != caption.title ||
              info[MPMediaItemPropertyArtist] as? String != caption.artist else { return }
        info[MPMediaItemPropertyTitle] = caption.title
        info[MPMediaItemPropertyArtist] = caption.artist
        publishAtCurrentTime()
    }

    private func publishAtCurrentTime() {
        if let player, player.currentTrack?.id == metadataTrack?.id {
            let time = player.livePlaybackTime
            if time.isFinite { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, time) }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    #if os(iOS)
    private func updateMotionArtwork() {
        motionTask?.cancel()
        motionTask = nil
        guard #available(iOS 26.0, *) else { return }
        let tall = MPNowPlayingInfoProperty3x4AnimatedArtwork
        let square = MPNowPlayingInfoProperty1x1AnimatedArtwork
        MotionCoverStore.shared.systemArtworkURL = nil
        let previousTall = info.removeValue(forKey: tall)
        let previousSquare = info.removeValue(forKey: square)
        if previousTall != nil || previousSquare != nil { publishAtCurrentTime() }
        guard let track = metadataTrack, SettingsManager.shared.motionCoverEnabled, !UIAccessibility.isReduceMotionEnabled else { return }
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let key = phone ? tall : square
        guard MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(key) else { return }
        let revision = generation
        motionTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
            let format: MotionCoverMatcher.Format = phone ? .tall : .square
            guard let url = await MotionCoverStore.shared.video(for: track, format: format),
                  !Task.isCancelled, url.isFileURL else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 900, height: 1200)
            guard let frame = try? await generator.image(at: .zero).image,
                  !Task.isCancelled, let self, self.generation == revision, self.metadataTrack?.id == track.id,
                  self.player?.currentTrack?.id == track.id else { return }
            // Never advertise a square fallback as a portrait video.
            let aspect = Double(frame.width) / Double(max(1, frame.height))
            guard abs(aspect - (phone ? 0.75 : 1.0)) < 0.012 else { return }
            let poster = UIImage(cgImage: frame)
            let animation = MPMediaItemAnimatedArtwork(artworkID: key + ":" + url.lastPathComponent,
                previewImageRequestHandler: { _ in poster },
                videoAssetFileURLRequestHandler: { _ in FileManager.default.fileExists(atPath: url.path) ? url : nil })
            MotionCoverStore.shared.systemArtworkURL = url
            self.info[key] = animation
            self.publishAtCurrentTime()
        }
    }
    #endif

    func updateMetadata(for track: Track, duration: TimeInterval) {
        metadataTrack = track
        generation &+= 1
        let revision = generation
        info = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artistNames,
            MPMediaItemPropertyAlbumTitle: track.album.name,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            // Declare the session as audio so system surfaces treat it as a
            // complete now-playing app (best-effort hardening for #36/#40).
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = .playing
        refreshLikeState()
        refreshCaption()
        #if os(iOS)
        updateMotionArtwork()
        #endif
        artworkTask?.cancel()
        // 1024px: the lock screen's tap-to-fullscreen artwork presentation
        // needs high-resolution art to engage.
        guard let url = track.album.picUrl?.resizedImageURL(1024) else { return }
        artworkTask = Task { [weak self] in
            let apply: ImageCache.CachedImageHandler = { [weak self] image in
                guard let self, !Task.isCancelled, self.generation == revision else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.info[MPMediaItemPropertyArtwork] = artwork
                self.publishAtCurrentTime()
            }
            if let image = await ImageCache.shared.image(for: url, onCachedImage: apply) {
                apply(image)
            }
        }
    }

    func updateElapsed(_ elapsed: TimeInterval, rate: Double) {
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
    }

    func clear() {
        generation &+= 1
        metadataTrack = nil
        #if os(iOS)
        motionTask?.cancel()
        motionTask = nil
        MotionCoverStore.shared.systemArtworkURL = nil
        #endif
        artworkTask?.cancel()
        artworkTask = nil
        info = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        MPRemoteCommandCenter.shared().likeCommand.isActive = false
    }
}
