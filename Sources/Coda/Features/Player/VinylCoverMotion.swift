#if os(iOS)
import SwiftUI
import UIKit

private struct VinylMotionKey: EnvironmentKey {
    static let defaultValue: VinylCoverMotion? = nil
}

extension EnvironmentValues {
    var vinylMotion: VinylCoverMotion? {
        get { self[VinylMotionKey.self] }
        set { self[VinylMotionKey.self] = newValue }
    }
}

/// One per presentation host. The display link exists only during settling;
/// a drag writes position directly, in window coordinates.
@MainActor
final class VinylCoverMotion: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    @Published private(set) var progress: CGFloat = 0
    private(set) var source: CGRect?
    var artworkBottom: CGFloat?
    var optionsPresented = false
    var lyricsArea: CGRect? {
        didSet {
            if lyricsArea == nil, swipe != nil { endLyricsSwipe(commit: false) }
        }
    }
    var onLyricsSwipeEnded: ((Bool) -> Void)?
    @Published private(set) var lyricsProgress: CGFloat = 0
    private(set) var lyricsDirection: CGFloat = 1
    private var swipe: VinylLyricsSwipe?
    private weak var lyricsPan: UIPanGestureRecognizer?
    private weak var surface: UIView?
    weak var accessoryAnchor: UIView?
    var accessoryInline = false
    // nil denotes the older overlay. Freeze the row layout alongside its
    // window frame until the next lift or dismissal.
    private(set) var sourceInline: Bool?
    private(set) var sourceSurface: CGRect?
    weak var presentationAnchor: UIView?

    private var accessoryFrame: CGRect? {
        guard let view = accessoryAnchor, let window = view.window,
              window.bounds.height > window.bounds.width else { return nil }
        let rect = view.convert(view.bounds, to: window)
        guard VinylPlayerGeometry.validBar(rect, in: window.bounds.size) else { return nil }
        // Sample once per gesture, never mutate UIKit-owned views. Use the
        // visible layer during the touch-down stretch when one is available.
        let root = window.layer.presentation()
        var ancestor = view.superview
        while let parent = ancestor, parent !== window {
            let frame: CGRect
            if let root, let layer = parent.layer.presentation() {
                frame = layer.convert(layer.bounds, to: root)
            } else {
                frame = parent.convert(parent.bounds, to: window)
            }
            if VinylPlayerGeometry.enclosesAccessory(frame, row: rect, in: window.bounds.size),
               frame.width > rect.width + 1, frame.height >= 44,
               frame.width > (sourceSurface?.width ?? 0) {
                sourceSurface = frame
            }
            if frame.height > 104 { break }
            ancestor = parent.superview
        }
        return rect
    }

    /// If the accessory has just been reparented, its local Y may be only
    /// a few points. Use the hosting window for the entire drag in that case.
    func barFrame(at start: CGPoint? = nil) -> CGRect? {
        sourceSurface = nil
        if let accessoryFrame {
            sourceInline = accessoryInline
            return accessoryFrame
        }
        sourceInline = nil
        let window = surface?.window ?? presentationAnchor?.window ?? accessoryAnchor?.window
        let hit = start.map { CGRect(origin: $0, size: CGSize(width: 1, height: 1)) }
        let bounds = window?.bounds ?? surface?.bounds ?? .zero
        let reported = NowPlayingZoomSource.source(within: hit ?? bounds)?.frame
        guard let window, bounds.height > bounds.width else { return reported }
        let insets = window.safeAreaInsets
        return VinylPlayerGeometry(size: bounds.size, top: insets.top, bottom: insets.bottom,
                                   showsVolume: false).source(reported)
    }

    private weak var recognizer: UIPanGestureRecognizer?
    private var requestDismiss: (() -> Void)?
    private var displayLink: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var initialSlope: CGFloat = 0
    private var duration: CFTimeInterval = 0
    private var from: CGFloat = 0
    private var to: CGFloat = 1
    private var endAction: (() -> Void)?
    private var closing = false
    private var closingFromPull = false
    private var dragging = false
    private var initial: CGFloat = 1
    private var pullTravel: CGFloat = 1
    private var releaseSpeed: CGFloat = 0

    var canPreview: Bool { surface == nil }

    func preview(at fraction: CGFloat, source: CGRect?, velocityY: CGFloat) {
        displayLink?.invalidate()
        displayLink = nil
        endAction = nil
        self.source = source
        releaseSpeed = velocityY
        let next = VinylPlayerGeometry.clamp(fraction)
        if next != progress { progress = next }
    }

    func returnToBar(completion: @escaping () -> Void) {
        settle(at: 0, velocityY: releaseSpeed, completion: completion)
    }

    func open(surface: UIView, continuingLift: Bool, requestDismiss: @escaping () -> Void,
              completion: @escaping () -> Void) {
        self.surface = surface
        self.requestDismiss = requestDismiss
        closing = false
        if !continuingLift {
            releaseSpeed = 0
            progress = 0
            updateSource()
        } else if source == nil {
            updateSource()
        }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pull(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        surface.addGestureRecognizer(pan)
        recognizer = pan

        // Listen on the stationary player host, not the moving lyric rows.
        // Reject vertical starts before the recognizer can claim a scroll.
        let horizontal = UIPanGestureRecognizer(target: self, action: #selector(swipeLyrics(_:)))
        horizontal.maximumNumberOfTouches = 1
        horizontal.delaysTouchesBegan = false
        horizontal.delaysTouchesEnded = false
        horizontal.delegate = self
        surface.addGestureRecognizer(horizontal)
        lyricsPan = horizontal
        surface.alpha = 1
        settle(at: 1, velocityY: releaseSpeed, completion: completion)
        releaseSpeed = 0
    }

    func close(completion: @escaping () -> Void) {
        closing = true
        recognizer?.isEnabled = false
        lyricsPan?.isEnabled = false
        // A pull has already fixed its destination at gesture begin. A
        // programmatic close needs a fresh frame after rotation or search.
        if !closingFromPull { updateSource() }
        closingFromPull = false
        settle(at: 0, velocityY: releaseSpeed, completion: completion)
    }

    func invalidate() {
        displayLink?.invalidate()
        displayLink = nil
        endAction = nil
        if let recognizer { surface?.removeGestureRecognizer(recognizer) }
        onLyricsSwipeEnded = nil
        swipe = nil
        lyricsArea = nil
        optionsPresented = false
        if let lyricsPan { surface?.removeGestureRecognizer(lyricsPan) }
        if lyricsProgress != 0 { lyricsProgress = 0 }
        surface = nil
        requestDismiss = nil
        artworkBottom = nil
        dragging = false
        closingFromPull = false
        releaseSpeed = 0
    }

    private func updateSource() {
        source = barFrame()
    }

    private func settle(at target: CGFloat, velocityY: CGFloat, completion: (() -> Void)? = nil) {
        displayLink?.invalidate()
        displayLink = nil
        endAction = nil
        from = progress
        to = target
        let remaining = abs(to - from)
        guard remaining > 0.0005 else {
            if progress != target { progress = target }
            completion?()
            return
        }

        let travel = max(1, source?.minY ?? ((surface?.bounds.height ?? 840) - 140))
        let speed = max(0, target > from ? -velocityY : velocityY)
        let distance = remaining * travel
        let base = (target > from ? 0.42 : 0.38) * sqrt(Double(remaining))
        let reduced = UIAccessibility.isReduceMotionEnabled
        duration = reduced ? 0.15 : max(0.065, min(base, Double(2 * distance / max(1, speed))))
        initialSlope = reduced ? 0 : speed * CGFloat(duration) / distance
        startTime = nil
        endAction = completion

        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        let window = surface?.window ?? presentationAnchor?.window ?? accessoryAnchor?.window
        if !reduced { link.preferredFrameRateRange = AppAnimation.interactiveFrameRate(in: window) }
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        guard link === displayLink else { return }
        // Use the actual presentation clock, including variable refresh
        // rates. Skip elapsed frames instead of stretching out the tail.
        let start = startTime ?? link.timestamp
        startTime = start
        let t = VinylPlayerGeometry.clamp(CGFloat((link.targetTimestamp - start) / duration))
        let eased = VinylPlayerGeometry.settleFraction(t, initialSlope: initialSlope)
        progress = t == 1 ? to : from + (to - from) * eased
        if t == 1 {
            link.invalidate()
            displayLink = nil
            let action = endAction
            endAction = nil
            action?()
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard !closing, !closingFromPull, !optionsPresented,
              let pan = gesture as? UIPanGestureRecognizer, let surface else { return false }
        if pan === lyricsPan {
            guard let area = lyricsArea, !dragging, progress >= 0.999 else { return false }
            let delta = pan.translation(in: surface)
            let point = pan.location(in: surface)
            let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            guard area.contains(start) else { return false }
            swipe = VinylLyricsSwipe(translation: delta, velocity: pan.velocity(in: surface), width: area.width)
            return swipe != nil
        }
        let y = pan.location(in: surface).y - pan.translation(in: surface).y
        let portrait = surface.bounds.height >= surface.bounds.width
        return VinylPlayerGeometry.acceptsPull(startY: y, handleBottom: surface.safeAreaInsets.top + 44,
                                               artworkBottom: portrait ? artworkBottom : nil,
                                               velocity: pan.velocity(in: surface))
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard gesture === lyricsPan, let scroll = other.view as? UIScrollView else { return false }
        return other === scroll.panGestureRecognizer
    }

    @objc private func swipeLyrics(_ pan: UIPanGestureRecognizer) {
        guard let surface, let swipe else { return }
        let delta = pan.translation(in: surface)
        switch pan.state {
        case .began, .changed:
            lyricsDirection = swipe.direction
            let progress = swipe.progress(delta)
            if progress != lyricsProgress { lyricsProgress = progress }
        case .ended:
            let commit = !closing && !optionsPresented && lyricsArea != nil
                && swipe.commits(delta, velocity: pan.velocity(in: surface))
            endLyricsSwipe(commit: commit)
        case .cancelled, .failed:
            endLyricsSwipe(commit: false)
        default:
            break
        }
    }

    private func endLyricsSwipe(commit: Bool) {
        swipe = nil
        let spring = Animation.spring(response: 0.30, dampingFraction: 1)
        withAnimation(UIAccessibility.isReduceMotionEnabled ? .easeOut(duration: 0.14) : spring) {
            lyricsProgress = 0
            onLyricsSwipeEnded?(commit)
        }
    }

    @objc private func pull(_ pan: UIPanGestureRecognizer) {
        guard let surface, !closing else { return }
        let dy = max(0, pan.translation(in: surface).y)
        switch pan.state {
        case .began:
            updateSource()
            displayLink?.invalidate()
            displayLink = nil
            initial = progress
            let start = pan.location(in: surface).y - pan.translation(in: surface).y
            pullTravel = VinylPlayerGeometry.pullTravel(
                startY: start, barY: source?.minY ?? (surface.bounds.height - 140),
                viewport: surface.bounds.height, bottom: surface.safeAreaInsets.bottom
            )
            dragging = true
            // Interrupting the entrance releases the coordinator's transition guard.
            let action = endAction
            endAction = nil
            action?()
            fallthrough
        case .changed:
            let next = VinylPlayerGeometry.clamp(initial - dy / pullTravel)
            if next != progress { progress = next }
        case .ended, .cancelled, .failed:
            guard dragging else { return }
            dragging = false
            let velocity = pan.velocity(in: surface).y
            let cardSpeed = velocity * (source?.minY ?? pullTravel) / pullTravel
            if pan.state == .ended && VinylPlayerGeometry.shouldClose(distance: dy, speed: velocity) {
                closingFromPull = true
                releaseSpeed = cardSpeed
                requestDismiss?()
            } else {
                settle(at: 1, velocityY: cardSpeed)
            }
        default:
            break
        }
    }
}
#endif
