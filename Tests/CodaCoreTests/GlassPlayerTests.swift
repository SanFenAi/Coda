import Foundation
import QuartzCore
import Testing
@testable import CodaCore

struct GlassPlayerTests {
    @Test func playbackModeCycleNeverCombinesShuffleAndRepeatOne() {
        let modes: [PlaybackCycleMode] = [.loop, .single, .shuffle]
        var mode = PlaybackCycleMode(repeatMode: .off, shuffled: false)
        #expect(mode == nil)
        for expected in modes + modes {
            let target = mode?.next ?? .loop
            #expect(target == expected)
            #expect((target.order == .shuffled) == (expected == .shuffle))
            #expect((target.repeatMode == .one) == (expected == .single))
            #expect((target.repeatMode == .all) == (expected == .loop))
            mode = PlaybackCycleMode(repeatMode: target.repeatMode, shuffled: target.order == .shuffled)
            #expect(mode == expected)
        }
        // CarPlay and older versions can set both flags independently.
        #expect(PlaybackCycleMode(repeatMode: .one, shuffled: true) == .single)
        #expect(PlaybackCycleMode(repeatMode: .all, shuffled: true) == .shuffle)
    }

    @Test func vinylMotionStartsAtTheRealBarAndEndsAtTheDiscCenter() {
        let layout = VinylPlayerGeometry(size: CGSize(width: 440, height: 956), top: 62, bottom: 34, showsVolume: false)
        let bar = CGRect(x: 12, y: 800, width: 416, height: 52)
        #expect(layout.source(bar) == bar)
        #expect(layout.card(bar, progress: -0.25) == bar)
        #expect(layout.label(bar, progress: 0) == CGRect(x: 24, y: 806, width: 40, height: 40))
        #expect(layout.card(bar, progress: 1.25) == CGRect(origin: .zero, size: layout.size))
        let end = layout.label(bar, progress: 1)
        #expect(abs(end.midX - layout.disc.midX) < 0.01)
        #expect(abs(end.midY - layout.disc.midY) < 0.01)
        #expect(abs(end.width / layout.disc.width - 0.58) < 0.001)
        #expect(layout.source(CGRect(x: 0, y: 800, width: 950, height: 52)) == layout.source(nil))
    }

    @Test func firstLiftCoversPressedAccessoryAndKeepsItsRowLayout() {
        let phone = CGSize(width: 440, height: 956)
        let layout = VinylPlayerGeometry(size: phone, top: 62, bottom: 34, showsVolume: false)
        let pressed = CGRect(x: 12, y: 815, width: 416, height: 52)
        for inline in [true, false] {
            let anchor = inline ? CGRect(x: 24, y: 821, width: 392, height: 40)
                                : CGRect(x: 20, y: 815, width: 400, height: 52)
            let start = layout.label(anchor, progress: 0, inline: inline)
            #expect(start.minX == 32 && start.midY == anchor.midY)
            #expect(start.width == (inline ? 30 : 40))
            var previous = layout.card(anchor, progress: 0, systemAccessory: true)
            #expect(previous == anchor)
            for distance: CGFloat in [10, 12, 17, 22, 28, 44, 100, 250, anchor.minY] {
                let progress = VinylPlayerGeometry.liftProgress(
                    translation: CGSize(width: 0, height: -distance), sourceY: anchor.minY
                )
                let card = layout.card(anchor, progress: progress, systemAccessory: true)
                #expect(card.contains(pressed))
                #expect(card.contains(previous))
                #expect(card.contains(layout.label(anchor, progress: progress, inline: inline)))
                #expect(abs(card.midX - phone.width / 2) < 0.001)
                #expect(abs(card.minY - (anchor.minY - distance)) < 0.001)
                previous = card
            }
            #expect(previous == CGRect(origin: .zero, size: phone))
        }
    }

    @Test func measuredGlassFollowsTheRowAndRejectsParentsFromOtherLayouts() {
        let size = CGSize(width: 440, height: 956)
        let layout = VinylPlayerGeometry(size: size, top: 62, bottom: 34, showsVolume: false)
        let row = CGRect(x: 24, y: 821, width: 392, height: 40)
        let glass = CGRect(x: 9, y: 814, width: 422, height: 54)
        #expect(VinylPlayerGeometry.enclosesAccessory(glass, row: row, in: size))
        let t = MiniPlayerInput.dragDistance / row.minY
        let rect = layout.card(row, progress: t, systemAccessory: true, surface: glass)
        #expect(rect.contains(glass))
        #expect(rect.minX > 8 && rect.minX <= 9)
        #expect(layout.card(row, progress: 0, systemAccessory: true, surface: glass) == row)
        let fallback = layout.card(row, progress: t, systemAccessory: true)
        for invalid in [CGRect.zero, CGRect(origin: .zero, size: size), glass.offsetBy(dx: 6, dy: 0),
                        glass.offsetBy(dx: 0, dy: 10), glass.insetBy(dx: 0, dy: -10)] {
            #expect(!VinylPlayerGeometry.enclosesAccessory(invalid, row: row, in: size))
            #expect(layout.card(row, progress: t, systemAccessory: true, surface: invalid) == fallback)
        }
    }

