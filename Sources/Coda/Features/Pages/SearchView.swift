import SwiftUI

@MainActor
final class SearchViewModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case all = "综合"
        case songs = "单曲"
        case artists = "歌手"
        case albums = "专辑"
        case playlists = "歌单"

        var id: String { rawValue }
    }

    static func supports(_ tab: Tab, provider: MusicProvider) -> Bool {
        switch tab {
        case .all: return true
        case .songs: return provider.supports(.searchSongs)
        case .artists: return provider.supports(.searchArtists)
        case .albums: return provider.supports(.searchAlbums)
        case .playlists: return provider.supports(.searchPlaylists)
        }
    }

    private func searchSupported(_ keyword: String, _ type: SearchKind, _ limit: Int, _ offset: Int) async throws -> SearchPage {
        let feature: MusicServiceFeature
        switch type { case .songs: feature = .searchSongs; case .artists: feature = .searchArtists; case .albums: feature = .searchAlbums; case .playlists: feature = .searchPlaylists }
        guard supports(feature) else {
            return .init(songs: nil, albums: nil, artists: nil, playlists: nil, songCount: nil, albumCount: nil, artistCount: nil, playlistCount: nil)
        }
        return try await search(keyword, type, limit, offset)
    }

    private struct CardPage {
        var offset: Int
        var hasMore: Bool
    }

    private struct Snapshot {
        let songs: [Track]
        let artists: [ArtistSummary]
        let albums: [AlbumSummary]
        let playlists: [PlaylistSummary]
        let songOffset: Int
        let hasMoreSongs: Bool
        let cardPages: [Tab: CardPage]
    }
    private var snapshots: [Tab: Snapshot] = [:]
    private var displayedTab: Tab?
    private var generation = UUID()
    @Published var errorMessage: String?
    var query: String
    @Published var tab: Tab = .all {
        didSet {
            guard oldValue != tab else { return }
            prepare(tab)
        }
    }
    @Published var songs: [Track] = []
    @Published var artists: [ArtistSummary] = []
    @Published var albums: [AlbumSummary] = []
    @Published var playlists: [PlaylistSummary] = []
    @Published var isLoading = false
    @Published var loadedTabs: Set<Tab> = []

    typealias Loader = (String, SearchKind, Int, Int) async throws -> SearchPage
    @Published private(set) var isLoadingMoreSongs = false
    @Published private(set) var hasMoreSongs = false
    @Published private(set) var songPageError: String?
    private var songOffset = 0
    private var cardPages: [Tab: CardPage] = [:]
    @Published private var loadingCards: Set<Tab> = []
    @Published private var cardErrors: [Tab: String] = [:]
    private let search: Loader
    private let supports: @MainActor (MusicServiceFeature) -> Bool

    init(query: String, supports: @escaping @MainActor (MusicServiceFeature) -> Bool = { MusicProviderContext.shared.current.supports($0) },
         search: @escaping Loader = { try await MusicLibrary.search($0, type: $1, limit: $2, offset: $3) }) {
        self.query = query
        self.supports = supports
        self.search = search
    }

    func setQuery(_ newQuery: String) {
        guard newQuery != query else { return }
        query = newQuery
        reset()
    }

    /// Forgets every result of the current query.
    func reset() {
        generation = UUID()
        isLoading = false
        errorMessage = nil
        isLoadingMoreSongs = false
        hasMoreSongs = false
        songPageError = nil
        songOffset = 0
        cardPages = [:]
        loadingCards = []
        cardErrors = [:]
        loadedTabs.removeAll()
        displayedTab = nil
        snapshots = [:]
        songs = []
        artists = []
        albums = []
        playlists = []
    }

    /// Restore the requested list in the picker's own update, before the
    /// view's asynchronous task can paint the outgoing category for a frame.
    private func prepare(_ requested: Tab) {
        generation = UUID()
        displayedTab = requested
        isLoading = false
        isLoadingMoreSongs = false
        errorMessage = nil
        songPageError = nil
        loadingCards = []
        cardErrors = [:]
        // The mixed page can seed a first visit to one kind of result.
        // It does not mark the full page as loaded or enable pagination.
        let cached = snapshots[requested]
        let preview = cached ?? snapshots[.all]
        songs = preview?.songs ?? []
        artists = preview?.artists ?? []
        albums = preview?.albums ?? []
        playlists = preview?.playlists ?? []
        songOffset = cached?.songOffset ?? 0
        hasMoreSongs = cached?.hasMoreSongs ?? false
        cardPages = cached?.cardPages ?? [:]
    }

    func load(tab: Tab) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled, !trimmed.isEmpty else { return }
        if displayedTab != tab { prepare(tab) }
        // Reappearing after a push must not reset a running page request.
        guard snapshots[tab] == nil else { return }
        let request = UUID()
        generation = request
        isLoading = true
        errorMessage = nil
        defer { if generation == request { isLoading = false } }
        do {
            switch tab {
            case .all:
                async let songsTask = searchSupported(trimmed, .songs, 28, 0)
                async let artistsTask = searchSupported(trimmed, .artists, 10, 0)
                async let albumsTask = searchSupported(trimmed, .albums, 10, 0)
                async let playlistsTask = searchSupported(trimmed, .playlists, 10, 0)
                let result = try await (songsTask, artistsTask, albumsTask, playlistsTask)
                guard !Task.isCancelled, generation == request, query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                updateSongPage(result.0, limit: 28)
                updateCardPage(.artists, count: result.1.artists?.count ?? 0, total: result.1.artistCount, limit: 10)
                updateCardPage(.albums, count: result.2.albums?.count ?? 0, total: result.2.albumCount, limit: 10)
                updateCardPage(.playlists, count: result.3.playlists?.count ?? 0, total: result.3.playlistCount, limit: 10)
                songs = result.0.songs ?? []; artists = result.1.artists ?? []
                albums = result.2.albums ?? []; playlists = result.3.playlists ?? []
            default:
                let type: SearchKind
                switch tab {
                case .songs: type = .songs
                case .artists: type = .artists
                case .albums: type = .albums
                default: type = .playlists
                }
                let result = try await search(trimmed, type, tab == .songs ? 100 : 50, 0)
                guard !Task.isCancelled, generation == request else { return }
                switch tab {
                case .songs:
                    songs = result.songs ?? []
                    updateSongPage(result, limit: 100)
                case .artists:
                    artists = result.artists ?? []
                    updateCardPage(tab, count: artists.count, total: result.artistCount, limit: 50)
                case .albums:
                    albums = result.albums ?? []
                    updateCardPage(tab, count: albums.count, total: result.albumCount, limit: 50)
                default:
                    playlists = result.playlists ?? []
                    updateCardPage(tab, count: playlists.count, total: result.playlistCount, limit: 50)
                }
            }
            snapshots[tab] = Snapshot(songs: songs, artists: artists, albums: albums, playlists: playlists, songOffset: songOffset, hasMoreSongs: hasMoreSongs, cardPages: cardPages)
            loadedTabs.insert(tab)
        } catch {
            guard !Task.isCancelled, generation == request else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func updateSongPage(_ result: SearchPage, limit: Int) {
        let count = result.songs?.count ?? 0
        songOffset = count
        hasMoreSongs = count == limit && (result.songCount.map { count < $0 } ?? true)
    }

    func loadMoreSongs() async {
        let activeTab = tab
        guard activeTab == .all || activeTab == .songs,
              loadedTabs.contains(activeTab), hasMoreSongs, !isLoading, !isLoadingMoreSongs else { return }
        let request = generation
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let offset = songOffset
        let limit = activeTab == .all ? 28 : 100
        isLoadingMoreSongs = true
        songPageError = nil
        defer { if generation == request { isLoadingMoreSongs = false } }
        do {
            let result = try await search(keyword, .songs, limit, offset)
            guard !Task.isCancelled, generation == request, tab == activeTab else { return }
            let page = result.songs ?? []
            var seen = Set(songs.map(\.id))
            let additions = page.filter { seen.insert($0.id).inserted }
            songs.append(contentsOf: additions)
            songOffset += page.count
            hasMoreSongs = !additions.isEmpty && page.count == limit
                && (result.songCount.map { songOffset < $0 } ?? true)
            snapshots[activeTab] = Snapshot(songs: songs, artists: artists, albums: albums,
                playlists: playlists, songOffset: songOffset, hasMoreSongs: hasMoreSongs, cardPages: cardPages)
        } catch {
            guard !Task.isCancelled, generation == request, tab == activeTab else { return }
            songPageError = error.localizedDescription
        }
    }

    private func updateCardPage(_ kind: Tab, count: Int, total: Int?, limit: Int) {
        cardPages[kind] = CardPage(offset: count,
            hasMore: count == limit && (total.map { count < $0 } ?? true))
    }

    func horizontalLoading(for kind: Tab) -> HorizontalPageLoading {
        .init(hasMore: cardPages[kind]?.hasMore ?? false,
              isLoading: loadingCards.contains(kind), error: cardErrors[kind],
              loadMore: { [weak self] in await self?.loadMoreCards(kind) }, revision: cardPages[kind]?.offset ?? 0)
    }

    func loadMoreCards(_ kind: Tab) async {
        let activeTab = tab
        guard [.artists, .albums, .playlists].contains(kind),
              activeTab == .all || activeTab == kind,
              loadedTabs.contains(activeTab), !isLoading, !loadingCards.contains(kind),
              let page = cardPages[kind], page.hasMore else { return }
        let request = generation
        let limit = activeTab == .all ? 10 : 50
        let type: SearchKind = kind == .artists ? .artists : kind == .albums ? .albums : .playlists
        loadingCards.insert(kind)
        cardErrors[kind] = nil
        defer { if generation == request { loadingCards.remove(kind) } }
        do {
            let result = try await search(query.trimmingCharacters(in: .whitespacesAndNewlines), type, limit, page.offset)
            guard !Task.isCancelled, generation == request, tab == activeTab else { return }
            let count: Int
            let total: Int?
            let added: Int
            switch kind {
            case .artists:
                count = result.artists?.count ?? 0; total = result.artistCount
                added = Self.appendUnique(result.artists ?? [], to: &artists)
            case .albums:
                count = result.albums?.count ?? 0; total = result.albumCount
                added = Self.appendUnique(result.albums ?? [], to: &albums)
            default:
                count = result.playlists?.count ?? 0; total = result.playlistCount
                added = Self.appendUnique(result.playlists ?? [], to: &playlists)
            }
            let offset = page.offset + count
            cardPages[kind] = CardPage(offset: offset,
                hasMore: added > 0 && count == limit && (total.map { offset < $0 } ?? true))
            snapshots[activeTab] = Snapshot(songs: songs, artists: artists, albums: albums,
                playlists: playlists, songOffset: songOffset, hasMoreSongs: hasMoreSongs, cardPages: cardPages)
        } catch {
            guard !Task.isCancelled, generation == request, tab == activeTab else { return }
            cardErrors[kind] = error.localizedDescription
        }
    }

    private static func appendUnique<Item: Identifiable>(_ page: [Item], to items: inout [Item]) -> Int {
        var seen = Set(items.map(\.id))
        let additions = page.filter { seen.insert($0.id).inserted }
        items += additions
        return additions.count
    }

}

