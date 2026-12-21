#if os(iOS)
import SwiftUI

/// These rows never move when switching between the record and lyrics.
struct VinylPlayerControls<Volume: View>: View {
    let layout: VinylPlayerGeometry
    let ink: Color
    let showsRecord: Bool
    let showsLyrics: Bool
    let showsQueue: Bool
    let showsComments: Bool
    var previewOnly = false
    var morePresented: Binding<Bool> = .constant(false)
    let onToggle: () -> Void
    let onQueue: () -> Void
    let onComments: () -> Void
    let onCollect: () -> Void
    let onOpen: (Destination) -> Void
    @ViewBuilder let volume: () -> Volume

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var aggregate = AggregateMode.shared

    var body: some View {
        VStack(spacing: 0) {
            VinylPreviewLine(ink: ink)
                .frame(height: 28)
                .opacity(showsRecord ? 1 : 0)
                .accessibilityHidden(!showsRecord)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.19), value: showsRecord)
            metadata.frame(height: 56)
            NowPlayingScrubber(showsRemainingTime: true, rowHeight: 48, trackHeight: 6,
                               tint: ink, showsQualityControl: true, previewOnly: previewOnly)
            transport
            if layout.showsVolume {
                volume().frame(height: layout.volumeHeight)
            }
            Color.clear.frame(height: layout.utilityGap)
            utilities.frame(height: 44)
        }
        .frame(width: layout.width, height: layout.footerHeight)
        .accessibilityIdentifier("vinylPlayerControls")
    }

    private var metadata: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PlaybackMarqueeText(player.currentTrack?.name ?? "")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                if let track = player.currentTrack {
                    NowPlayingTrackDestinationLinks(track: track, font: .system(size: 16),
                                                    color: ink.opacity(0.60), onOpenDestination: onOpen,
                                                    includesAlbum: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .padding(.trailing, 8)
            if let track = player.currentTrack {
                heart(track)
                Group {
                    if previewOnly {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(ink)
                            .frame(width: 44, height: 44)
                    } else {
                        NowPlayingTrackMoreMenu(track: track, tint: ink, compactButtonSize: 32,
                                                onAddToPlaylist: onCollect,
                                                onOpenDestination: onOpen, vinylMenu: morePresented)
                    }
                }
                .background(Circle().fill(ink.opacity(0.09)).frame(width: 32, height: 32))
            }
        }
    }

    private func heart(_ track: Track) -> some View {
        let liked = account.isLiked(track.id)
        let provider = account.provider(for: track)
        return Button {
            if provider.supportsFavoriteChanges {
                Task { await account.toggleLike(trackID: track.id) }
            } else {
                onCollect()
            }
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(liked ? (Theme.customTint ?? Color.red) : ink)
                .frame(width: 32, height: 32)
                .background(Circle().fill(ink.opacity(0.09)))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .disabled(!provider.supportsFavoriteChanges && !provider.supports(.playlistTrackAddition))
        .buttonStyle(.pressable)
        .accessibilityLabel(provider.supportsFavoriteChanges ? (liked ? "取消喜欢" : "喜欢") : "添加到歌单")
    }

    private var transport: some View {
        let w = layout.width / 5
        let h = layout.transportHeight
        let scale = min(1, layout.width / 315)
        return HStack(spacing: 0) {
            PlaybackModeButton(size: 17, width: w, height: h, tint: ink)
            PlayerTransportButton(icon: "backward.fill", label: "上一首", size: 27 * scale, width: w,
                                  tint: ink, height: h, disabled: player.isFMMode, action: player.previous)
            PlayerPlayPauseButton(isPlaying: player.isPlaying, isLoading: player.showsPlaybackLoading,
                                  size: 38 * scale, width: w, tint: ink, height: h,
                                  action: player.togglePlayPause)
            PlayerTransportButton(icon: "forward.fill", label: "下一首", size: 27 * scale, width: w,
                                  tint: ink, height: h, action: player.next)
            PlayerTransportButton(icon: "music.note.list", label: "待播清单", size: 20, width: w,
                                  tint: ink, height: h, active: showsQueue, action: onQueue)
        }
    }

    private var utilities: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                Image(systemName: showsLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(ink)
                    .frame(width: 52, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(showsLyrics ? "显示黑胶唱片" : "显示歌词")
            .accessibilityIdentifier("portraitLyricsToggle")
            .frame(maxWidth: .infinity)
            Button(action: onComments) {
                Image(systemName: showsComments ? "text.bubble.fill" : "text.bubble")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(ink)
                    .frame(width: 52, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .disabled(!player.hasCurrentTrack)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: showsComments)
            .accessibilityLabel("歌曲评论")
            .accessibilityValue(showsComments ? "已展开" : "已收起")
            .accessibilityIdentifier("vinylCommentsToggle")
            .frame(maxWidth: .infinity)
            Group {
                if previewOnly {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(ink)
                        .frame(width: 52, height: 44)
                } else {
                    CurrentPlaybackDeviceButton(showsName: false, tint: ink, iconSize: 21, controlWidth: 52,
                                                iconHorizontalOffset: 0, usesAirPlaySymbol: true)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, layout.width * 0.09)
        .overlay(alignment: .top) { Rectangle().fill(ink.opacity(0.07)).frame(height: 0.5) }
    }
}

struct VinylMenuItems: View {
    let collect: (() -> Void)?
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager

    @EnvironmentObject private var account: AccountStore

    var body: some View {
        if let collect, let track = player.currentTrack {
            // On some platforms the heart already opens the playlist picker.
            let provider = account.provider(for: track)
            if provider.supportsFavoriteChanges && provider.supports(.playlistTrackAddition) {
                Button(action: collect) { Label("添加到歌单", systemImage: "text.badge.plus") }
            }
        }
        if player.lyrics?.lines.contains(where: { $0.translation?.isEmpty == false }) == true {
            Toggle("歌词翻译", isOn: $settings.showLyricsTranslation)
        }
        if player.lyrics?.lines.contains(where: { $0.romaji?.isEmpty == false }) == true {
            Toggle("罗马音", isOn: Binding(get: { settings.lyricsAnnotation == .romaji }, set: {
                settings.lyricsAnnotation = $0 ? .romaji : .off
            }))
        }
    }
}

private struct VinylPreviewLine: View {
    let ink: Color
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var cursor = PlayerService.shared.lyricsCursor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = MiniPlayerLyric.current(player.lyrics, index: cursor.activeIndex, enabled: true)
        Text(verbatim: line?.text ?? "")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(ink.opacity(0.87))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .frame(maxWidth: .infinity)
            .id(line?.start)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: line?.start)
    }
}
#endif
