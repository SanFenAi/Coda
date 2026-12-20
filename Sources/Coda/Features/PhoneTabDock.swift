import SwiftUI

/// Keep the actual tab that opened search, including when the phone rotates
/// or a shortcut picks a tab. Visiting search twice must never make it its
/// own return destination. Navigation paths live with the individual tabs.
struct PhoneTabSelection {
    private(set) var returnTab: IOSTab = .home

    var current: IOSTab = .home {
        didSet {
            if current != .search { returnTab = current }
        }
    }

    func showsDockField(atRoot: Bool, landscape: Bool) -> Bool {
        !landscape && current.ownsSearchField(atRoot: atRoot)
    }
}

/// The circles stay on the center line as the glass shrinks away from
/// both screen corners. An editing control yields space to small keyboards.
struct PhoneDockLayout {
    static let barHeight: CGFloat = 62
    static let fieldHeight: CGFloat = 48

    // The search field changes size inside a fixed-height dock. The player
    // stays put while paused and only yields its space during text entry.
    static func showsPlayer(hasTrack: Bool, editing: Bool) -> Bool {
        hasTrack && !editing
    }

    static func stackHeight(hasTrack: Bool, editing: Bool) -> CGFloat {
        guard showsPlayer(hasTrack: hasTrack, editing: editing) else { return barHeight }
        return barHeight + Theme.Layout.FloatingChrome.miniPlayerHeight + Theme.Layout.FloatingChrome.barSpacing
    }

    static func scrollClearance(hasTrack: Bool, editing: Bool, landscape: Bool, bottomMargin: CGFloat,
                                systemInsets: Bool = false) -> CGFloat {
        // UIKit already insets scroll content for both the tabs and accessory.
        // Landscape also has its own content margin.
        guard !systemInsets, !landscape else { return Theme.Layout.scrollBreathingMargin }
        return stackHeight(hasTrack: hasTrack, editing: editing) + bottomMargin + Theme.Layout.FloatingChrome.extraPadding
    }

    static var bottomMargin: CGFloat {
        #if os(iOS)
        if #available(iOS 26.0, *) { return 0 }
        #endif
        return Theme.Layout.FloatingChrome.bottomMargin
    }

    let gap: CGFloat
    let margin: CGFloat
    let leadingWidth: CGFloat
    let trailingWidth: CGFloat
    let height: CGFloat
    let showsDismiss: Bool

    init(width: CGFloat, expanded: Bool, editing: Bool) {
        height = expanded ? Self.fieldHeight : Self.barHeight
        showsDismiss = expanded && editing
        let edge = min(20, max(12, (width / 22).rounded()))
        let tight = showsDismiss && width < 350
        gap = expanded && !tight ? 12 : 8
        margin = edge + (expanded ? (tight ? 4 : 8) : 0)
        let usable = max(0, width - 2 * margin - gap - (showsDismiss ? height + gap : 0))
        leadingWidth = expanded ? min(usable, height) : max(0, usable - height)
        trailingWidth = max(0, usable - leadingWidth)
    }
}

#if os(iOS)
private struct PhoneDockEditingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var phoneDockEditing: Bool {
        get { self[PhoneDockEditingKey.self] }
        set { self[PhoneDockEditingKey.self] = newValue }
    }
}

/// Custom navigation for phones running iOS 16–25.
/// One glass surface contracts from the primary tabs to their return icon.
/// The other grows from a magnifier into the only portrait text field.
struct PhoneTabDock: View {
    @Binding var selection: IOSTab
    let returnTab: IOSTab
    let expanded: Bool
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    let transitionNamespace: Namespace.ID
    let onReselect: (IOSTab) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var chrome = PlayerChromeState.shared
    @Namespace private var glass
    @Namespace private var symbols

