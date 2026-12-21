import Foundation

/// Shared by the actual accessory and the traveling copy. UIKit can lay out
/// a compact row inside a full-width glass capsule during tab changes.
struct MiniPlayerRowMetrics {
    let inline: Bool

    var artwork: CGFloat { inline ? 30 : 40 }
    var inset: CGFloat { inline ? 8 : 12 }
    var spacing: CGFloat { inline ? 8 : 10 }
}

/// Dimensions in window points. The disc, label and glass share the same
/// progress, including a cancelled drag. Text and controls keep their size.
struct VinylPlayerGeometry {
    static let preferenceKey = "settings.phoneVinylPlayer"
    static let labelRatio: CGFloat = 0.58
    let size: CGSize
    let top: CGFloat
    let bottom: CGFloat
    let showsVolume: Bool

    var isPortrait: Bool { size.height >= size.width }
    var width: CGFloat { max(1, size.width - 2 * min(26, size.width * 0.055)) }
    var compact: Bool { size.height - top - bottom < 690 }
    var transportHeight: CGFloat { compact ? 54 : 68 }
    var utilityGap: CGFloat { compact ? 6 : 17 }
    var volumeHeight: CGFloat { showsVolume ? 40 : 0 }
    var footerHeight: CGFloat { 28 + 56 + 48 + transportHeight + volumeHeight + utilityGap + 44 }
    var footerTop: CGFloat { size.height - bottom - 4 - footerHeight }
    var panel: CGRect {
        CGRect(x: (size.width - width) / 2, y: top + 44, width: width, height: max(1, footerTop - top - 44))
    }
    /// The lyric scroll view keeps a stable height. Collapse only the mask
    /// over the controls, so the current lyric never needs to be re-centered.
    func panelFrame(forLyrics: Bool) -> CGRect {
        guard forLyrics else { return panel }
        return CGRect(x: panel.minX, y: panel.minY, width: panel.width,
                      height: max(1, size.height - bottom - 4 - panel.minY))
    }

    var disc: CGRect {
        let diameter = max(1, min(width - 4, panel.height - 12))
        return CGRect(x: (size.width - diameter) * 0.5, y: panel.midY - diameter / 2,
                      width: diameter, height: diameter)
    }

    // Reparenting a tab accessory can momentarily report a zero, local or
    // rotated frame. Validate before using its Y as the lift distance.
    static func validBar(_ frame: CGRect, in size: CGSize) -> Bool {
        frame.width > 80 && frame.height > 10 && frame.width <= size.width + 1 && frame.height < 96
            && frame.minY > size.height * 0.5 && frame.maxY <= size.height + 1
            && frame.minX >= -1 && frame.maxX <= size.width + 1
    }

    func source(_ frame: CGRect?) -> CGRect {
        if let frame, Self.validBar(frame, in: size) { return frame }
        let inset = Theme.Layout.FloatingChrome.horizontalMargin
        let dock = PhoneDockLayout.stackHeight(hasTrack: true, editing: false) + PhoneDockLayout.bottomMargin
        return CGRect(x: inset, y: max(0, size.height - bottom - dock), width: max(1, size.width - 2 * inset),
                      height: Theme.Layout.FloatingChrome.miniPlayerHeight)
    }

    static func clamp(_ t: CGFloat) -> CGFloat { min(1, max(0, t)) }
    static func ramp(_ t: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        let p = clamp((t - from) / (to - from))
        return p * p * (3 - 2 * p)
    }

    func card(_ source: CGRect, progress: CGFloat, systemAccessory: Bool = false) -> CGRect {
        let p = Self.clamp(progress)
        let wide = Self.ramp(p, from: 0, to: 0.28)
        // The anchor measures content. The native glass extends outside it
        // when pressed. Enclose that outline on the first recognized lift,
        // without moving the thumbnail or pushing the bar out of the layout.
        let handoff = systemAccessory ? Self.ramp(p * source.minY, from: 0, to: MiniPlayerInput.dragDistance) : 0
        let margin = Theme.Layout.FloatingChrome.horizontalMargin - 2
        let left = max(0, min(14, source.minX - margin)) * handoff
        let right = max(0, min(14, size.width - source.maxX - margin)) * handoff
        let lower = max(0, Theme.Layout.FloatingChrome.miniPlayerHeight / 2 - source.height / 2) * handoff
        let x = (source.minX - left) * (1 - wide)
        let y = source.minY * (1 - p)
        let maxX = size.width - (size.width - source.maxX - right) * (1 - wide)
        let maxY = size.height - max(0, size.height - source.maxY - lower) * (1 - p)
        return CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
    }

    // Land the artwork and type on their real positions before the last
    // points of the mask dissolve into the native tab accessory.
    static func contentProgress(_ progress: CGFloat, sourceY: CGFloat) -> CGFloat {
        let p = clamp(progress)
        return p * ramp(p * sourceY, from: 0, to: 38)
    }

    func label(_ source: CGRect, progress: CGFloat, inline: Bool = false) -> CGRect {
        let metrics = MiniPlayerRowMetrics(inline: inline)
        let p = Self.contentProgress(progress, sourceY: source.minY)
        let start = min(metrics.artwork, source.height - 4)
        let maxLabel = disc.width * Self.labelRatio
        let side = start + (maxLabel - start) * p * (1.78 - 0.78 * p)
        let x = (source.minX + metrics.inset + start / 2) * (1 - p) + disc.midX * p - side / 2
        let centerY = source.midY + (disc.midY - source.midY) * p
        return CGRect(x: x, y: centerY - side / 2, width: side, height: side)
    }

    /// Track the finger in window points. Finish within reach of the status
    /// bar even if the drag began at the very top of the accessory.
    static func liftProgress(translation: CGSize, sourceY: CGFloat) -> CGFloat {
        let up = -translation.height
        guard sourceY.isFinite, sourceY > 0, up.isFinite, up >= MiniPlayerInput.dragDistance,
              up > abs(translation.width) * 2 else { return 0 }
        let fraction = clamp(up / sourceY)
        let finish = ramp(fraction, from: 0.80, to: 0.96)
        return fraction + (1 - fraction) * finish
    }

    /// A pull starting on the disc has less screen left than one starting
    /// at the handle. Both can reach the bar before the home indicator.
    static func pullTravel(startY: CGFloat, barY: CGFloat, viewport: CGFloat, bottom: CGFloat) -> CGFloat {
        max(1, min(barY, viewport - bottom - startY))
    }

    // Preserve the release velocity without overshooting the target. The
    // Hermite curve always reaches the endpoint with zero velocity.
    static func settleFraction(_ time: CGFloat, initialSlope: CGFloat) -> CGFloat {
        let t = clamp(time)
        let slope = min(3, max(0, initialSlope))
        return t * t * (3 - 2 * t) + slope * t * (1 - t) * (1 - t)
    }

    static func acceptsPull(startY: CGFloat, handleBottom: CGFloat, artworkBottom: CGFloat?,
                            velocity: CGPoint) -> Bool {
        velocity.y > abs(velocity.x) * 1.2 && startY <= (artworkBottom ?? handleBottom)
    }

    static func shouldClose(distance: CGFloat, speed: CGFloat) -> Bool {
        guard distance >= 14, speed > -450 else { return false }
        return distance >= 110 || distance + max(0, speed) * 0.22 >= 190
    }
}
