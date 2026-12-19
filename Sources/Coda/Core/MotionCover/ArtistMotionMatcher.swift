import Foundation

/// Match the person before looking at the artwork. A video on a different
/// artist's page is not a substitute for a static image on the right page.
struct ArtistMotionTarget: Hashable, Sendable {
    let id: Int
    let names: [String]
    let songs: Set<String>
    let albums: Set<String>

    init(id: Int, name: String, aliases: [String], songs: [String], albums: [String]) {
        self.id = id
        var seen = Set<String>()
        let spellings = ([name] + aliases).flatMap { value -> [String] in
            let parts = value.components(separatedBy: CharacterSet(charactersIn: "(（)）【】[]/、;；"))
            return [value] + parts
        }
        self.names = spellings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(RecordingArtistName.key($0)).inserted }
        self.songs = Set(songs.prefix(50).map(RecordingMatcher.normalized)).subtracting([""])
        self.albums = Set(albums.prefix(40).map(RecordingMatcher.normalized)).subtracting([""])
    }

    var identity: String {
        "artist|\(id)|" + names.map(RecordingArtistName.key).joined(separator: "|")
    }

    func matches(_ name: String) -> Bool {
        let other = RecordingArtistName.spellings(of: name)
        return names.contains { !RecordingArtistName.spellings(of: $0).isDisjoint(with: other) }
    }
}

struct AppleArtistPage: Equatable, Sendable {
    let id: String
    let name: String
    let songs: Set<String>
    let albums: Set<String>
    let video: URL?
}

struct ArtistMotionMatcher: Sendable {
    let searchPage: @Sendable (String) async throws -> String
    let artistPage: @Sendable (String) async throws -> String

    // Some storefronts display only the English credit for a Chinese search
    // (and vice versa). A differently written name needs two independent works.
    static func crossesScripts(_ name: String, target: ArtistMotionTarget) -> Bool {
        func han(_ s: String) -> Bool {
            s.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) }
        }
        func latin(_ s: String) -> Bool {
            s.range(of: "[A-Za-z]", options: .regularExpression) != nil
        }
        return target.names.contains { (han($0) && !han(name) && latin(name)) || (latin($0) && !han($0) && han(name)) }
    }

    static func best(_ pages: [AppleArtistPage], target: ArtistMotionTarget) -> AppleArtistPage? {
        let ranked = pages.compactMap { page -> (page: AppleArtistPage, score: Int)? in
            let songs = page.songs.intersection(target.songs)
            let albums = page.albums.intersection(target.albums)
            let localizedMatch = songs.union(albums).count >= 2 && crossesScripts(page.name, target: target)
            guard target.matches(page.name) || localizedMatch else { return nil }
            let score = songs.count * 2 + albums.count * 3
            return (page, score)
        }.sorted { $0.score > $1.score }
        guard let winner = ranked.first else { return nil }
        if ranked.count > 1, winner.score == ranked[1].score { return nil }
        return winner.page
    }

    func find(_ target: ArtistMotionTarget) async throws -> AppleArtistPage? {
        var ids: [String] = []
        var localized: [String] = []
        var seen = Set<String>()
        // Include both scripts as search terms when a catalog only indexes one.
        var queries = Array(target.names.prefix(3))
        if let name = queries.first {
            for reverse in [false, true] {
                if let text = name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: reverse),
                   !queries.contains(text) { queries.append(text) }
            }
        }
        for term in queries.prefix(4) {
            try Task.checkCancellation()
            let hits = AppleMusicPage.artistHits(try await searchPage(term))
            for hit in hits where target.matches(hit.name) && seen.insert(hit.id).inserted {
                ids.append(hit.id)
            }
            if let first = hits.first, !seen.contains(first.id),
               Self.crossesScripts(first.name, target: target), !localized.contains(first.id) {
                localized.append(first.id)
            }
            if ids.count >= 5 { break }
        }
        var pages: [AppleArtistPage] = []
        ids.append(contentsOf: localized.filter { !seen.contains($0) }.prefix(2))
        for id in ids.prefix(5) {
            try Task.checkCancellation()
            guard let page = AppleMusicPage.artistProfile(try await artistPage(id), expectedID: id) else { continue }
            pages.append(page)
        }
        return Self.best(pages, target: target)
    }
}
