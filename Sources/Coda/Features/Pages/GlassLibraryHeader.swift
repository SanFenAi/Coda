#if os(iOS)
import SwiftUI

/// A compact library uses real account data. Signed-out providers open the
/// existing login flow; signed-in accounts lead to their own playlists.
struct GlassLibraryHeader: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var mode = AggregateMode.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let entries: [LibraryAccountEntry]
    let onLogin: () -> Void
    let onCloud: () -> Void
    let extras: [LibraryShortcut]
    @State private var available: CGFloat = 340

    private var liked: PlaylistSummary? {
        if let liked = account.likedSongsPlaylist { return liked }
        for provider in mode.providers {
            if let liked = mode.playlists(of: provider).first(where: { $0.isLikedSongsList }) { return liked }
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 30) {
            platforms
            HStack(alignment: .top, spacing: 0) {
                shortcut("喜欢", symbol: "heart") {
                    if let liked { openDestination(.playlist(liked.id)) }
                    else if mode.providers.isEmpty { onLogin() }
                    else { openDestination(.collections) }
                }
                Spacer(minLength: 0)
                shortcut("历史", symbol: "clock") { openDestination(.recents) }
                Spacer(minLength: 0)
                shortcut("本地", symbol: "arrow.down") { openDestination(.downloaded) }
                Spacer(minLength: 0)
                shortcut("收藏", symbol: "star") {
                    if mode.providers.isEmpty { onLogin() } else { openDestination(.collections) }
                }
                Spacer(minLength: 0)
                shortcut("云盘", symbol: "cloud", action: onCloud)
                    .disabled(!mode.hasCloud && !mode.providers.isEmpty)
                    .opacity(mode.hasCloud || mode.providers.isEmpty ? 1 : 0.48)
                Spacer(minLength: 0)
                Menu {
                    Button(action: onLogin) { Label("登录 Coda", systemImage: "person.crop.circle.badge.plus") }
                    ForEach(extras.filter { $0.icon != "star" }) { item in
                        Button(action: item.action) { Label(item.title, systemImage: item.icon) }
                    }
                } label: {
                    shortcutLabel("更多", symbol: "ellipsis")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
            }
            .aboveHorizontalScroller()
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if w > 0 { available = min(w, 620) }
        }
    }

    private var platforms: some View {
        let cell = floor(available / 4)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(mode.searchProviders) { provider in
                    let entry = entries.first(where: { $0.provider == provider })
                    Button {
                        if entry != nil { openDestination(.platformPlaylists(provider)) }
                        else { onLogin() }
                    } label: {
                        VStack(spacing: 8) {
                            avatar(provider, entry: entry)
                            Text(provider.name).font(.caption)
                                .fontWeight(provider == account.provider ? .semibold : .regular)
                                .foregroundStyle(provider == account.provider ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                        }
                        .frame(width: cell)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle(pressScale: reduceMotion ? 1 : 0.96))
                    .accessibilityLabel(Text(verbatim: provider.name + " " + (entry?.nickname ?? String(localized: "登录"))))
                }
            }.frame(minWidth: available)
        }
    }

    private func avatar(_ provider: MusicProvider, entry: LibraryAccountEntry?) -> some View {
        let side = min(64, max(42, available / 6))
        return ZStack {
            Circle().fill(Color.secondary.opacity(0.14))
            if let url = entry?.avatarURL?.resizedImageURL(192) {
                CachedAsyncImage(url: url, animated: false)
            } else {
                Image(systemName: "person.fill").font(.system(size: side * 0.41)).foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(provider == account.provider ? Theme.libraryAccent : Color.primary.opacity(0.08),
                                       lineWidth: provider == account.provider ? 2.6 : 0.6))
        .overlay(alignment: .bottomTrailing) {
            PlatformMark(provider: provider, size: 13)
                .frame(width: 20, height: 20)
                .background(.thickMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.6))
        }
    }

    private func shortcut(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { shortcutLabel(title, symbol: symbol) }
            .buttonStyle(.plain)
    }

    private func shortcutLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
        let side = min(53, floor(available / 6.6))
        return VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.44, weight: .medium))
                .frame(width: side, height: side)
                .libraryGlass(in: Circle(), interactive: true)
                .contentShape(Circle())
            Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.secondary)
        }
        .frame(width: max(42, side))
        .contentShape(Rectangle())
    }
}

struct ContinueListeningShelf: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var mode = AggregateMode.shared
    @AppStorage("glass.resume.folded") private var folded = false

    var body: some View {
        let contexts = player.recentContexts
        if player.hasCurrentTrack || !contexts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button { openDestination(.recents) } label: {
                        HStack(spacing: 6) {
                            Label("继续播放", systemImage: "play.circle")
                                .font(.title3.bold())
                            Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(Theme.libraryAccent)
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.22)) { folded.toggle() } } label: {
                        HStack(spacing: 12) {
                            Text(verbatim: String(max(1, contexts.count)))
                            Image(systemName: folded ? "chevron.down" : "chevron.up")
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(minWidth: 48, minHeight: 44)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(folded ? "展开" : "收起")
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .aboveHorizontalScroller()
                if !folded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 15) {
                            if contexts.isEmpty, let track = player.currentTrack {
                                resumeButton(name: track.name, pic: track.album.picUrl, symbol: "music.note", play: openCurrent)
                            } else {
                                ForEach(Array(contexts.enumerated()), id: \.offset) { index, context in
                                    resumeButton(name: context.name, pic: cover(context, first: index == 0), symbol: icon(context)) {
                                        if index == 0 && isCurrent(context) { openCurrent() }
                                        else { player.play(context: context) }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Theme.Layout.contentInset)
                    }
                }
            }
        }
    }

    private func isCurrent(_ context: PlayContext) -> Bool {
        guard player.hasCurrentTrack else { return false }
        switch (context.kind, player.source) {
        case (.playlist, .playlist(let id)), (.album, .album(let id)), (.artist, .artist(let id)): return context.id == id
        default: return false
        }
    }

    private func openCurrent() {
        guard player.hasCurrentTrack else { return }
        if !player.isPlaying { player.togglePlayPause() }
        player.showNowPlaying = true
    }

    private func cover(_ context: PlayContext, first: Bool) -> String? {
        if context.kind == .playlist {
            for provider in mode.providers {
                if let playlist = mode.playlists(of: provider).first(where: { $0.id == context.id }) {
                    return playlist.coverURL
                }
            }
        }
        return first && isCurrent(context) ? player.currentTrack?.album.picUrl : nil
    }

    private func icon(_ context: PlayContext) -> String {
        switch context.kind {
        case .fm: return "radio"
        case .cloud: return "cloud"
        case .artist: return "person.fill"
        case .daily: return "calendar"
        case .heartbeat: return "heart.fill"
        default: return "music.note.list"
        }
    }

    private func resumeButton(name: String, pic: String?, symbol: String, play: @escaping () -> Void) -> some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    LinearGradient(colors: [Theme.libraryAccent, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                    if let url = pic?.resizedImageURL(512) { CachedAsyncImage(url: url, animated: false) }
                }
                .frame(width: 148, height: 148).clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).frame(width: 148, alignment: .leading)
            }
        }.buttonStyle(.interactiveCard)
    }
}
#endif
