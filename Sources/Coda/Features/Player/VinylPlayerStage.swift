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
    let close: () -> Void
    let toggle: () -> Void
    @ViewBuilder let backdrop: () -> Backdrop
    @ViewBuilder let panel: () -> Panel
    @ViewBuilder let footer: () -> Footer
    @ViewBuilder let wide: () -> Wide

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var dragBottom: CGFloat? {
        layout.isPortrait && showsRecord ? layout.panel.maxY : nil
    }

    var body: some View {
        Group {
            if layout.isPortrait {
                card
            } else {
                ZStack(alignment: .top) {
                    backdrop()
                    wide()
                    handle(ink: .white)
                }
                .opacity(Double(motion.progress))
            }
        }
        .onAppear { motion.artworkBottom = dragBottom }
        .onChange(of: dragBottom) { motion.artworkBottom = $0 }
        .accessibilityAction(.escape) { close() }
    }

    private var ink: Color { scheme == .light ? .black : .white }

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
        let rect = layout.card(source, progress: p)
        let radius = min(rect.height / 2, 26 + 14 * VinylPlayerGeometry.ramp(p, from: 0, to: 0.15))
            * (1 - VinylPlayerGeometry.ramp(p, from: 0.93, to: 1))
        let label = layout.label(source, progress: p)
        let fullOpacity = Double(VinylPlayerGeometry.ramp(p, from: 0.63, to: 0.98))
        let summaryOpacity = Double(1 - VinylPlayerGeometry.ramp(p, from: 0.30, to: 0.74))
        let top = rect.minY
        return ZStack(alignment: .topLeading) {
            backdrop()
                .frame(width: layout.size.width, height: layout.size.height)
                .overlay {
                    // Share the small dock artwork across the window handoff.
                    // Only fade into the live background after the finger lifts.
                    if p < 0.90 {
                        liftBackdrop
                            .opacity(Double(1 - VinylPlayerGeometry.ramp(p, from: 0.60, to: 0.90)))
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
                IOSMiniPlayerBar(presentation: .transitionReplica, ink: ink)
                    .frame(width: source.width, height: source.height)
                    .position(x: source.midX, y: top + source.height / 2)
                    .opacity(summaryOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            panel()
                .frame(width: layout.panel.width, height: layout.panel.height)
                .position(x: layout.panel.midX, y: layout.panel.midY)
                .scaleEffect(showsRecord && !reduceMotion ? 0.94 : 1, anchor: .center)
                .opacity(showsRecord ? 0 : 1)
                .animation(reduceMotion ? nil : AppAnimation.groupSwitch, value: showsRecord)
                .opacity(fullOpacity)
                .allowsHitTesting(!showsRecord)
                .accessibilityHidden(showsRecord)
            record(label: label, progress: p)
            footer()
                .frame(width: layout.width, height: layout.footerHeight)
                .position(x: layout.size.width / 2, y: layout.footerTop + layout.footerHeight / 2)
                .offset(y: top * 0.82)
                .opacity(fullOpacity)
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
        .opacity(reduceMotion ? Double(motion.progress) : Double(VinylPlayerGeometry.ramp(p, from: 0, to: 0.026)))
        .allowsHitTesting(motion.progress >= 0.995)
        .environment(\.colorScheme, scheme)
        .accessibilityIdentifier("vinylPlayerStage")
    }

    private var liftBackdrop: some View {
        Color(uiColor: .systemBackground)
            .overlay {
                CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                    .frame(width: 128, height: 128)
                    .clipped()
                    .blur(radius: 13)
                    .scaleEffect(max(layout.size.width, layout.size.height) / 88)
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private func record(label: CGRect, progress: CGFloat) -> some View {
        let diameter = layout.disc.width
        let ring = VinylPlayerGeometry.ramp(progress, from: 0.40, to: 0.90)
        let labelScale = label.width / (diameter * VinylPlayerGeometry.labelRatio)
        let visible = showsRecord || progress < 0.62
        return NowPlayingArtworkSwipe(cardWidth: diameter, canGoPrevious: !player.isFMMode,
                                      onOpen: toggle, onPrevious: player.previous, onNext: player.next) {
            ZStack {
                VinylGrooves()
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(labelScale * (VinylPlayerGeometry.labelRatio + 0.42 * ring))
                    .opacity(showsRecord ? Double(ring) : 0)
                VinylLabel(image: image, track: player.currentTrack,
                           turning: showsRecord && progress >= 0.999 && player.isPlaying && !player.isBuffering)
                    .frame(width: diameter * VinylPlayerGeometry.labelRatio,
                           height: diameter * VinylPlayerGeometry.labelRatio)
                    .scaleEffect(labelScale)
                    .opacity(showsRecord ? 1 : Double(1 - VinylPlayerGeometry.ramp(progress, from: 0.10, to: 0.57)))
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(visible || reduceMotion ? 1 : 0.92)
            .animation(reduceMotion ? nil : AppAnimation.groupSwitch, value: showsRecord)
        }
        .accessibilityLabel("黑胶唱片，显示歌词")
        .accessibilityIdentifier("vinylSwitchToLyrics")
        .allowsHitTesting(showsRecord)
        .accessibilityHidden(!showsRecord)
        .position(x: label.midX, y: label.midY)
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
    let turning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var accumulated = 0.0
    @State private var started: TimeInterval?

    private var running: Bool { turning && !reduceMotion && phase == .active }

    private func elapsed(_ now: TimeInterval) -> TimeInterval {
        accumulated + (started.map { max(0, now - $0) } ?? 0)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
            let seconds = elapsed(ProcessInfo.processInfo.systemUptime)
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
                .rotationEffect(.degrees(seconds.truncatingRemainder(dividingBy: 20) * 18))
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