    private var editing: Bool { expanded && focus.wrappedValue }
    private var morph: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85)
    }

    var body: some View {
        VStack(spacing: Theme.Layout.FloatingChrome.barSpacing) {
            if PhoneDockLayout.showsPlayer(hasTrack: chrome.hasCurrentTrack, editing: editing) {
                // Outside the glass group so the player keeps its own zoom source.
                IOSMiniPlayerBar(presentation: .legacyOverlay, transitionNamespace: transitionNamespace)
                    .frame(height: Theme.Layout.FloatingChrome.miniPlayerHeight)
                    .padding(.horizontal, Theme.Layout.FloatingChrome.horizontalMargin)
                    .transition(.opacity)
            }
            GeometryReader { proxy in
                let layout = PhoneDockLayout(width: proxy.size.width, expanded: expanded, editing: editing)
                CompatGlassGroup(spacing: 4) {
                    HStack(spacing: layout.gap) {
                        leadingControl(layout)
                        trailingControl(layout)
                        if layout.showsDismiss {
                            dismissKeyboard
                                .transition(.opacity)
                        }
                    }
                    .frame(height: PhoneDockLayout.barHeight)
                    .padding(.horizontal, layout.margin)
                }
                .animation(morph, value: expanded)
                .animation(morph, value: editing)
            }
            .frame(height: PhoneDockLayout.barHeight)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: editing)
        .onChange(of: expanded) { if !$0 { focus.wrappedValue = false } }
        .onDisappear { focus.wrappedValue = false }
    }

    private func leadingControl(_ layout: PhoneDockLayout) -> some View {
        ZStack {
            if expanded {
                Button {
                    focus.wrappedValue = false
                    selection = returnTab
                } label: {
                    TabBarItemLabel(title: nil, icon: LandscapeShortcut.tab(returnTab).icon, isSelected: false)
                        .frame(width: PhoneDockLayout.fieldHeight, height: PhoneDockLayout.fieldHeight)
                        .fixedSize()
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("返回\(LandscapeShortcut.tab(returnTab).title)"))
                .accessibilityIdentifier("phoneSearchReturnButton")
                .transition(.opacity)
            } else {
                GlassTabBar(items: IOSTab.barItems, selection: $selection,
                            onReselect: onReselect, insidePhoneDock: true)
                    .frame(width: layout.leadingWidth)
                    .transition(.opacity)
            }
        }
        .frame(width: layout.leadingWidth, height: layout.height)
        .clipShape(Capsule())
        .compatGlass(interactive: !expanded, in: Capsule())
        .compatGlassEffectID("tabs", in: glass)
        .contentShape(Capsule())
    }

    private func trailingControl(_ layout: PhoneDockLayout) -> some View {
        ZStack {
            if expanded {
                searchField(width: layout.trailingWidth)
                    .transition(.opacity)
            } else {
                Button {
                    if selection == .search { onReselect(.search) }
                    else { selection = .search }
                } label: {
                    magnifier(compact: false)
                        .frame(width: layout.height, height: layout.height)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")
                .accessibilityIdentifier("phoneSearchButton")
                .accessibilityAddTraits(selection == .search ? .isSelected : [])
                .transition(.opacity)
            }
        }
        .frame(width: layout.trailingWidth, height: layout.height)
        .clipShape(Capsule())
        .blocksTouchPassThrough(in: Capsule())
        .compatGlass(interactive: !expanded, in: Capsule())
        .compatGlassEffectID("search", in: glass)
        .contentShape(Capsule())
    }

    private func magnifier(compact: Bool) -> some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: compact ? 17 : 23, weight: .semibold))
            .foregroundStyle(compact ? Color.secondary : (selection == .search ? Theme.settingsAccent : Color.primary))
            .matchedGeometryEffect(id: "magnifier", in: symbols, properties: .position)
            .accessibilityHidden(true)
    }

    private func searchField(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            magnifier(compact: true)
                .allowsHitTesting(false)
            TextField(width < 255 ? "搜索音乐" : "歌曲、歌手、专辑、歌单", text: $query)
                .font(.body)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .tint(Theme.settingsAccent)
                .focused(focus)
                .onSubmit { focus.wrappedValue = false }
                .accessibilityLabel("搜索歌曲、歌手、专辑、歌单")
                .accessibilityIdentifier("phoneSearchBar")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(width: width, height: PhoneDockLayout.fieldHeight)
        .background {
            // Make the whole capsule tappable without stealing the cursor or clear button.
            Color.clear.contentShape(Capsule()).onTapGesture { focus.wrappedValue = true }
        }
    }

    private var dismissKeyboard: some View {
        Button { focus.wrappedValue = false } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .frame(width: PhoneDockLayout.fieldHeight, height: PhoneDockLayout.fieldHeight)
                .compatGlass(interactive: true, in: Circle())
                .compatGlassEffectID("dismiss", in: glass)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起键盘")
        .accessibilityIdentifier("phoneSearchEndEditing")
    }
}
#endif
