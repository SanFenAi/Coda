import Observation
import QuartzCore
import SwiftUI

/// Store opaque sRGB, independent of the current light/dark appearance.
/// Absence means the original palette. Black is a valid custom choice.
struct ThemeAccent: Equatable, Sendable {
    private static let key = "settings.customAccentRGB"
    let rgb: Int

    init?(rgb: Int) {
        guard (0...0xFFFFFF).contains(rgb) else { return nil }
        self.rgb = rgb
    }

    init?(color: Color) {
        #if os(iOS)
        let source = UIColor(color).cgColor
        #else
        guard let source = NSColor(color).usingColorSpace(.sRGB)?.cgColor else { return nil }
        #endif
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let values = source.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              values.count >= 3 else { return nil }
        func byte(_ component: CGFloat) -> Int {
            Int((min(1, max(0, component)) * 255).rounded())
        }
        self.init(rgb: (byte(values[0]) << 16) | (byte(values[1]) << 8) | byte(values[2]))
    }

    static func load(from defaults: UserDefaults = .standard) -> ThemeAccent? {
        guard let rgb = defaults.object(forKey: key) as? Int else { return nil }
        return ThemeAccent(rgb: rgb)
    }

    static func save(_ value: ThemeAccent?, to defaults: UserDefaults = .standard) {
        if let value { defaults.set(value.rgb, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    var components: SIMD3<Double> {
        SIMD3(Double(rgb >> 16), Double((rgb >> 8) & 255), Double(rgb & 255)) / 255
    }

    var color: Color {
        let c = components
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    // Keep a nearly white selection visible on white, and vice versa.
    // The picker and stored value always retain the user's exact color.
    func components(dark: Bool) -> SIMD3<Double> {
        let c = components
        let squared = c * c
        let brightness = sqrt(squared.x * 0.2126 + squared.y * 0.7152 + squared.z * 0.0722)
        if dark && brightness < 0.40 {
            let lift = (0.40 - brightness) / (1 - brightness)
            return c + (SIMD3<Double>(repeating: 1) - c) * lift
        }
        if !dark && brightness > 0.58 { return c * (0.58 / brightness) }
        return c
    }

    var tint: Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let c = components(dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = components(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        })
        #endif
    }
}

/// SwiftUI tracks reads in already-mounted rows, including inactive tabs.
/// Older iOS releases receive changes through SettingsManager and .tint.
@available(iOS 17.0, *)
@Observable private final class LiveAccent {
    static let shared = LiveAccent()
    // Reuse one dynamic platform color so tint identity stays stable
    // across navigation changes and player progress updates.
    struct Palette {
        let choice: ThemeAccent?
        let tint: Color?

        init(_ value: ThemeAccent?) {
            choice = value
            tint = value?.tint
        }
    }
    var palette = Palette(ThemeAccent.load())
}

// Propagate navigation tint through the environment, including cached tab
// roots and toolbar labels that do not observe SettingsManager themselves.
private enum NavigationAccentKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    var codaNavigationAccent: Color {
        get { self[NavigationAccentKey.self] ?? Theme.settingsAccent }
        set { self[NavigationAccentKey.self] = newValue }
    }
}

/// Design tokens: color, radius, spacing, layout metrics.
enum Theme {
    static var customAccent: ThemeAccent? {
        get {
            if #available(iOS 17.0, *) { return LiveAccent.shared.palette.choice }
            return ThemeAccent.load()
        }
        set {
            ThemeAccent.save(newValue)
            if #available(iOS 17.0, *) { LiveAccent.shared.palette = .init(newValue) }
        }
    }

    static var customTint: Color? {
        if #available(iOS 17.0, *) { return LiveAccent.shared.palette.tint }
        return customAccent?.tint
    }
    static let defaultAccent = Color(red: 0.925, green: 0.286, blue: 0.286)
    static var accent: Color { customTint ?? defaultAccent }
    static var libraryAccent: Color { customTint ?? Color.accentColor }
    static var settingsAccent: Color {
        #if os(iOS)
        customTint ?? Color(uiColor: .systemBlue)
        #else
        accent
        #endif
    }

    static var accentDeep: Color {
        guard let value = customAccent else { return Color(red: 0.788, green: 0.161, blue: 0.161) }
        let c = value.components(dark: false) * 0.79
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    /// Shared translucent surface for the iPad navigation and playback bars.
    static let barMaterial: Material = .regular

    enum LikedMusic {
        static func background(_ scheme: ColorScheme) -> Color {
            #if os(iOS)
            return Color(uiColor: .systemBackground)
            #else
            return groupedBackground(scheme)
            #endif
        }
        static func groupedBackground(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(white: 0.063) : Color(red: 0.95, green: 0.95, blue: 0.965)
        }
        static func surface(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.106, green: 0.106, blue: 0.118) : .white
        }
        static func selection(_ scheme: ColorScheme) -> Color {
            if let tint = Theme.customTint { return tint.opacity(0.13) }
            return scheme == .dark ? Color(red: 0.18, green: 0.12, blue: 0.12) : Color(red: 0.99, green: 0.94, blue: 0.94)
        }
        static func accent(_ scheme: ColorScheme) -> Color {
            if let tint = Theme.customTint { return tint }
            return scheme == .dark ? Color(red: 1, green: 0.43, blue: 0.38) : Color(red: 0.81, green: 0.19, blue: 0.16)
        }
        static let cover = Color(red: 0.43, green: 0.43, blue: 0.45)
    }

    static var accentGradient: LinearGradient {
        let start = customTint ?? Color(red: 0.973, green: 0.357, blue: 0.357)
        return LinearGradient(colors: [start, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    enum Radius {
        static let badge: CGFloat = 4
        static let small: CGFloat = 6
        static let standard: CGFloat = 8
        static let large: CGFloat = 12
        /// Playlist and album covers, matching the home radar cards.
        static let cover: CGFloat = 22
        /// Small square artist portraits (shelves, grids, report tiles).
        static let artist: CGFloat = 12
        static let panel: CGFloat = 20
    }

    /// Shared spacing rhythm. Safe-area clearance and optical corrections live
    /// with their owning component rather than being rounded to this scale.
    enum Spacing {
        static let micro: CGFloat = 2
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let control: CGFloat = 12
        static let component: CGFloat = 16
        /// Space within a composed component, independent of page section rhythm.
        static let group: CGFloat = 24
        static let phonePage: CGFloat = 20
        static let page: CGFloat = 24
        static let section: CGFloat = 20
        static let largeSection: CGFloat = 24
        static let discoverySection: CGFloat = 32
    }

    /// iOS follows Dynamic Type; desktop keeps a denser reading rhythm.
    /// Symbol sizes and lyric typography are intentionally separate roles.
    enum Typography {
        #if os(iOS)
        static let pageTitle: Font = .largeTitle.bold()
        static let sectionTitle: Font = .title2.weight(.semibold)
        static let detailTitle: Font = .title2.bold()
        static let cardTitle: Font = .headline
        static let body: Font = .body
        static let trackTitle: Font = .body.weight(.medium)
        static let secondary: Font = .subheadline
        static let caption: Font = .footnote
        static let badge: Font = .caption2.weight(.medium)
        #else
        static let pageTitle: Font = .system(size: 28, weight: .bold)
        static let sectionTitle: Font = .system(size: 22, weight: .semibold)
        static let detailTitle: Font = .system(size: 22, weight: .bold)
        static let cardTitle: Font = .system(size: 15, weight: .semibold)
        static let body: Font = .system(size: 13)
        static let trackTitle: Font = .system(size: 13, weight: .medium)
        static let secondary: Font = .system(size: 12)
        static let caption: Font = .system(size: 11)
        static let badge: Font = .system(size: 10, weight: .medium)
        #endif
    }

    enum Layout {
        static var contentInset: CGFloat {
            #if os(iOS)
            UIDevice.current.userInterfaceIdiom == .phone ? Spacing.phonePage : Spacing.page
            #else
            Spacing.page
            #endif
        }
        static let dividedColumnSpacing: CGFloat = 32
        static let emptyStateInset: CGFloat = 40
        static let controlHeight: CGFloat = 44
        static let detailActionHeight: CGFloat = 56
        static let trackRowHeight: CGFloat = 64
        static let trackArtworkSize: CGFloat = 48
        /// Home song shelves pack their rows closer than library lists.
        static let denseTrackRowHeight: CGFloat = 56
        static let denseTrackArtworkSize: CGFloat = 44
        static let trackRowHorizontalInset = Spacing.control
        /// Align row content, including its internal inset, to the page edge.
        static var trackListInset: CGFloat { contentInset - trackRowHorizontalInset }
        /// Every horizontal song shelf uses one column width on Mac, iPad and iPhone:
        /// the width of a 393pt-wide iPhone's column (393 − 2×8 − 20pt peek).
        static let songShelfColumnWidth: CGFloat = 357
        /// Narrow windows shrink the column so it, and the next column's peek, still fit.
        static func songShelfColumnWidth(available: CGFloat, peek: CGFloat) -> CGFloat {
            max(1, min(songShelfColumnWidth, available - peek))
        }
        /// Cover cards everywhere match the home radar cards.
        static let cardSize: CGFloat = 178
        /// Row height for a shelf of cover cards: artwork, then up to two lines
        /// of title and one of subtitle.
        static let coverShelfHeight: CGFloat = cardSize + 96
        static let sidebarWidth: CGFloat = 332
        static let playerBarHeight: CGFloat = 64
        static let playerBarHorizontalMargin: CGFloat = 16
        static let playerBarProgressMinimumWidth: CGFloat = 720
        /// Gap between the floating player bar and the window's bottom edge.
        /// Must match the bar's own `.padding(.bottom,)` in PlayerBar.
        static let playerBarBottomMargin: CGFloat = 10
        /// Bottom inset pages need so scrolled content clears the floating bar.
        static var playerChromeClearance: CGFloat { playerBarHeight + playerBarBottomMargin }
        /// Extra breathing margin for scrollable content clearing chrome.
        static let scrollBreathingMargin: CGFloat = 8

        #if os(iOS)
        /// Shared dimensions for the floating iPad playback surface.
        static let iPadPlayerBarHeight = playerBarHeight
        static let iPadPlayerBarHorizontalMargin = playerBarHorizontalMargin
        static let iPadPlayerBarBottomMargin = playerBarBottomMargin
        static let iPadChromeCornerRadius: CGFloat = 26
        static var iPadPlayerChromeClearance: CGFloat {
            iPadPlayerBarHeight + iPadPlayerBarBottomMargin
        }

        #endif

        enum FloatingChrome {
            /// Total height of GlassTabBar: 56pt content + 2 * 4pt inset.
            static let tabBarHeight: CGFloat = 64
            /// Total height of legacy mini player bar: 44pt button + 2 * 4pt vertical padding.
            static let miniPlayerHeight: CGFloat = 52
            static let horizontalMargin: CGFloat = 12
            /// Spacing between mini player and tab bar in customTabInterface.
            static let barSpacing: CGFloat = 8
            /// Bottom padding under the tab bar.
            static let bottomMargin: CGFloat = 6
            /// Breathing margin ensuring content clears above the floating bars.
            static let extraPadding: CGFloat = 12

            /// Clearance needed when only the tab bar is visible.
            static var tabBarClearance: CGFloat {
                tabBarHeight + bottomMargin + extraPadding
            }

            /// Clearance needed when both mini player and tab bar are visible.
            static var fullChromeClearance: CGFloat {
                miniPlayerHeight + barSpacing + tabBarHeight + bottomMargin + extraPadding
            }
        }
        static let minWindowHeight: CGFloat = 640
        static let defaultWindowWidth: CGFloat = 1200
        static let defaultWindowHeight: CGFloat = 780
    }
}

/// Motion tokens (mirrors kaset's `AppAnimation`).
enum AppAnimation {
    /// A hint for short, interactive animations. Core Animation can lower
    /// the rate whenever the device or the active display requires it.
    static func interactiveFrameRate(maximum: Int, lowPower: Bool) -> CAFrameRateRange {
        guard maximum > 60, !lowPower else { return .default }
        let peak = Float(min(120, maximum))
        return CAFrameRateRange(minimum: 60, maximum: peak, preferred: peak)
    }

    #if os(iOS)
    @MainActor
    static func interactiveFrameRate(in window: UIWindow?) -> CAFrameRateRange {
        let peak = window?.windowScene?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
        return interactiveFrameRate(maximum: peak, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    #endif

    static let quick = Animation.easeOut(duration: 0.15)
    static let groupDuration: Double = 0.20
    static let groupSwitch = Animation.easeOut(duration: groupDuration)
    static let standard = Animation.easeInOut(duration: 0.25)
    static let smooth = Animation.easeInOut(duration: 0.35)
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.7)
    static let bouncy = Animation.spring(response: 0.4, dampingFraction: 0.6)
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.8)

    /// 左右推入：iPhone 底栏、横屏快捷栏与 Cover Flow 换行共用同一时长和曲线，
    /// SwiftUI 位移、`CATransition` 推入与 Core Animation 换行因此步调一致。
    enum PageSlide {
        static let duration: Double = 0.38
        static var animation: Animation { .timingCurve(0.32, 0.72, 0, 1, duration: duration) }
        static var timing: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1) }
    }

    /// 界面切换：Mac 上分区切换、Cover Flow 进出与换行一律原地淡入淡出，不左右推入；
    /// iPhone / iPad 仍沿用 `PageSlide`。SwiftUI 与 Core Animation 两边共用同一时长和曲线。
    enum PageSwitch {
        #if os(macOS)
        static let fades = true
        static let duration: Double = 0.28
        static var animation: Animation { .easeInOut(duration: duration) }
        static var timing: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeInEaseOut) }
        #else
        static let fades = false
        static let duration: Double = PageSlide.duration
        static var animation: Animation { PageSlide.animation }
        static var timing: CAMediaTimingFunction { PageSlide.timing }
        #endif
    }

    static let staggerDelay = 0.04
    static let maxStaggerDelay = 0.4

    static func stagger(for index: Int) -> Double {
        min(Double(index) * staggerDelay, maxStaggerDelay)
    }
}

extension View {
    /// `scrollClipDisabled` is iOS 17 / macOS 14; older systems clip normally.
    @ViewBuilder
    func compatScrollClipDisabled() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) { scrollClipDisabled() } else { self }
    }

    /// Hides the toolbar background; `toolbarBackgroundVisibility` is
    /// macOS 15+/iOS 18+, so iOS 17 falls back to `toolbarBackground`.
    @ViewBuilder
    func compatHiddenToolbarBackground() -> some View {
        #if os(macOS)
        toolbarBackgroundVisibility(.hidden, for: .automatic)
        #else
        if #available(iOS 18.0, *) {
            toolbarBackgroundVisibility(.hidden, for: .automatic)
        } else {
            toolbarBackground(.hidden, for: .navigationBar)
        }
        #endif
    }

    /// Native glass on new systems, with the same fallback recipe across devices.
    func compatGlass(interactive: Bool = false, in shape: some Shape) -> some View {
        modifier(CompatibleGlassSurface(shape: shape, interactive: interactive))
    }

    /// Associates a glass control with a morphing identity on OS 26+.
    @ViewBuilder
    func compatGlassEffectID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// Groups nearby floating glass controls so OS 26+ renders shared Liquid Glass
/// optics and morphing transitions, while older systems pass content through.
struct CompatGlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

private struct CompatibleGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Platform.windowBackgroundColor, in: shape)
        } else {
            nativeOrLegacy(content)
        }
    }

    @ViewBuilder
    private func nativeOrLegacy(_ content: Content) -> some View {
        #if compiler(<6.2)
        content.modifier(LegacyGlassSurface(shape: shape, interactive: interactive))
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.modifier(LegacyGlassSurface(shape: shape, interactive: interactive))
        }
        #elseif os(iOS)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.modifier(LegacyGlassSurface(shape: shape, interactive: interactive))
        }
        #else
        content.modifier(LegacyGlassSurface(shape: shape, interactive: interactive))
        #endif
    }
}
