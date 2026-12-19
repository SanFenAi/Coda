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