    @Test func theGrowingLabelNeverCoversTheTitleDuringLiftOrCancellation() {
        for width: CGFloat in [320, 375, 390, 440] {
            let height: CGFloat = width == 320 ? 568 : 852
            let layout = VinylPlayerGeometry(size: CGSize(width: width, height: height),
                                             top: 44, bottom: 34, showsVolume: false)
            for inline in [true, false] {
                let metrics = MiniPlayerRowMetrics(inline: inline)
                let row = CGRect(x: 22, y: height - 140, width: width - 44, height: inline ? 40 : 52)
                for step in (0...43).reversed() {
                    let label = layout.label(row, progress: CGFloat(step) / 100, inline: inline)
                    let shift = VinylPlayerGeometry.titleShift(row: row, label: label, inline: inline)
                    let textStart = row.minX + metrics.inset + metrics.artwork + metrics.spacing + shift
                    #expect(abs(textStart - label.maxX - metrics.spacing) < 0.001)
                    if step == 0 { #expect(shift == 0) }
                }
            }
        }
    }

    @Test func immersiveTimerWaitsWhileTheMenuOrControlsAreInUse() {
        func hide(playing: Bool = true, lyrics: Bool = true, record: Bool = false, collapsed: Bool = false,
                  touching: Bool = false, menu: Bool = false, voiceOver: Bool = false) -> Bool {
            VinylPlayerGeometry.canAutoHide(playing: playing, hasLyrics: lyrics, onRecord: record,
                                            collapsed: collapsed, touching: touching, menuOpen: menu,
                                            voiceOver: voiceOver)
        }
        #expect(hide())
        #expect(!hide(menu: true))
        #expect(!hide(touching: true))
        #expect(!hide(voiceOver: true))
        #expect(!hide(playing: false))
        #expect(!hide(record: true))
        #expect(!hide(lyrics: false))
        #expect(!hide(collapsed: true))
        #expect(hide(menu: false))
    }

    @Test func immersiveLyricsUseTheControlAreaWithoutMovingTheOtherPanels() {
        for height: CGFloat in [568, 667, 812, 956] {
            for showsVolume in [false, true] {
                let small = height <= 667
                let layout = VinylPlayerGeometry(size: CGSize(width: small ? 320 : 390, height: height),
                                                 top: small ? 20 : 59, bottom: small ? 0 : 34,
                                                 showsVolume: showsVolume)
                let lyrics = layout.panelFrame(forLyrics: true)
                let queue = layout.panelFrame(forLyrics: false)
                #expect(lyrics.origin == queue.origin && lyrics.width == queue.width)
                #expect(lyrics.maxY == height - layout.bottom - 4)
                #expect(lyrics.height - layout.footerHeight == queue.height)
                #expect(queue.maxY == layout.footerTop)
            }
        }
    }

    @Test func vinylUsesWindowCoordinatesAfterSearchOrRotation() {
        let phone = CGSize(width: 440, height: 956)
        let layout = VinylPlayerGeometry(size: phone, top: 62, bottom: 34, showsVolume: false)
        for y: CGFloat in [788, 805, 823] {
            let bar = CGRect(x: 18, y: y, width: 404, height: 54)
            #expect(VinylPlayerGeometry.validBar(bar, in: phone))
            #expect(layout.card(layout.source(bar), progress: 0) == bar)
            let progress = VinylPlayerGeometry.liftProgress(
                translation: CGSize(width: 0, height: -100), sourceY: bar.minY
            )
            #expect(abs(layout.card(bar, progress: progress).minY - (y - 100)) < 0.01)
        }
        for frame in [CGRect.zero, CGRect(x: 0, y: 0, width: 404, height: 52),
                      CGRect(x: 18, y: 930, width: 404, height: 52),
                      CGRect(x: 0, y: 368, width: 915, height: 52)] {
            #expect(!VinylPlayerGeometry.validBar(frame, in: phone))
            #expect(layout.source(frame) == layout.source(nil))
        }
    }

    @Test func vinylReservesControlsAndNeverClipsTheTravelingLabel() {
        let phones: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (320, 568, 20, 0), (375, 667, 20, 0), (375, 812, 44, 34),
            (393, 852, 59, 34), (430, 932, 59, 34), (440, 956, 62, 34)
        ]
        for (width, height, top, bottom) in phones {
            for volume in [false, true] {
                let layout = VinylPlayerGeometry(size: CGSize(width: width, height: height), top: top,
                                                 bottom: bottom, showsVolume: volume)
                #expect(layout.volumeHeight == (volume ? 40 : 0))
                #expect(layout.disc.minY >= top + 44)
                #expect(layout.disc.maxY < layout.footerTop)
                #expect(layout.footerTop + layout.footerHeight == height - bottom - 4)
                let bar = layout.source(nil)
                var previous = layout.label(bar, progress: 0)
                for step in 0...100 {
                    let t = CGFloat(step) / 100
                    let card = layout.card(bar, progress: t)
                    let label = layout.label(bar, progress: t)
                    #expect(card.insetBy(dx: -0.01, dy: -0.01).contains(label))
                    #expect(label.midY <= previous.midY + 0.01)
                    #expect(label.width >= previous.width - 0.01)
                    previous = label
                }
            }
        }
    }