/// The models behind the search page: one for the active platform, or one for
/// the merged results and one per platform while aggregating.
@MainActor
final class SearchSession: ObservableObject {
    enum Scope: Hashable {
        case all
        case platform(MusicProvider)

        var title: String {
            switch self {
            case .all: return String(localized: "综合")
            case .platform(let provider): return provider.shortName
            }
        }
    }

    @Published var scope: Scope = .all
    let aggregate = AggregateSearch()
    private let single: SearchViewModel
    private let merged: SearchViewModel
    private var platforms: [MusicProvider: SearchViewModel] = [:]
    @Published private(set) var query: String
    @Published private(set) var inputDeadline: ContinuousClock.Instant? = nil

    init(query: String) {
        self.query = query
        single = SearchViewModel(query: query)
        let aggregate = aggregate
        merged = SearchViewModel(query: query, supports: { feature in
            AggregateMode.shared.searchProviders.contains { $0.supports(feature) }
        }, search: { try await aggregate.search($0, $1, $2, $3) })
    }

    func model(aggregating: Bool) -> SearchViewModel {
        guard aggregating else { return single }
        guard case .platform(let provider) = scope else { return merged }
        if let model = platforms[provider] { return model }
        let model = SearchViewModel(query: query, supports: { provider.supports($0) }, search: { keyword, type, limit, offset in
            try await AggregateSearch.request(provider, keyword, type, limit, offset)
        })
        platforms[provider] = model
        return model
    }

