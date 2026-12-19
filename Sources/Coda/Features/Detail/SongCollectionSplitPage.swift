import SwiftUI

/// Measured geometry passed to a collection header when it occupies the fixed
/// left column of `SongCollectionSplitPage` on wide windows (Mac & iPad).
struct DetailSidebarLayout: Equatable {
    let width: CGFloat
    let availableHeight: CGFloat
}

private struct DetailSidebarLayoutKey: EnvironmentKey {
    static let defaultValue: DetailSidebarLayout? = nil
}

extension EnvironmentValues {
    var detailSidebarLayout: DetailSidebarLayout? {
        get { self[DetailSidebarLayoutKey.self] }
        set { self[DetailSidebarLayoutKey.self] = newValue }
    }
}

/// Shared two-column default layout for playlist, album, and library song pages.
///
/// - On wide windows (Mac & iPad, `!phoneLayout.isEnabled`): fixed left info
///   column (search bar at top, artwork/metadata/actions centered vertically)
///   beside an independently scrolling song list on the right whose column count
///   adapts automatically to the right pane's own width.
/// - On compact windows & iPhone (`phoneLayout.isEnabled`): preserves the
///   single vertical scroll layout with the hero above the tracks.
struct SongCollectionSplitPage<Sidebar: View, Content: View>: View {
    var phoneLayout = PhonePageLayout()
    private let immersive: Bool
    private let callerFile: StaticString
    private let callerLine: UInt
    @ViewBuilder var sidebar: () -> Sidebar
    @ViewBuilder var content: () -> Content

    init(immersive: Bool = false, file: StaticString = #fileID, line: UInt = #line,
         @ViewBuilder sidebar: @escaping () -> Sidebar,
         @ViewBuilder content: @escaping () -> Content) {
        self.immersive = immersive
        self.callerFile = file
        self.callerLine = line
        self.sidebar = sidebar
        self.content = content
    }

    /// Sidebar width scales gently with the window while staying wide enough for
    /// the three-button action bar (min ~252pt inner) and leaving room on the
    /// right for single- or two-column song rows.
    static func sidebarWidth(for totalWidth: CGFloat) -> CGFloat {
        guard totalWidth.isFinite, totalWidth > 0 else { return 340 }
        let proportional = (totalWidth * 0.32).rounded()
        let preferred = min(384, max(312, proportional))
        // Keep the right list usable even during narrow resize transition frames.
        return min(preferred, max(280, (totalWidth * 0.45).rounded()))
    }

    var body: some View {
        #if os(iOS)
        if immersive {
            GeometryReader { viewport in
                let portrait = viewport.size.height > viewport.size.width
                layout(portrait: portrait)
                    .environment(\.immersiveCollection, portrait)
                    .ignoresSafeArea(.container, edges: portrait ? .top : [])
                    .toolbarBackground(portrait ? .hidden : .automatic, for: .navigationBar)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            layout(portrait: false)
        }
        #else
        layout(portrait: false)
        #endif
    }

    @ViewBuilder
    private func layout(portrait: Bool) -> some View {
        if portrait || phoneLayout.isEnabled {
            ScenePreservingScrollView(file: callerFile, line: callerLine) {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    sidebar()
                    content()
                    PlayerClearanceSpacer()
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        } else {
            GeometryReader { geometry in
                let leftWidth = Self.sidebarWidth(for: geometry.size.width)
                let rightWidth = max(1, geometry.size.width - leftWidth)
                #if os(macOS)
                let bottomClearance = LandscapeChromeBar.clearance
                #else
                // iPad wide windows already reserve bottom bar clearance via
                // IPadPlayerContentInset.
                let bottomClearance: CGFloat = 0
                #endif
                let sidebarHeight = max(200, geometry.size.height - bottomClearance)

                HStack(alignment: .top, spacing: 0) {
                    sidebar()
                        .environment(\.detailSidebarLayout,
                                     DetailSidebarLayout(width: leftWidth, availableHeight: sidebarHeight))
                        .frame(width: leftWidth, height: sidebarHeight, alignment: .top)
                        .padding(.bottom, bottomClearance)

                    ScenePreservingScrollView(file: callerFile, line: callerLine) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                            content()
                            PlayerClearanceSpacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    #if os(iOS)
                    .scrollDismissesKeyboard(.interactively)
                    #endif
                    .environment(\.musicLibraryContentWidth, rightWidth)
                    .frame(width: rightWidth, height: geometry.size.height, alignment: .top)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
    }
}
