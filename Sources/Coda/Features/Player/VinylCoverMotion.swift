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
    private weak var surface: UIView?
    private weak var recognizer: UIPanGestureRecognizer?
    private var requestDismiss: (() -> Void)?
    private var displayLink: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var lastTime: CFTimeInterval?
    private var duration: CFTimeInterval = 0
    private var from: CGFloat = 0
    private var to: CGFloat = 1
    private var endAction: (() -> Void)?
    private var closing = false
    private var dragging = false
    private var initial: CGFloat = 1
    private var releaseSpeed: CGFloat = 0

    var canPreview: Bool { surface == nil }

    func preview(at fraction: CGFloat, source: CGRect?) {
        displayLink?.invalidate()
        displayLink = nil
        endAction = nil
        self.source = source
        progress = VinylPlayerGeometry.clamp(fraction)
    }

    func returnToBar(completion: @escaping () -> Void) {
        settle(at: 0, duration: 0.24, completion: completion)
    }

    func open(surface: UIView, continuingLift: Bool, requestDismiss: @escaping () -> Void,
              completion: @escaping () -> Void) {
        self.surface = surface
        self.requestDismiss = requestDismiss
        closing = false
        releaseSpeed = 0
        if !continuingLift {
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
        surface.alpha = 1
        settle(at: 1, duration: 0.48 - 0.20 * Double(progress), completion: completion)
    }

    func close(completion: @escaping () -> Void) {
        closing = true
        recognizer?.isEnabled = false
        updateSource()
        let travel = Double(progress) * 0.40
        let speed = max(1, Double(releaseSpeed) / 1500)
        settle(at: 0, duration: max(0.12, travel / speed), completion: completion)
    }

    func invalidate() {
        displayLink?.invalidate()
        displayLink = nil
        endAction = nil
        if let recognizer { surface?.removeGestureRecognizer(recognizer) }
        surface = nil
        requestDismiss = nil
        artworkBottom = nil
        dragging = false
    }

    private func updateSource() {
        guard let surface else { return }
        source = NowPlayingZoomSource.source(within: surface.window?.bounds ?? surface.bounds)?.frame
    }

    private func settle(at target: CGFloat, duration: Double, completion: (() -> Void)? = nil) {
        displayLink?.invalidate()
        from = progress
        to = target
        self.duration = UIAccessibility.isReduceMotionEnabled ? 0.16 : duration
        // Start at the first frame UIKit can actually present. Laying out
        // lyrics and decoding the cover can delay that frame substantially.
        startTime = nil
        lastTime = nil
        endAction = completion
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard link === displayLink else { return }
        let now = link.timestamp
        var start = startTime ?? now
        if let lastTime { start += max(0, now - lastTime - 1.0 / 24) }
        startTime = start
        lastTime = now
        let t = VinylPlayerGeometry.clamp(CGFloat((now - start) / duration))
        let eased = to == 1 ? t * (2 - t) : 1 - (1 - t) * (1 - t) * (1 - t)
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
        guard !closing, let pan = gesture as? UIPanGestureRecognizer, let surface else { return false }
        let y = pan.location(in: surface).y - pan.translation(in: surface).y
        let portrait = surface.bounds.height >= surface.bounds.width
        return VinylPlayerGeometry.acceptsPull(startY: y, handleBottom: surface.safeAreaInsets.top + 44,
                                               artworkBottom: portrait ? artworkBottom : nil,
                                               velocity: pan.velocity(in: surface))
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
            dragging = true
            // Interrupting the entrance releases the coordinator's transition guard.
            let action = endAction
            endAction = nil
            action?()
            fallthrough
        case .changed:
            let height = max(1, source?.minY ?? (surface.bounds.height - 140))
            progress = VinylPlayerGeometry.clamp(initial - dy / height)
        case .ended, .cancelled, .failed:
            guard dragging else { return }
            dragging = false
            let velocity = pan.velocity(in: surface).y
            if pan.state == .ended && VinylPlayerGeometry.shouldClose(distance: dy, speed: velocity) {
                releaseSpeed = velocity
                requestDismiss?()
            } else {
                settle(at: 1, duration: 0.32)
            }
        default:
            break
        }
    }
}
#endif