    /// Debounce edits once per query, not once per platform, tab or appearance.
    func setQuery(_ newQuery: String, typing: Bool = false) {
        if newQuery == query {
            if !typing, let deadline = inputDeadline, deadline > ContinuousClock().now {
                inputDeadline = nil
            }
            return
        }
        inputDeadline = typing && !newQuery.isEmpty ? ContinuousClock().now.advanced(by: .milliseconds(260)) : nil
        for model in [single, merged] + platforms.values { model.setQuery(newQuery) }
        query = newQuery
    }

    /// The platform order changed: every merged result may be out of date.
    func platformsChanged(to providers: [MusicProvider]) {
        if case .platform(let provider) = scope, !providers.contains(provider) { scope = .all }
        platforms = platforms.filter { providers.contains($0.key) }
        retryMerged()
    }

    func retryMerged() {
        aggregate.reset()
        merged.reset()
    }
}

/// Sidebar searches and pushed queries retain the combined browsing page.
struct SearchView: View {
    @State private var text: String
    @Binding private var focusRequested: Bool

    init(query: String, focusRequested: Binding<Bool> = .constant(false)) {
        _text = State(initialValue: query)
        _focusRequested = focusRequested
    }

    var body: some View {
        SearchPageContent(text: $text, placement: .combined, focusRequested: $focusRequested)
    }
}