    @Test func eitherHorizontalDirectionReturnsToTheSameRecord() throws {
        for side in [CGFloat(-1), CGFloat(1)] {
            let swipe = try #require(VinylLyricsSwipe(translation: CGPoint(x: 12 * side, y: 2),
                                                       velocity: .zero, width: 390))
            #expect(swipe.direction == side)
            #expect(swipe.commits(CGPoint(x: 110 * side, y: 13), velocity: .zero))
            #expect(swipe.commits(CGPoint(x: 40 * side, y: 8), velocity: CGPoint(x: 740 * side, y: 40)))
            #expect(!swipe.commits(CGPoint(x: 20 * side, y: 1), velocity: CGPoint(x: 1400 * side, y: 0)))
            #expect(!swipe.commits(CGPoint(x: 55 * side, y: 3), velocity: .zero))
            #expect(!swipe.commits(CGPoint(x: 130 * side, y: 132), velocity: .zero))
            #expect(!swipe.commits(CGPoint(x: 101 * side, y: 0), velocity: CGPoint(x: -400 * side, y: 0)))
            #expect(!swipe.commits(CGPoint(x: -135 * side, y: 0), velocity: .zero))
        }
    }

    @Test func lyricSwipesLeaveTapsVerticalScrollingAndDiagonalDragsAlone() {
        for start in [CGPoint.zero, CGPoint(x: 0, y: -18), CGPoint(x: 8, y: 16),
                      CGPoint(x: -13, y: 10), CGPoint(x: 9, y: -12)] {
            #expect(VinylLyricsSwipe(translation: start, velocity: .zero, width: 390) == nil)
        }
        #expect(VinylLyricsSwipe(translation: .zero, velocity: CGPoint(x: 12, y: 810), width: 390) == nil)
        #expect(VinylLyricsSwipe(translation: .zero, velocity: CGPoint(x: -540, y: 9), width: 390) != nil)
    }

    @Test func lyricSwipePreviewTracksReversalsWithoutOvershoot() throws {
        for width in [CGFloat(280), 360, 430, 744] {
            let left = try #require(VinylLyricsSwipe(translation: CGPoint(x: -12, y: 1), velocity: .zero, width: width))
            let right = try #require(VinylLyricsSwipe(translation: CGPoint(x: 12, y: 1), velocity: .zero, width: width))
            var previous = CGFloat.zero
            for x in 0...300 {
                let value = left.progress(CGPoint(x: -CGFloat(x), y: 0))
                let mirror = right.progress(CGPoint(x: CGFloat(x), y: 0))
                #expect(value == mirror && value >= previous && value <= 1)
                #expect(value - previous < 0.011)
                previous = value
            }
            #expect(previous == 1)
            #expect(left.progress(CGPoint(x: 48, y: 0)) == 0)
            #expect(right.progress(.zero) == 0)
        }
    }

    @Test func onlyVisibleLyricsReceiveHorizontalSwipesAndOptionsClearTheControls() throws {
        for height in [CGFloat(568), 667, 852, 956] {
            for volume in [false, true] {
                let layout = VinylPlayerGeometry(size: CGSize(width: 390, height: height),
                                                 top: 54, bottom: 34, showsVolume: volume)
                func area(_ visible: Bool = true, hidden: Bool = false,
                          menu: Bool = false, voiceOver: Bool = false) -> CGRect? {
                    layout.lyricsSwipeArea(lyricsVisible: visible, controlsHidden: hidden,
                                          menuOpen: menu, voiceOver: voiceOver)
                }
                let normal = try #require(area())
                let immersive = try #require(area(hidden: true))
                let scrubber = CGPoint(x: 195, y: layout.footerTop + 104)
                #expect(!normal.contains(scrubber) && immersive.contains(scrubber))
                #expect(!normal.contains(CGPoint(x: 195, y: layout.top + 22)))
                #expect(area(false) == nil && area(menu: true) == nil && area(voiceOver: true) == nil)
                #expect(layout.optionsBounds.minY == layout.panel.minY)
                #expect(layout.optionsBounds.maxY < layout.footerTop + 28)
                #expect(layout.optionsBounds.maxX == layout.panel.maxX)
            }
        }
        let wide = VinylPlayerGeometry(size: CGSize(width: 844, height: 390), top: 0, bottom: 20, showsVolume: false)
        #expect(wide.lyricsSwipeArea(lyricsVisible: true, controlsHidden: true, menuOpen: false, voiceOver: false) == nil)
    }

    @Test func vinylPullLeavesTheLyricsScrubberAndSidewaysSwipesAlone() {
        func accepts(_ y: CGFloat, _ xSpeed: CGFloat, _ ySpeed: CGFloat, onDisc: Bool) -> Bool {
            VinylPlayerGeometry.acceptsPull(startY: y, handleBottom: 106, artworkBottom: onDisc ? 640 : nil,
                                           velocity: CGPoint(x: xSpeed, y: ySpeed))
        }
        #expect(accepts(90, 1, 45, onDisc: false))
        #expect(accepts(320, 30, 380, onDisc: true))
        #expect(!accepts(320, 30, 380, onDisc: false))
        #expect(!accepts(320, 400, 80, onDisc: true))
        #expect(!accepts(320, 300, 340, onDisc: true))
        #expect(!accepts(745, 12, 420, onDisc: true))
        #expect(!accepts(85, 0, -150, onDisc: false))
        #expect(!VinylPlayerGeometry.shouldClose(distance: 4, speed: 1500))
        #expect(!VinylPlayerGeometry.shouldClose(distance: 78, speed: 80))
        #expect(!VinylPlayerGeometry.shouldClose(distance: 210, speed: -720))
        #expect(VinylPlayerGeometry.shouldClose(distance: 44, speed: 800))
        #expect(VinylPlayerGeometry.shouldClose(distance: 122, speed: 0))
    }

    @Test func liftTracksTheFingerWithoutTurningSidewaysSwipesIntoOpens() {
        let layout = VinylPlayerGeometry(size: CGSize(width: 440, height: 956), top: 62, bottom: 34, showsVolume: false)
        let bar = layout.source(nil)
        func lift(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            VinylPlayerGeometry.liftProgress(translation: CGSize(width: x, height: y), sourceY: bar.minY)
        }
        #expect(lift(1, -8) == 0)
        #expect(lift(0, 84) == 0)
        #expect(lift(48, -73) == 0)
        #expect(lift(115, -18) == 0)
        #expect(lift(-115, -18) == 0)
        #expect(lift(0, -24) > 0)
        #expect(gesture(0, -24) == nil)
        #expect(gesture(0, -110) == .open)
        let card = layout.card(bar, progress: lift(4, -110))
        #expect(abs(card.minY - (bar.minY - 110)) < 0.01)
        #expect(lift(0, -900) > lift(0, -500))
        #expect(abs(lift(0, -bar.minY * 0.75) - 0.75) < 0.001)
        #expect(lift(0, -bar.minY * 0.97) == 1)
        #expect(lift(0, -5000) == 1)
        #expect(layout.card(bar, progress: lift(2, -bar.minY)) == CGRect(origin: .zero, size: layout.size))
        #expect(VinylPlayerGeometry.liftProgress(translation: CGSize(width: 0, height: -110), sourceY: 0) == 0)
    }

    @Test func fullLiftIsContinuousAndReleaseNeverOvershoots() {
        for height: CGFloat in [440, 539, 650, 701, 806, 850] {
            var previous: CGFloat = 0
            for step in 0...200 {
                let fraction = CGFloat(step) / 200
                let p = VinylPlayerGeometry.liftProgress(
                    translation: CGSize(width: 0, height: -height * fraction), sourceY: height
                )
                #expect(p >= previous - 0.0001 && p <= 1)
                if step >= 8 { #expect(p - previous < 0.011) }
                previous = p
            }
            #expect(previous == 1)
            let last = VinylPlayerGeometry.contentProgress(8 / height, sourceY: height)
            #expect(last * height < 1)
        }

        for slope: CGFloat in [-2, 0, 0.5, 2, 3, 12] {
            var previous: CGFloat = 0
            for step in 0...120 {
                let t = CGFloat(step) / 120
                let p = VinylPlayerGeometry.settleFraction(t, initialSlope: slope)
                #expect(p >= previous && p <= 1)
                if step == 120 { #expect(1 - previous < 0.0003) }
                previous = p
            }
            #expect(previous == 1)
        }
    }

    @Test func dragFromDiscCanReachBarWithinOneScreen() {
        for start: CGFloat in [84, 240, 360, 610] {
            let distance = VinylPlayerGeometry.pullTravel(startY: start, barY: 800, viewport: 956, bottom: 34)
            #expect(distance > 0 && distance <= 800)
            #expect(start + distance <= 922)
            if start == 84 { #expect(distance == 800) }
        }
    }

    @Test func highRefreshHonorsTheScreenAndLowPowerMode() {
        let pro = AppAnimation.interactiveFrameRate(maximum: 120, lowPower: false)
        #expect(pro.minimum == 60 && pro.maximum == 120)
        #expect(AppAnimation.interactiveFrameRate(maximum: 90, lowPower: false).maximum == 90)
        #expect(AppAnimation.interactiveFrameRate(maximum: 144, lowPower: false).maximum == 120)
        #expect(AppAnimation.interactiveFrameRate(maximum: 60, lowPower: false).maximum == CAFrameRateRange.default.maximum)
        #expect(AppAnimation.interactiveFrameRate(maximum: 120, lowPower: true).maximum == CAFrameRateRange.default.maximum)
    }

    @Test @MainActor func themeChoicePersistsIndependentlyOfAppearance() throws {
        let name = "Coda.AccentTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("dark", forKey: "settings.appearance")
        #expect(ThemeAccent.load(from: defaults) == nil)
        #expect(ThemeAccent(rgb: -1) == nil)
        #expect(ThemeAccent(rgb: 0x1000000) == nil)
        for rgb in [0, 0xFFFFFF, 0x007AFF, 0x62D9BD, 0xAE42ED] {
            let choice = try #require(ThemeAccent(rgb: rgb))
            ThemeAccent.save(choice, to: defaults)
            #expect(ThemeAccent.load(from: defaults) == choice)
            #expect(ThemeAccent(color: choice.color)?.rgb == rgb)
            let light = choice.components(dark: false)
            let dark = choice.components(dark: true)
            #expect(light.x <= 1 && light.y <= 1 && light.z <= 1)
            #expect(dark.x >= 0 && dark.y >= 0 && dark.z >= 0)
        }
        ThemeAccent.save(nil, to: defaults)
        #expect(ThemeAccent.load(from: defaults) == nil)
        #expect(defaults.string(forKey: "settings.appearance") == "dark")
    }

    @Test func lyricJumpRejectsReplacedRowsAndRespectsTimingCorrection() {
        let first = LyricLine(id: 0, time: 0.2, text: "第一句")
        let second = LyricLine(id: 1, time: 3, text: "第二句")
        let lyrics = ParsedLyrics(lines: [first, second])
        let replaced = ParsedLyrics(lines: [first, LyricLine(id: 1, time: 6, text: "新版本")])
        #expect(LyricSeekTarget.time(for: second, at: 1, in: lyrics, offset: 0.5) == 2.5)
        #expect(LyricSeekTarget.time(for: first, at: 0, in: lyrics, offset: 1) == 0)
        #expect(LyricSeekTarget.time(for: second, at: 0, in: lyrics, offset: 0) == nil)
        #expect(LyricSeekTarget.time(for: second, at: 1, in: replaced, offset: 0) == nil)
        #expect(LyricSeekTarget.time(for: second, at: 1, in: nil, offset: 0) == nil)
        #expect(LyricSeekTarget.time(for: second, at: 5, in: lyrics, offset: 0) == nil)
        #expect(LyricSeekTarget.time(for: second, at: 1, in: lyrics, offset: .nan) == nil)
    }

    @Test func mobileVolumeIsHiddenWithoutLeavingAGap() {
        let defaultEnabled = NowPlayingControlMetrics.mobileVolumeDefault
        #expect(!defaultEnabled)
        for width: CGFloat in [256, 311, 356, 376, 420, 768, 960] {
            let hidden = NowPlayingControlMetrics(width: width, showsVolume: defaultEnabled)
            let shown = NowPlayingControlMetrics(width: width, showsVolume: true)
            #expect(hidden.transportGap == 0)
            #expect(hidden.volumeHeight == 0)
            #expect(hidden.trackHeight == shown.trackHeight)
            #expect(hidden.progressHeight == shown.progressHeight)
            #expect(hidden.transportHeight == shown.transportHeight)
            #expect(abs(hidden.overlayHeight(fullControls: true) - 224 * hidden.scale) < 0.01)
            #expect(abs(shown.overlayHeight(fullControls: true) - 280 * shown.scale) < 0.01)
            #expect(hidden.overlayHeight(fullControls: false) == shown.utilityHeight)
        }
    }

    @Test func landscapeVolumeDoesNotResizePlaybackButtons() {
        for height: CGFloat in [279, 334, 361, 399, 420] {
            let hidden = NowPlayingControlMetrics(landscapeHeight: height, showsVolume: false)
            let shown = NowPlayingControlMetrics(landscapeHeight: height, showsVolume: true)
            #expect(hidden.transportHeight == shown.transportHeight)
            #expect(hidden.utilityHeight == shown.utilityHeight)
            #expect(hidden.totalHeight < shown.totalHeight)
            #expect(hidden.totalHeight < height)
        }
    }

    @Test func iPadReclaimsVolumeSpaceBeforeSizingTheCover() {
        for size in [CGSize(width: 1133, height: 700), CGSize(width: 1180, height: 776),
                     CGSize(width: 1376, height: 988)] {
            let hidden = NowPlayingSplitColumnPlan(size: size, volumeEnabled: false)
            let shown = NowPlayingSplitColumnPlan(size: size, volumeEnabled: true)
            #expect(!hidden.showsVolume)
            #expect(hidden.volumeHeight == 0)
            #expect(hidden.transportGap == 0)
            #expect(abs(hidden.totalHeight - hidden.geometry.contentHeight) < 0.1)
            #expect(shown.showsVolume)
            #expect(shown.volumeHeight > 0)
            #expect(hidden.coverSize >= shown.coverSize)
        }
    }

    @Test func metadataFollowsTheCurrentLineOnly() {
        func caption(_ index: Int?, instrumental: Bool = false, enabled: Bool = true) -> (String, String) {
            let lyrics = ParsedLyrics(lines: [
                LyricLine(id: 0, time: 0, text: "  第一行 "),
                LyricLine(id: 1, time: 1, text: "第二行"),
                LyricLine(id: 2, time: 2, text: "  ")
            ], isInstrumental: instrumental)
            return SystemPlaybackCaption.values(title: "歌曲", artist: "歌手", lyrics: lyrics, index: index, enabled: enabled)
        }
        #expect(caption(0).0 == "第一行")
        #expect(caption(1).0 == "第二行")
        #expect(caption(0).1 == "歌曲 · 歌手")
        #expect(caption(1, instrumental: true).0 == "歌曲")
        #expect(caption(1, enabled: false).1 == "歌手")
        for index: Int? in [nil, 2, -1, 3] {
            #expect(caption(index).0 == "歌曲")
            #expect(caption(index).1 == "歌手")
        }
    }

    private func gesture(_ dx: CGFloat, _ dy: CGFloat, predictedX: CGFloat = 0,
                         predictedY: CGFloat = 0, canGoBack: Bool = true) -> MiniPlayerInput.Action? {
        let input = MiniPlayerInput.drag(translation: CGSize(width: dx, height: dy),
                                         predicted: CGSize(width: predictedX, height: predictedY))
        return input.action(canGoBack: canGoBack)
    }

    @Test func phoneScrollEndClearsBothFloatingBars() {
        // The safe area already includes the home indicator. A paused song
        // still owns its full row, but editing collapses it.
        for margin: CGFloat in [0, 6] {
            func gap(_ track: Bool, _ editing: Bool) -> CGFloat {
                PhoneDockLayout.scrollClearance(hasTrack: track, editing: editing,
                                                landscape: false, bottomMargin: margin)
            }
            #expect(gap(true, false) == 134 + margin)
            #expect(gap(false, false) == 74 + margin)
            #expect(gap(true, true) == gap(false, false))
            #expect(gap(false, true) == gap(false, false))
            #expect(PhoneDockLayout.showsPlayer(hasTrack: true, editing: false))
            #expect(!PhoneDockLayout.showsPlayer(hasTrack: true, editing: true))
            #expect(PhoneDockLayout.scrollClearance(hasTrack: true, editing: false,
                                                     landscape: true, bottomMargin: margin) == 8)
        }
    }

    @Test func systemTabsNeverReserveTheAccessoryTwice() {
        for track in [false, true] {
            for editing in [false, true] {
                for landscape in [false, true] {
                    let gap = PhoneDockLayout.scrollClearance(
                        hasTrack: track, editing: editing, landscape: landscape,
                        bottomMargin: 0, systemInsets: true
                    )
                    #expect(gap == Theme.Layout.scrollBreathingMargin)
                }
            }
        }
    }

    @Test func dockOnlySelectsOnADeliberateHorizontalDrag() {
        func target(_ x: CGFloat, _ dx: CGFloat, _ dy: CGFloat, width: CGFloat = 100) -> Int? {
            DockTabDrag.target(x: x, translation: CGSize(width: dx, height: dy), cellWidth: width, count: 3)
        }
        #expect(target(263, 220, 3) == 2)
        #expect(target(130, -107, 2) == 1)
        #expect(target(-5, -100, 0) == 0)
        #expect(target(340, 195, 0) == 2)
        #expect(target(101, 7, 0) == nil)
        #expect(target(104, 20, 20) == nil)
        #expect(target(120, 30, -80) == nil)
        #expect(target(120, 50, 2, width: 0) == nil)
        #expect(target(.nan, 50, 2) == nil)
        #expect(DockTabDrag.target(x: 8, translation: CGSize(width: 8, height: 0), cellWidth: 40, count: 0) == nil)
    }

    @Test func onlyTheSearchRootOwnsTheKeyboard() {
        for tab in [IOSTab.home, .explore, .library] {
            #expect(!tab.ownsSearchField(atRoot: true))
            #expect(!tab.ownsSearchField(atRoot: false))
        }
        #expect(IOSTab.search.ownsSearchField(atRoot: true))
        #expect(!IOSTab.search.ownsSearchField(atRoot: false))
    }

    @Test func searchReturnsToTheLastRealTab() {
        var tabs = PhoneTabSelection()
        for origin in [IOSTab.home, .explore, .library, .home, .library] {
            tabs.current = origin
            #expect(!tabs.showsDockField(atRoot: true, landscape: false))
            tabs.current = .search
            tabs.current = .search
            #expect(tabs.returnTab == origin)
            #expect(tabs.showsDockField(atRoot: true, landscape: false))
            tabs.current = tabs.returnTab
            #expect(tabs.current == origin)
        }
    }

    @Test func searchDetailAndRotationDoNotChangeTheReturnDestination() {
        var tabs = PhoneTabSelection()
        tabs.current = .library
        tabs.current = .search
        #expect(!tabs.showsDockField(atRoot: false, landscape: false))
        #expect(!tabs.showsDockField(atRoot: true, landscape: true))
        #expect(!tabs.showsDockField(atRoot: false, landscape: true))
        #expect(tabs.showsDockField(atRoot: true, landscape: false))
        #expect(tabs.returnTab == .library)
    }

    @Test func dockTucksInWhenSearchingAndReservesSpaceForTyping() {
        for width: CGFloat in [320, 375, 390, 402, 430, 440] {
            let normal = PhoneDockLayout(width: width, expanded: false, editing: false)
            let search = PhoneDockLayout(width: width, expanded: true, editing: false)
            let editing = PhoneDockLayout(width: width, expanded: true, editing: true)
            let stale = PhoneDockLayout(width: width, expanded: false, editing: true)
            #expect(normal.trailingWidth == normal.height)
            #expect(normal.leadingWidth >= 3 * 44 + 8)
            #expect(search.leadingWidth == search.height)
            #expect(search.leadingWidth == editing.leadingWidth)
            #expect(search.leadingWidth >= 44)
            #expect(editing.trailingWidth >= 168)
            #expect(!stale.showsDismiss)
            #expect(stale.trailingWidth == normal.trailingWidth)
            #expect(search.margin > normal.margin)
            #expect(search.gap > normal.gap)
            #expect(search.trailingWidth > editing.trailingWidth)
            for layout in [normal, search, editing, stale] {
                let buttons = layout.leadingWidth + layout.trailingWidth + layout.gap
                let endEditing: CGFloat = layout.showsDismiss ? (layout.height + layout.gap) : 0
                #expect(buttons + endEditing + 2 * layout.margin == width)
            }
        }
    }

    @Test func largePhoneGlassAlignsAcrossTheTwoStates() {
        let tabs = PhoneDockLayout(width: 440, expanded: false, editing: false)
        let search = PhoneDockLayout(width: 440, expanded: true, editing: false)
        #expect(tabs.leadingWidth == 330)
        #expect(tabs.trailingWidth == 62)
        #expect(search.margin == 28)
        #expect(search.leadingWidth == 48)
        #expect(search.trailingWidth == 324)
        // Centers of the outer caps move no more than a point.
        let startCenter = tabs.margin + tabs.height / 2
        let endCenter = search.margin + search.height / 2
        #expect(abs(startCenter - endCenter) <= 1)
    }

    @Test func tapsOpenAndWeakOrRetractedDragsDoNothing() {
        #expect(MiniPlayerInput.tap.action(canGoBack: true) == .open)
        // Even if a recognized drag ends at the start, it must not open.
        #expect(gesture(0, 0) == nil)
        #expect(gesture(12, 3) == nil)
        #expect(gesture(-18, -4, predictedX: -240) == nil)
        #expect(gesture(30, -4, predictedX: 190) == nil)
        #expect(gesture(42, 0, predictedX: -200) == nil)
        #expect(gesture(-51, 0) == nil)
    }

    @Test func horizontalSwipesRequireClearDirectionAndDistance() {
        #expect(gesture(-76, -13) == .next)
        #expect(gesture(56, 0) == .previous)
        #expect(gesture(-38, 2, predictedX: -160) == .next)
        #expect(gesture(40, 0, predictedX: 145) == .previous)
        #expect(gesture(85, 8, canGoBack: false) == nil)
        #expect(gesture(-85, 8, canGoBack: false) == .next)
    }

    @Test func upwardDragsAreDistinctFromDiagonalAndDownwardMotion() {
        #expect(gesture(-62, -48, predictedX: -200, predictedY: -190) == nil)
        #expect(gesture(48, -73, predictedY: -240) == nil)
        #expect(gesture(3, 86) == nil)
        #expect(gesture(1, -19, predictedY: -181) == nil)
        #expect(gesture(0, -51) == .open)
        #expect(gesture(-4, -34, predictedY: -130) == .open)
    }

    @Test func miniPlayerCaptionFallsBackWithoutValidText() {
        var lyrics = ParsedLyrics(lines: [
            LyricLine(id: 0, time: 1, text: "   第一句\n副声部  "),
            LyricLine(id: 1, time: 4, text: " \n "),
            LyricLine(id: 2, time: 7, text: "最后一句")
        ])
        #expect(MiniPlayerLyric.current(lyrics, index: 0, enabled: true)?.text == "第一句 副声部")
        #expect(MiniPlayerLyric.current(lyrics, index: 2, enabled: true)?.text == "最后一句")
        #expect(MiniPlayerLyric.current(lyrics, index: 0, enabled: false) == nil)
        #expect(MiniPlayerLyric.current(nil, index: 0, enabled: true) == nil)
        for index: Int? in [nil, -1, 1, 3] {
            #expect(MiniPlayerLyric.current(lyrics, index: index, enabled: true) == nil)
        }
        lyrics.isInstrumental = true
        #expect(MiniPlayerLyric.current(lyrics, index: 0, enabled: true) == nil)
    }

    @Test @MainActor func pausedSeeksAndTrackChangesUseThePlayerCursor() {
        let cursor = LyricsCursor()
        let lyrics = ParsedLyrics(lines: [
            LyricLine(id: 0, time: 0, text: "起始"),
            LyricLine(id: 1, time: 4, text: "下一行")
        ])
        func seek(_ t: Double, _ offset: Double = 0) -> String? {
            cursor.synchronize(lyrics: lyrics, at: t, playing: false, duration: 10,
                               advanceTime: 0, timeOffset: offset)
            return MiniPlayerLyric.current(lyrics, index: cursor.activeIndex, enabled: true)?.text
        }
        #expect(seek(1) == "起始")
        #expect(seek(5) == "下一行")
        #expect(seek(2) == "起始")
        #expect(seek(3.5, 0.7) == "下一行")
        cursor.synchronize(lyrics: nil, at: 0, playing: false)
        #expect(cursor.activeIndex == nil)
    }

    @Test func lyricScrollingUsesSongTimeAndClampsTheEdges() throws {
        let lyrics = ParsedLyrics(lines: [
            LyricLine(id: 0, time: 1, text: "第一声部"),
            LyricLine(id: 1, time: 1, text: "另一个声部"),
            LyricLine(id: 2, time: 5, text: "结束")
        ])
        let line = try #require(MiniPlayerLyric.current(lyrics, index: 0, enabled: true))
        #expect(line.end == 5)
        #expect(line.progress(at: 0) == 0)
        #expect(abs(line.progress(at: 3) - 0.5) < 0.0001)
        #expect(line.progress(at: 9) == 1)
        #expect(line.progress(at: .nan) == 0)
    }

    @Test func artworkVariantsDoNotCollide() {
        let a = URL(string: "https://example.com/tall.m3u8")!
        let b = URL(string: "https://example.com/square.m3u8")!
        let album = AppleMusicPage.Album(id: "1", title: "A", artists: [], tracks: [], tallVideo: a, squareVideo: b)
        #expect(MotionCoverMatcher.Format.tall.playlist(in: album) == a)
        #expect(MotionCoverMatcher.Format.square.playlist(in: album) == b)
    }

    @Test func sameNameUsesWorksAndAliases() {
        let target = ArtistMotionTarget(id: 7, name: "周杰倫", aliases: ["Jay Chou", "周董"],
                                        songs: ["晴天"], albums: ["葉惠美"])
        #expect(target.matches("周杰伦"))
        #expect(target.matches("JAY CHOU"))
        #expect(target.matches("周董"))
        #expect(!target.matches("不相关歌手"))
        let first = AppleArtistPage(id: "12", name: "Jay Chou", songs: ["xyz"], albums: [], video: nil)
        let second = AppleArtistPage(id: "21", name: "周杰伦", songs: ["晴天"], albums: ["叶惠美"], video: nil)
        let third = AppleArtistPage(id: "33", name: "周杰倫", songs: [], albums: [], video: nil)
        #expect(ArtistMotionMatcher.best([first, second], target: target)?.id == "21")
        #expect(ArtistMotionMatcher.best([first, third], target: target) == nil)
    }

    @Test func artistVideoOnlyComesFromTheArtistHeader() throws {
        func page(_ sections: [[String: Any]]) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: ["data": [["data": ["sections": sections]]]])
            return "<script id=\"serialized-server-data\">\(String(decoding: data, as: UTF8.self))</script>"
        }
        func item(_ title: String, _ kind: String, _ id: String) -> [String: Any] {
            ["title": title, "contentDescriptor": ["kind": kind, "identifiers": ["storeAdamID": id]]]
        }
        let track = item("作品 A", "song", "1")
        var header = item("歌手 A", "artist", "2")
        var album = item("昨日", "album", "3")
        album["videoArtwork"] = ["video": "https://mvod.itunes.apple.com/album.m3u8"]
        let shelf: [String: Any] = ["tracks": [track], "id": "featured-content-and-tracks"]
        let songs: [String: Any] = ["id": "song-list", "items": [shelf, album]]
        let without = try page([["id": "artist-header", "items": [header]], songs])
        #expect(AppleMusicPage.artistProfile(without, expectedID: "2")?.video == nil)
        header["videoArtwork"] = ["dictionary": ["motionArtistSquare1x1": ["video": "https://mvod.itunes.apple.com/artist.m3u8"]]]
        let html = try page([["id": "artist-header", "items": [header]], songs])
        let profile = AppleMusicPage.artistProfile(html, expectedID: "2")
        #expect(profile?.video?.lastPathComponent == "artist.m3u8")
        #expect(profile?.songs == ["作品a"])
        #expect(profile?.albums == ["昨日"])
        #expect(AppleMusicPage.artistProfile(html, expectedID: "9") == nil)
        #expect(AppleMusicPage.artistHits(html).map(\.id) == ["2"])
    }


    @Test @MainActor func diskHitsRespectTheRequestedAspectRatio() async throws {
        let payload: [String: Any] = [
            "id": 5, "name": "A song", "ar": [["id": 1, "name": "Artist"]],
            "al": ["id": 2, "name": "Album"], "dt": 180000
        ]
        let track = try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: payload))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = try #require(MotionCoverStore.albumKey(track))
        let index = [
            key: MotionCoverStore.Entry(file: "1.mp4", matched: true, checkedAt: Date()),
            "square|" + key: MotionCoverStore.Entry(file: "1-square.mp4", matched: true, checkedAt: Date())
        ]
        for name in ["1.mp4", "1-square.mp4"] {
            try Data([0]).write(to: directory.appendingPathComponent(name))
        }
        try JSONEncoder().encode(index).write(to: directory.appendingPathComponent("index.json"))
        let store = MotionCoverStore(directory: directory)
        let square = await store.video(for: track, format: .square)
        let portrait = await store.video(for: track, format: .tall)
        #expect(square?.lastPathComponent == "1-square.mp4")
        #expect(portrait?.lastPathComponent == "1.mp4")
        store.clear()
        #expect(store.cached(for: track, format: .square) == nil)
        #expect(store.cached(for: track, format: .tall) == nil)
    }

    @Test func localizedNamesRequireCorroboration() {
        let target = ArtistMotionTarget(id: 1, name: "周杰伦", aliases: [], songs: ["晴天", "七里香"], albums: ["七里香"])
        let uncertain = AppleArtistPage(id: "2", name: "Jay Chou", songs: ["七里香"], albums: ["七里香"], video: nil)
        let confirmed = AppleArtistPage(id: "3", name: "Jay Chou", songs: ["晴天", "七里香"], albums: ["七里香"], video: nil)
        #expect(ArtistMotionMatcher.best([uncertain], target: target) == nil)
        #expect(ArtistMotionMatcher.best([confirmed], target: target)?.id == "3")
    }

    @Test func noLyricsUseOrdinaryMetadata() {
        let result = SystemPlaybackCaption.values(title: "Cloud", artist: "Sky", lyrics: nil, index: nil, enabled: true)
        #expect(result.title == "Cloud")
        #expect(result.artist == "Sky")
    }

    /// Optional read-only probe. It has no account credentials and never downloads a video.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CODA_ARTIST_PROBE"] == "1"))
    func samplePublicCatalog() async {
        let url = URL(string: "https://music.apple.com/us/artist/billie-eilish/1065981054")!
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let html = String(decoding: data, as: UTF8.self)
            let found = AppleMusicPage.artistProfile(html, expectedID: "1065981054")
            print("Artist fixture status", (response as? HTTPURLResponse)?.statusCode ?? 0, "parsed", found != nil,
                  "video", found?.video != nil, "songs", found?.songs.count ?? 0, "albums", found?.albums.count ?? 0)
            if let playlist = found?.video {
                let session = MotionCoverFetcher.defaultSession
                let (master, _) = try await session.data(from: playlist)
                if let variant = MotionCoverPlaylist.variant(in: String(decoding: master, as: UTF8.self), at: playlist) {
                    let (bytes, _) = try await session.data(from: variant)
                    let video = MotionCoverPlaylist.mediaFile(in: String(decoding: bytes, as: UTF8.self), at: variant)
                    print("Artist fixture media", video != nil, "size", video?.length ?? 0)
                } else { print("Artist fixture no usable rendition") }
            }
            let example = ArtistMotionTarget(id: 7, name: "周杰伦", aliases: ["Jay Chou"],
                                             songs: ["晴天", "七里香"], albums: ["范特西"])
            let match = try await MotionCoverFetcher().findArtist(example)
            print("Artist fixture search parsed", match != nil, "video", match?.video != nil,
                  "songs", match?.songs.count ?? 0, "albums", match?.albums.count ?? 0)
        } catch { print("Artist fixture unavailable", error.localizedDescription) }
    }
}
