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
        let songs: [String: Any] = ["id": "song-list", "items": [track, album]]
        let without = try page([["id": "artist-header", "items": [header]], songs])
        #expect(AppleMusicPage.artistProfile(without, expectedID: "2")?.video == nil)
        header["videoArtwork"] = ["dictionary": ["motionArtistHeader": ["video": "https://mvod.itunes.apple.com/artist.m3u8"]]]
        let html = try page([["id": "artist-header", "items": [header]], songs])
        let profile = AppleMusicPage.artistProfile(html, expectedID: "2")
        #expect(profile?.video?.lastPathComponent == "artist.m3u8")
        #expect(profile?.songs == ["作品a"])
        #expect(profile?.albums == ["昨日"])
        #expect(AppleMusicPage.artistProfile(html, expectedID: "9") == nil)
        #expect(AppleMusicPage.artistHits(html).map(\.id) == ["2"])
    }

    @Test func noLyricsUseOrdinaryMetadata() {
        let result = SystemPlaybackCaption.values(title: "Cloud", artist: "Sky", lyrics: nil, index: nil, enabled: true)
        #expect(result.title == "Cloud")
        #expect(result.artist == "Sky")
    }

    /// Optional read-only probe. It has no account credentials and never downloads a video.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CODA_ARTIST_PROBE"] == "1"))
    func samplePublicCatalog() async {
        let url = URL(string: "https://music.apple.com/us/artist/taylor-swift/159260351")!
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let html = String(decoding: data, as: UTF8.self)
            let found = AppleMusicPage.artistProfile(html, expectedID: "159260351")
            print("Artist fixture status", (response as? HTTPURLResponse)?.statusCode ?? 0, "parsed", found != nil,
                  "video", found?.video != nil, "songs", found?.songs.count ?? 0, "albums", found?.albums.count ?? 0)
            if found?.video == nil {
                let regex = try NSRegularExpression(pattern: #""(?:motion[A-Za-z0-9]+|[A-Za-z0-9]*[vV]ideo[A-Za-z0-9]*|artist-[\w-]+)""#)
                let keys = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
                    .compactMap { Range($0.range, in: html).map { String(html[$0]) } }
                print("Artist fixture schema", Set(keys).sorted().prefix(45))
            }
        } catch { print("Artist fixture unavailable", error.localizedDescription) }
    }
}