/// The phone tab and in-page fields share one query, one search session and the same results.
struct SearchPageContent: View {
    enum Placement { case combined, phoneInline, phoneDock }
    private let placement: Placement
    private let inputActive: Bool
    private let endDockEditing: () -> Void
    private var phoneLayout = PhonePageLayout()
    @StateObject private var session: SearchSession
    @ObservedObject private var mode = AggregateMode.shared
    @EnvironmentObject private var account: AccountStore
    @Binding private var searchText: String
    @State private var searchKeywords: [String] = []
    @State private var displayedKeywordKey: String?
    @FocusState private var searchFocused: Bool
    @Binding private var focusRequested: Bool
    #if os(iOS)
    @Environment(\.iPadChrome) private var iPadChrome
    #endif

    init(text: Binding<String>, placement: Placement, focusRequested: Binding<Bool> = .constant(false),
         inputActive: Bool = true, endDockEditing: @escaping () -> Void = {}) {
        self.placement = placement
        self.inputActive = inputActive
        self.endDockEditing = endDockEditing
        _focusRequested = focusRequested
        _searchText = text
        _session = StateObject(wrappedValue: SearchSession(query: text.wrappedValue))
    }

    private var pageTitle: String {
        guard placement == .combined else { return String(localized: "搜索") }
        return searchText.isEmpty ? String(localized: "探索") : String(localized: "搜索：\(searchText)")
    }

    var body: some View {
        searchPage
        .onSubmit(of: .search) {
            session.setQuery(searchText)
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad, iPadChrome == .legacy {
                searchFocused = false
            }
            #endif
        }
        .onChange(of: searchText) { newValue in
            session.setQuery(newValue, typing: true)
        }
        .appTabRootNavigationTitle(pageTitle)
        .onChange(of: mode.searchProviders) { session.platformsChanged(to: $0) }
        .task(id: "\(MusicProviderContext.shared.current.rawValue):keywords:\(searchText)") {
            let provider = MusicProviderContext.shared.current
            let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(provider.rawValue):\(keyword)"
            // Returning from another tab refreshes in place. Clearing these
            // chips first used to flash an empty row during the search morph.
            guard provider.supports(.searchSuggestions) else {
                displayedKeywordKey = nil
                searchKeywords = []
                return
            }
            if displayedKeywordKey != key { searchKeywords = [] }
            do {
                try await Task.sleep(for: .milliseconds(250))
                let items = try await SearchKeywords.load(provider: provider, keyword: keyword)
                guard !Task.isCancelled, provider == MusicProviderContext.shared.current,
                      keyword == searchText.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                displayedKeywordKey = key
                searchKeywords = Array(items.filter { $0 != keyword }.prefix(8))
            } catch { }
        }
    }

