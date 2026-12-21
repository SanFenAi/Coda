#if os(iOS)
import SwiftUI

/// The controller updates only the clipping frame and the traveling label.
/// The footer, scrolling lyric hosts and video keep their final dimensions.
struct VinylPlayerStage<Backdrop: View, Panel: View, Footer: View, Wide: View>: View {
    @ObservedObject var motion: VinylCoverMotion
    let layout: VinylPlayerGeometry
    let scheme: ColorScheme
    let image: PlatformImage?
    let showsRecord: Bool
    var usesLyricsViewport = false
    var previewOnly = false
    let close: () -> Void
    let toggle: () -> Void
    // Construct the heavy subtrees in the parent. A display-link tick
    // changes only their masks and transforms, never their builders.
    @ViewBuilder var backdrop: Backdrop
    @ViewBuilder var panel: Panel
    @ViewBuilder var footer: Footer
    @ViewBuilder let wide: () -> Wide

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var liveBackdropReady = false

    private var dragBottom: CGFloat? {
        layout.isPortrait && showsRecord ? layout.panel.maxY : nil
    }

    var body: some View {
        Group {
            if layout.isPortrait {
                card
            } else {
                ZStack(alignment: .top) {
                    backdrop
                    wide()
                    handle(ink: .white)
                }
                .opacity(Double(motion.progress))
            }
        }
        .onAppear {
            motion.artworkBottom = dragBottom
            guard !previewOnly else { return }
            // A lift can already be at 100% when the host is installed.
            // Crossfade the live backdrop without replaying the entrance.
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20)) {
                liveBackdropReady = true
            }
        }
        .onChange(of: dragBottom) { motion.artworkBottom = $0 }
        .accessibilityAction(.escape) { close() }
    }

    private var ink: Color { IOSMiniPlayerBar.fixedInk(for: scheme) }

    private var recordReveal: CGFloat { showsRecord ? 1 : motion.lyricsProgress }

    private var pageMotion: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 1)
    }

    private func handle(ink: Color) -> some View {
        Button(action: close) {
            Capsule()
                .fill(ink.opacity(0.20))
                .frame(width: 40, height: 5)
                .frame(width: 180, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起播放页")
        .accessibilityIdentifier("nowPlayingDismissIndicator")
    }

    private var card: some View {
        let p = reduceMotion ? CGFloat(1) : motion.progress
        let source = layout.source(motion.source)
        let inline = motion.sourceInline == true
        let rect = layout.card(source, progress: p, systemAccessory: motion.sourceInline != nil,
                               surface: motion.sourceSurface)
        let radius = min(rect.height / 2, source.height / 2 + (40 - source.height / 2)
            * VinylPlayerGeometry.ramp(p, from: 0, to: 0.15))
            * (1 - VinylPlayerGeometry.ramp(p, from: 0.93, to: 1))
        let label = layout.label(source, progress: p, inline: inline)
        let panelFrame = layout.panelFrame(forLyrics: usesLyricsViewport)
        let fullOpacity = Double(VinylPlayerGeometry.ramp(p, from: 0.63, to: 0.98))
        let summaryOpacity = Double(1 - VinylPlayerGeometry.ramp(p, from: 0.13, to: 0.43))
        let top = rect.minY
        let titleShift = VinylPlayerGeometry.titleShift(row: source, label: label, inline: inline)
        let dockDistance = p * source.minY
        return ZStack(alignment: .topLeading) {
            backdrop
                .frame(width: layout.size.width, height: layout.size.height)
                .overlay {
                    if !liveBackdropReady || p < 0.96 {
                        VinylLiftBackdrop(size: layout.size)
                            .opacity(liveBackdropReady ? Double(1 - VinylPlayerGeometry.ramp(p, from: 0.62, to: 0.96)) : 1)
                            .transition(.opacity)
                    }
                }
                .overlay {
                    if scheme == .light {
                        Color.white.opacity(contrast == .increased ? 0.83 : 0.67)
                    } else {
                        Color.black.opacity(contrast == .increased ? 0.57 : 0.28)
                    }
                }
                .allowsHitTesting(false)
            if summaryOpacity > 0 {
                IOSMiniPlayerBar(presentation: inline ? .inlineAccessory : .bottomAccessory,
                                 ink: ink, travelingArtwork: true, titleShift: titleShift)
                    .frame(width: source.width, height: source.height)
                    .position(x: source.midX, y: label.midY)
                    .opacity(summaryOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            panel
                .frame(width: panelFrame.width, height: panelFrame.height)
                // Only transform the finished scroll view; never resize the
                // lyric viewport or re-center the current line during a swipe.
                .scaleEffect(reduceMotion ? 1 : 1 - 0.045 * recordReveal)
                .offset(x: reduceMotion ? 0 : motion.lyricsDirection * min(144, panelFrame.width * 0.4) * recordReveal)
                .opacity(Double(1 - recordReveal))
                .animation(pageMotion, value: showsRecord)
                .position(x: panelFrame.midX, y: panelFrame.midY)
                .opacity(fullOpacity)
                .allowsHitTesting(!showsRecord)
                .accessibilityHidden(showsRecord)
            record(label: label, progress: p)
            if !previewOnly || p > 0.55 {
                footer
                    .frame(width: layout.width, height: layout.footerHeight)
                    .position(x: layout.size.width / 2, y: layout.footerTop + layout.footerHeight / 2)
                    .offset(y: top * 0.82)
                    .opacity(fullOpacity)
            }
            handle(ink: ink)
                .position(x: layout.size.width / 2, y: layout.top + 22 + top)
                .opacity(fullOpacity)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .offset(x: -rect.minX, y: -rect.minY)
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .position(x: rect.midX, y: rect.midY)
        .frame(width: layout.size.width, height: layout.size.height)
        .opacity(reduceMotion ? Double(motion.progress) : Double(VinylPlayerGeometry.ramp(
            dockDistance, from: 0, to: MiniPlayerInput.dragDistance
        )))
        .allowsHitTesting(motion.progress >= 0.995)
        .environment(\.colorScheme, scheme)
        .accessibilityIdentifier("vinylPlayerStage")
    }

    private func record(label: CGRect, progress: CGFloat) -> some View {
        let diameter = layout.disc.width
        let ring = VinylPlayerGeometry.ramp(progress, from: 0.40, to: 0.90)
        let labelScale = label.width / (diameter * VinylPlayerGeometry.labelRatio)
        let dockLabel = 1 - VinylPlayerGeometry.ramp(progress, from: 0.10, to: 0.57)
        let visibility = max(recordReveal, dockLabel)
        let entry = (1 - recordReveal) * ring
        return NowPlayingArtworkSwipe(cardWidth: diameter, canGoPrevious: !player.isFMMode,
                                      onOpen: toggle, onPrevious: player.previous, onNext: player.next) {
            ZStack {
                VinylGrooves()
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(labelScale * (VinylPlayerGeometry.labelRatio + 0.42 * ring))
                    .opacity(Double(recordReveal * ring))
                VinylLabel(image: image, track: player.currentTrack, progress: progress,
                           turning: !previewOnly && showsRecord && progress >= 0.999 && player.isPlaying && !player.isBuffering)
                    .frame(width: diameter * VinylPlayerGeometry.labelRatio,
                           height: diameter * VinylPlayerGeometry.labelRatio)
                    .scaleEffect(labelScale)
                    .opacity(Double(visibility))
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(reduceMotion ? 1 : 1 - 0.11 * entry)
            .offset(x: reduceMotion ? 0 : -motion.lyricsDirection * diameter * 0.14 * entry)
            .animation(pageMotion, value: showsRecord)
        }
        .accessibilityLabel("黑胶唱片，显示歌词")
        .accessibilityIdentifier("vinylSwitchToLyrics")
        .allowsHitTesting(showsRecord)
        .accessibilityHidden(!showsRecord)
        .position(x: label.midX, y: label.midY)
    }
}

/// Keep the cache lookup and small blur outside the motion observer.
private struct VinylLiftBackdrop: View {
    let size: CGSize
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        Color(uiColor: .systemBackground)
            .overlay {
                CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128), animated: false)
                    .frame(width: 128, height: 128)
                    .clipped()
                    .blur(radius: 13)
                    .scaleEffect(max(size.width, size.height) / 88)
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// Light reflects at a fixed angle while the label rotates underneath it.
private struct VinylGrooves: View {
    var body: some View {
        Circle()
            .fill(AngularGradient(colors: [
                Color(white: 0.06), Color(white: 0.09), Color(white: 0.22), Color(white: 0.08),
                Color(white: 0.054), Color(white: 0.09), Color(white: 0.235),
                Color(white: 0.085), Color(white: 0.06)
            ], center: .center))
            .overlay {
                Canvas { context, size in
                    let width = size.width
                    for i in 0..<66 {
                        let d = width * (0.013 + 0.00286 * CGFloat(i))
                        let path = Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: d, dy: d))
                        context.stroke(path, with: .color(i.isMultiple(of: 2) ? .black.opacity(0.28) : .white.opacity(0.055)),
                                       lineWidth: i.isMultiple(of: 11) ? 1.4 : 0.53)
                    }
                }
                .allowsHitTesting(false)
            }
            .overlay(Circle().strokeBorder(.black.opacity(0.54), lineWidth: 3))
            .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.8).padding(3))
            .shadow(color: .black.opacity(0.23), radius: 12, y: 8)
            .accessibilityHidden(true)
    }
}

private struct VinylLabel: View {
    let image: PlatformImage?
    let track: Track?
    let progress: CGFloat
    let turning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var accumulated = 0.0
    @State private var started: TimeInterval?

    private var running: Bool { turning && !reduceMotion && phase == .active }

    private func elapsed(_ now: TimeInterval) -> TimeInterval {
        accumulated + (started.map { max(0, now - $0) } ?? 0)
    }

    private var artwork: some View {
        Color(white: 0.35)
            .overlay {
                if let image {
                    Image(platformImage: image).resizable().scaledToFill()
                } else if let url = track?.album.picUrl?.resizedImageURL(128) {
                    CachedAsyncImage(url: url)
                } else {
                    Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.white)
                }
            }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1))
    }

    var body: some View {
        let label = artwork
        return TimelineView(.animation(paused: !running)) { _ in
            let seconds = elapsed(ProcessInfo.processInfo.systemUptime)
            // Return to the dock's upright thumbnail along the shorter arc.
            let degrees = seconds.remainder(dividingBy: 20) * 18
            let rotation = degrees * Double(VinylPlayerGeometry.ramp(progress, from: 0.14, to: 0.94))
            label.rotationEffect(.degrees(rotation))
        }
        .onAppear { if running { started = ProcessInfo.processInfo.systemUptime } }
        .onChange(of: running) { active in
            let now = ProcessInfo.processInfo.systemUptime
            accumulated = elapsed(now)
            started = active ? now : nil
        }
        .onChange(of: track?.id) { _ in
            accumulated = 0
            started = running ? ProcessInfo.processInfo.systemUptime : nil
        }
    }
}
#endif
