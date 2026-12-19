import Foundation
import Testing
@testable import CodaCore

struct GlassPlayerTests {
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

    @Test func horizontalSwipesIgnoreVerticalDragsAndTaps() {
        let next = BarSwipe.direction(translation: CGSize(width: -50, height: 3), predicted: .zero)
        let previous = BarSwipe.direction(translation: CGSize(width: 28, height: 0), predicted: CGSize(width: 180, height: 2))
        #expect(next == .next)
        #expect(previous == .previous)
        #expect(BarSwipe.direction(translation: CGSize(width: 54, height: -120), predicted: .zero) == nil)
        #expect(BarSwipe.direction(translation: CGSize(width: -9, height: 2), predicted: .zero) == nil)
    }

    @Test func artworkVariantsDoNotCollide() {
        let a = URL(string: "https://example.com/tall.m3u8")!
        let b = URL(string: "https://example.com/square.m3u8")!
        let album = AppleMusicPage.Album(id: "1", title: "A", artists: [], tracks: [], tallVideo: a, squareVideo: b)
        #expect(MotionCoverMatcher.Format.tall.playlist(in: album) == a)
        #expect(MotionCoverMatcher.Format.square.playlist(in: album) == b)
    }
}