    @ViewBuilder
    private var searchPage: some View {
        if phoneLayout.isEnabled {
            searchContent
        } else {
            #if os(iOS)
            searchContent
            #else
            VStack(spacing: 0) {
                inlineSearchField
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .pageHeaderTopPadding(8)
                    .padding(.bottom, Theme.Spacing.component)
                searchContent
            }
            #endif
        }
    }

    private var inlineSearchField: some View {
        HStack(spacing: Theme.Spacing.small) {
            if placement == .phoneInline {
                searchFieldContents
                    .compatGlass(in: Capsule())
                    .contentShape(Capsule())
                if searchFocused {
                    Button { searchFocused = false } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .frame(width: 46, height: 46)
                            .compatGlass(interactive: true, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起键盘")
                }
            } else {
                searchFieldContents
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(placement == .phoneInline ? "phoneSearchBar" : "iPadSearchBar")
        .disabled(!inputActive)
        .task(id: focusRequested && inputActive) {
            guard focusRequested, inputActive else { return }
            // Consume each request once. Returning from a chart or a result
            // should not summon the keyboard again.
            await Task.yield()
            guard !Task.isCancelled, focusRequested, inputActive else { return }
            focusRequested = false
            #if os(macOS)
            searchFocused = true
            #else
            if placement == .phoneInline { searchFocused = true }
            #endif
        }
        .onChange(of: inputActive) { active in
            if !active { searchFocused = false }
        }
        .onDisappear { searchFocused = false }
    }

    private var searchFieldContents: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索歌曲、歌手、专辑、歌单", text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                #if os(iOS)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit { searchFocused = false }
                .accessibilityLabel("搜索歌曲、歌手、专辑、歌单")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, Theme.Spacing.component)
        .padding(.trailing, searchText.isEmpty ? 16 : 4)
        .frame(minHeight: 48)
    }

    @ViewBuilder
    private var searchContent: some View {
        mixedResults
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
    }

    private var mixedResults: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                #if os(iOS)
                AppTabRootTitleHeader(pageGapBelow: Theme.Spacing.section + (placement == .phoneDock ? 0 : 8))
                if placement != .phoneDock && (UIDevice.current.userInterfaceIdiom == .pad || phoneLayout.isEnabled) {
                    inlineSearchField
                        .padding(.horizontal, phoneLayout.contentInset)
                        .pageHeaderTopPadding(8)
                        .aboveHorizontalScroller()
                }
                #else
                if phoneLayout.isEnabled {
                    inlineSearchField
                        .padding(.horizontal, phoneLayout.contentInset)
                        .pageHeaderTopPadding(8)
                        .aboveHorizontalScroller()
                }
                #endif
                if MusicProviderContext.shared.current.supports(.searchSuggestions) {
                    keywordChips
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("searchKeywordChips")
                        .accessibilityLabel(searchText.isEmpty ? "热搜" : "搜索建议")
                        .accessibilityHidden(searchKeywords.isEmpty)
                }
                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let aggregating = !mode.searchProviders.isEmpty
                    let model = session.model(aggregating: aggregating)
                    Group {
                        if aggregating { scopePicker } else { SearchTabPicker(model: model) }
                    }
                    .aboveHorizontalScroller()
                    ZStack(alignment: .topLeading) {
                        SearchResultsView(model: model, query: session.query,
                                          merged: aggregating && session.scope == .all ? session : nil,
                                          providers: mode.searchProviders,
                                          source: resultsSource(aggregating: aggregating),
                                          inputDeadline: session.inputDeadline)
                            .id(ObjectIdentifier(model))
                            .transition(.opacity)
                    }
                    .contentCrossfade(on: session.scope)
                } else {
                    ExploreShelves(placement == .combined ? .all : .charts)
                }
                PlayerClearanceSpacer()
            }
            .appTabRootTitleLift()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Shared scrolling gives the row room for a finger's contact radius on
    /// iPadOS 16; the minimum width and spacing keep one finger contact from
    /// also covering the neighbouring chip, which iOS 16 resolves as no tap.
    /// The row always keeps one chip's height, so loading or clearing the
    /// keywords never shifts the content below it.
    private var keywordChips: some View {
        ZStack(alignment: .leading) {
            // An invisible chip sizes the row while no keywords are shown.
            Button("热搜") {}.buttonStyle(.bordered).hidden()
            ScenePreservingScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(searchKeywords, id: \.self) { keyword in
                        Button { applyKeyword(keyword) } label: {
                            Text(keyword).frame(minWidth: 52)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentCrossfade(on: searchKeywords)
    }

    private func resultsSource(aggregating: Bool) -> SearchKindRoute.Source {
        guard aggregating else { return .current }
        if case .platform(let provider) = session.scope { return .platform(provider) }
        return .merged
    }

    /// End text input before replacing the query: an active iPad input
    /// session can otherwise keep its own text and swallow the chip tap.
    private func applyKeyword(_ keyword: String) {
        searchFocused = false
        endDockEditing()
        searchText = keyword
        session.setQuery(keyword)
    }

    private var scopePicker: some View {
        Picker("", selection: $session.scope) {
            Text("综合").tag(SearchSession.Scope.all)
            ForEach(mode.searchProviders) { provider in
                Text(provider.shortName).tag(SearchSession.Scope.platform(provider))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, Theme.Layout.contentInset)
        .accessibilityIdentifier("searchScopePicker")
    }
}

private struct SearchTabPicker: View {
    @ObservedObject var model: SearchViewModel

    var body: some View {
        Picker("", selection: $model.tab) {
            ForEach(SearchViewModel.Tab.allCases.filter { SearchViewModel.supports($0, provider: MusicProviderContext.shared.current) }) { tab in
                Text(LocalizedStringKey(tab.rawValue)).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, Theme.Layout.contentInset)
    }
}

/// One kind of search result in full, pushed from a section title of the
/// mixed results so the back button returns to them.
struct SearchKindRoute: Hashable {
    enum Source: Hashable {
        /// The active platform outside aggregate mode.
        case current
        /// Every searched platform merged.
        case merged
        case platform(MusicProvider)
    }

    let query: String
    let kind: SearchViewModel.Tab
    let source: Source
}

struct SearchKindView: View {
    let route: SearchKindRoute
    @StateObject private var session: SearchSession
    @ObservedObject private var mode = AggregateMode.shared

    init(route: SearchKindRoute) {
        self.route = route
        _session = StateObject(wrappedValue: Self.makeSession(route))
    }

    private static func makeSession(_ route: SearchKindRoute) -> SearchSession {
        let session = SearchSession(query: route.query)
        if case .platform(let provider) = route.source { session.scope = .platform(provider) }
        session.model(aggregating: route.source != .current).tab = route.kind
        return session
    }

    var body: some View {
        ScenePreservingScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SearchResultsView(model: session.model(aggregating: route.source != .current),
                                  query: route.query,
                                  merged: route.source == .merged ? session : nil,
                                  providers: mode.searchProviders,
                                  source: route.source)
                PlayerClearanceSpacer()
            }
            .padding(.top, Theme.Layout.contentInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(LocalizedStringKey(route.kind.rawValue))
    }
}

/// One scope's results: every kind side by side, or one kind in full.
private struct SearchResultsView: View {
    @ObservedObject var model: SearchViewModel
    let query: String
    /// Set for the merged results of every platform.
    let merged: SearchSession?
    let providers: [MusicProvider]
    /// Where a section title's full list loads its results from.
    let source: SearchKindRoute.Source
    let inputDeadline: ContinuousClock.Instant?
    private var phoneLayout = PhonePageLayout()
    @ObservedObject private var aggregate: AggregateSearch
    @Environment(\.openDestination) private var openDestination

    init(model: SearchViewModel, query: String, merged: SearchSession?, providers: [MusicProvider],
         source: SearchKindRoute.Source, inputDeadline: ContinuousClock.Instant? = nil) {
        self.inputDeadline = inputDeadline
        self.model = model
        self.query = query
        self.merged = merged
        self.providers = providers
        self.source = source
        _aggregate = ObservedObject(wrappedValue: merged?.aggregate ?? Self.unused)
    }

    private static let unused = AggregateSearch()

    private struct LoadKey: Equatable {
        let deadline: ContinuousClock.Instant?
        let tab: SearchViewModel.Tab
        let query: String
        let providers: [MusicProvider]
    }

    /// Nothing is known yet: typing and the request itself both show the skeleton.
    private var isPending: Bool {
        currentEmpty && model.errorMessage == nil && (model.isLoading || !model.loadedTabs.contains(model.tab))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: model.tab == .all ? HomeLayout.sectionSpacing : 0) {
            if merged != nil, !aggregate.failedProviders.isEmpty, model.errorMessage == nil { failureNotice }
            if let error = model.errorMessage {
                ErrorStateView(message: error) { Task { await model.load(tab: model.tab) } }
                    .frame(minHeight: 300)
            } else if isPending {
                if model.tab == .all || model.tab == .songs {
                    VStack(alignment: .leading, spacing: HomeLayout.songHeaderSpacing) {
                        if model.tab == .all { songsHeader }
                        MusicLibraryLoadingView(rowsPerColumn: model.tab == .all ? SearchLayout.songRows : 7,
                                                scrollsHorizontally: model.tab == .all, showsHorizontalPanel: false)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
            } else {
                tabContent
            }
        }
        .environment(\.denseTrackRows, model.tab == .all)
        .environment(\.trackVersions, merged == nil ? [:] : aggregate.versions.songs)
        .environment(\.showsTrackPlatformMarks, false)
        .contentCrossfade(on: model.tab)
        .loadingCrossfade(isPending)
        .task(id: LoadKey(deadline: inputDeadline, tab: model.tab, query: query,
                          providers: merged == nil ? [] : providers)) { [tab = model.tab] in
            if let deadline = inputDeadline, deadline > ContinuousClock().now, !model.loadedTabs.contains(tab) {
                do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            }
            guard !Task.isCancelled, model.query == query, model.tab == tab else { return }
            await model.load(tab: tab)
        }
    }

    private var failureNotice: some View {
        let names = providers.filter(aggregate.failedProviders.contains).map(\.shortName).joined(separator: "、")
        return HStack(spacing: Theme.Spacing.control) {
            Text("\(names)搜索失败").foregroundStyle(.secondary)
            Button("重试") {
                merged?.retryMerged()
                Task { await model.load(tab: model.tab) }
            }
        }
        .font(Theme.Typography.secondary)
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private var songsHeader: some View {
        SectionHeader(title: "单曲") { showAll(.songs) }
            .frame(minHeight: HomeLayout.songHeaderHeight)
            .padding(.horizontal, Theme.Layout.contentInset)
    }

    /// A section title opens that kind's full list as its own page.
    private func showAll(_ kind: SearchViewModel.Tab) {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        openDestination(.searchKind(SearchKindRoute(query: keyword, kind: kind, source: source)))
    }

    private var currentEmpty: Bool {
        switch model.tab {
        case .all: return model.songs.isEmpty && model.artists.isEmpty && model.albums.isEmpty && model.playlists.isEmpty
        case .songs: return model.songs.isEmpty
        case .artists: return model.artists.isEmpty
        case .albums: return model.albums.isEmpty
        case .playlists: return model.playlists.isEmpty
        }
    }

    @ViewBuilder
    private func songResults(_ tracks: [Track]) -> some View {
        MusicTrackPanel(tracks: tracks, onLastTrackAppear: requestMoreSongs)
    }

    private func requestMoreSongs() {
        guard model.songPageError == nil else { return }
        Task { await model.loadMoreSongs() }
    }

    @ViewBuilder
    private var songPageFooter: some View {
        if model.isLoadingMoreSongs, model.tab == .songs {
            MusicLibraryLoadingView(rowsPerColumn: 2)
        } else if model.songPageError != nil {
            Button("加载更多失败，点击重试") {
                Task { await model.loadMoreSongs() }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch model.tab {
        case .all:
            if !model.songs.isEmpty {
                VStack(alignment: .leading, spacing: HomeLayout.songHeaderSpacing) {
                    songsHeader
                    MusicTrackPanel(tracks: model.songs, scrollsHorizontally: true,
                                    horizontalRowLimit: SearchLayout.songRows,
                                    showsHorizontalPanel: false,
                                    horizontalLoading: .init(hasMore: model.hasMoreSongs,
                                        isLoading: model.isLoadingMoreSongs, error: model.songPageError,
                                        loadMore: { await model.loadMoreSongs() }),
                                    showsRowSeparators: false)
                }
            }
            if !model.artists.isEmpty {
                Shelf(title: "歌手", seeAll: { showAll(.artists) },
                      itemCount: model.artists.count, resetKey: model.artists.first?.id,
                      loading: model.horizontalLoading(for: .artists), cornerRadius: Theme.Radius.artist, cardWidth: SearchLayout.artistSize) { visibleCount in
                    artistCards(model.artists.prefix(visibleCount))
                }
            }
            if !model.albums.isEmpty {
                Shelf(title: "专辑", seeAll: { showAll(.albums) },
                      itemCount: model.albums.count, resetKey: model.albums.first?.id,
                      loading: model.horizontalLoading(for: .albums)) { visibleCount in
                    albumCards(model.albums.prefix(visibleCount))
                }
            }
            if !model.playlists.isEmpty {
                Shelf(title: "歌单", seeAll: { showAll(.playlists) },
                      itemCount: model.playlists.count, resetKey: model.playlists.first?.id,
                      loading: model.horizontalLoading(for: .playlists)) { visibleCount in
                    playlistCards(model.playlists.prefix(visibleCount))
                }
            }
            if currentEmpty, !model.isLoading {
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            }
        case .songs:
            songResults(model.songs)
            songPageFooter
        case .artists:
            CardGrid(minWidth: 140, fixedColumnWidth: false) {
                artistCards(model.artists)
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        case .albums:
            CardGrid {
                albumCards(model.albums)
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        case .playlists:
            CardGrid {
                playlistCards(model.playlists)
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private func artistCards(_ items: some Collection<ArtistSummary>) -> some View {
        ForEach(Array(items)) { artist in
            // Use the shared route so pushed pages receive iPad clearance,
            // the back row, and navigation-path lifecycle handling.
            NavigationLink(value: Destination.artist(artist.id)) {
                VStack(spacing: Theme.Spacing.small) {
                    CachedAsyncImage(url: artist.picUrl?.resizedImageURL(256))
                        .frame(width: SearchLayout.artistSize, height: SearchLayout.artistSize)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.artist, style: .continuous))
                    Text(artist.name)
                        .font(Theme.Typography.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(width: SearchLayout.artistSize)
            }
            .buttonStyle(.cardPress)
            .contextMenu { versionMenu(aggregate.versions.artists[artist.id]) { .artist($0.id) } }
        }
    }

    private func albumCards(_ items: some Collection<AlbumSummary>) -> some View {
        ForEach(Array(items)) { album in
            NavigationLink(value: Destination.album(album.id)) {
                CoverCardBody(
                    coverURL: album.picUrl?.resizedImageURL(384),
                    title: album.name,
                    subtitle: album.artistName
                )
            }
            .buttonStyle(.cardPress)
            .contextMenu { versionMenu(aggregate.versions.albums[album.id]) { .album($0.id) } }
        }
    }

    private func playlistCards(_ items: some Collection<PlaylistSummary>) -> some View {
        ForEach(Array(items)) { playlist in
            NavigationLink(value: Destination.playlist(playlist.id)) {
                PlaylistCoverCard(playlist: playlist, badge: merged == nil ? nil : PlatformCatalogStore.shared.provider(ofID: playlist.id))
            }
            .buttonStyle(.cardPress)
        }
    }

    @ViewBuilder
    private func versionMenu<Item>(_ hits: [AggregateSearch.Hit<Item>]?,
                                   destination: @escaping (Item) -> Destination) -> some View {
        if merged != nil, let hits, hits.count > 1 {
            ForEach(hits, id: \.provider) { hit in
                Button("在\(hit.provider.name)中查看") { openDestination(destination(hit.item)) }
            }
        }
    }
}

private enum SearchLayout {
    static let songRows = 5
    static let artistSize: CGFloat = 128
}
