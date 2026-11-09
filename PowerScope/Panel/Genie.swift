import AppKit
import QuartzCore

// Same technique as NetPulse: no Metal. The card is snapshotted, cut into thin strips, and each
// strip gets precomputed Core Animation keyframes, so the whole effect runs in the render server.

/// The minimize-to-Dock "genie" shape, aimed up at the menu bar icon.
/// Coordinates are top-down (y grows downward); progress 0 = fully open, 1 = fully inside the icon.
struct GenieGeometry {
    let panel: CGRect
    /// Bottom of the visible card. The panel's transparent shadow margin below it shouldn't count as travel.
    let contentBottom: CGFloat
    let target: CGPoint
    let targetWidth: CGFloat
    /// Overlay height, for converting to the layer's y-up space.
    let height: CGFloat

    /// Where the horizontal slice originally spanning `top...bottom` sits at `progress`.
    func frame(top: CGFloat, bottom: CGFloat, progress p: CGFloat) -> CGRect {
        // Phase 1: the sides bend into a funnel toward the icon. Phase 2 (overlapping): content slides up through it.
        let bend = ease(clamp(p / 0.45))
        let slide = clamp((p - 0.18) / 0.82)   // already eased in time; easing again would stall the tail
        let travel = max(1, contentBottom - target.y)
        let t = max(target.y, top - slide * travel)
        let b = max(target.y, bottom - slide * travel)
        let f = clamp(((t + b) / 2 - target.y) / travel)   // 0 at the icon, 1 at the panel's far edge
        let funnel = f * f * (3 - 2 * f)
        let spread = 1 + (funnel - 1) * bend
        let left = mix(target.x - targetWidth / 2, panel.minX, spread)
        let right = mix(target.x + targetWidth / 2, panel.maxX, spread)
        return CGRect(x: left, y: t, width: max(0, right - left), height: b - t)
    }

    /// `frame(...)` converted to the overlay layer's y-up coordinates.
    func layerFrame(top: CGFloat, bottom: CGFloat, progress p: CGFloat) -> CGRect {
        let f = frame(top: top, bottom: bottom, progress: p)
        return CGRect(x: f.minX, y: height - f.maxY, width: f.width, height: f.height)
    }

    func opacity(_ p: CGFloat) -> CGFloat {
        let fade = clamp((p - 0.72) / 0.28)
        return 1 - 0.85 * fade * fade * (3 - 2 * fade)
    }

    private func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func ease(_ t: CGFloat) -> CGFloat { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
}

/// Plays the open/close animation in a short-lived, click-through overlay window above the panel.
@MainActor
final class GenieAnimator {
    static let targetWidth: CGFloat = 22
    /// The spring fallback starts (and ends) at this scale, anchored on the icon.
    static let springMinScale: CGFloat = 0.1

    private var window: NSWindow?
    private var generation = 0

    /// Drops any animation in flight without calling its handoff or completion (used before sleep).
    func cancel() {
        generation += 1
        window?.orderOut(nil)
        window?.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    struct Strip {
        let layer: CALayer
        let top: CGFloat
        let bottom: CGFloat
    }

    /// The genie. `handoff` swaps in the real panel (before closing, after opening).
    func run(image: CGImage, panelFrame: NSRect, bottomInset: CGFloat, target: NSPoint, opening: Bool, duration: CFTimeInterval,
             level: NSWindow.Level, handoff: @escaping () -> Void, completion: @escaping () -> Void) {
        let (window, frame, root, token) = prepare(panelFrame: panelFrame, target: target, level: level)
        guard let root else { handoff(); completion(); return }

        let geometry = Self.geometry(panelFrame: panelFrame, overlay: frame, bottomInset: bottomInset, target: target)
        let scale = window.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let container = CALayer()
        container.frame = CGRect(origin: .zero, size: frame.size)
        root.addSublayer(container)
        let strips = Self.makeStrips(image: image, geometry: geometry, scale: scale, in: container)
        let start: CGFloat = opening ? 1 : 0
        for strip in strips { Self.place(strip, geometry.layerFrame(top: strip.top, bottom: strip.bottom, progress: start)) }
        container.opacity = Float(geometry.opacity(start))
        CATransaction.commit()
        window.orderFrontRegardless()

        if !opening {
            // Let the overlay (identical to the panel at this instant) reach the screen before the panel leaves.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { handoff() }
        }

        let steps = 48
        let times = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        let progress: [CGFloat] = (0...steps).map { k in
            let u = CGFloat(k) / CGFloat(steps)
            // Opening flows out of the icon immediately and settles; closing eases in and out like minimize.
            return opening ? pow(1 - u, 3) : (u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finish(token: token, window: window, opening: opening, handoff: handoff, completion: completion) }
        }
        for strip in strips {
            let frames = progress.map { geometry.layerFrame(top: strip.top, bottom: strip.bottom, progress: $0) }
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = frames.map { NSValue(point: Self.center(of: $0)) }
            position.keyTimes = times
            let bounds = CAKeyframeAnimation(keyPath: "bounds")
            bounds.values = frames.map { NSValue(rect: Self.bounds(of: $0)) }
            bounds.keyTimes = times
            let group = CAAnimationGroup()
            group.animations = [position, bounds]
            group.duration = duration
            strip.layer.add(group, forKey: "genie")
            Self.place(strip, frames[frames.count - 1])
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = progress.map { NSNumber(value: Double(geometry.opacity($0))) }
        fade.keyTimes = times
        fade.duration = duration
        container.add(fade, forKey: "fade")
        container.opacity = Float(geometry.opacity(progress[progress.count - 1]))
        CATransaction.commit()
    }

    /// The fallback: the whole card scales from 10% anchored on the icon, with a spring, and fades in.
    func runSpring(image: CGImage, panelFrame: NSRect, target: NSPoint, opening: Bool, slowMotion: Double,
                   level: NSWindow.Level, handoff: @escaping () -> Void, completion: @escaping () -> Void) {
        let (window, frame, root, token) = prepare(panelFrame: panelFrame, target: target, level: level)
        guard let root else { handoff(); completion(); return }

        let card = CALayer()
        card.contents = image
        card.contentsGravity = .resize
        card.contentsScale = window.backingScaleFactor
        let local = CGRect(x: panelFrame.minX - frame.minX, y: panelFrame.minY - frame.minY,
                           width: panelFrame.width, height: panelFrame.height)
        let anchor = CGPoint(x: target.x - frame.minX, y: target.y - frame.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.bounds = CGRect(origin: .zero, size: local.size)
        card.anchorPoint = CGPoint(x: (anchor.x - local.minX) / local.width, y: (anchor.y - local.minY) / local.height)
        card.position = anchor
        root.addSublayer(card)
        let small = Self.springMinScale
        card.transform = CATransform3DMakeScale(opening ? small : 1, opening ? small : 1, 1)
        card.opacity = opening ? 0 : 1
        CATransaction.commit()
        window.orderFrontRegardless()
        if !opening { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { handoff() } }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finish(token: token, window: window, opening: opening, handoff: handoff, completion: completion) }
        }
        let scale: CABasicAnimation
        let fade = CABasicAnimation(keyPath: "opacity")
        if opening {
            let spring = CASpringAnimation(keyPath: "transform.scale")
            spring.mass = 1
            spring.stiffness = 300
            spring.damping = 22
            spring.duration = spring.settlingDuration
            spring.speed = Float(1 / slowMotion)        // stretches wall-clock time, keeps the curve
            scale = spring
            fade.duration = 0.16 * slowMotion
            fade.fromValue = 0
            fade.toValue = 1
        } else {
            scale = CABasicAnimation(keyPath: "transform.scale")
            scale.duration = 0.24 * slowMotion
            scale.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.6)
            fade.duration = scale.duration
            fade.fromValue = 1
            fade.toValue = 0
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        }
        scale.fromValue = opening ? small : 1
        scale.toValue = opening ? 1 : small
        card.add(scale, forKey: "scale")
        card.add(fade, forKey: "fade")
        card.transform = CATransform3DMakeScale(opening ? 1 : small, opening ? 1 : small, 1)
        card.opacity = opening ? 1 : 0
        CATransaction.commit()
    }

    // MARK: Shared

    private func prepare(panelFrame: NSRect, target: NSPoint, level: NSWindow.Level) -> (NSWindow, NSRect, CALayer?, Int) {
        generation += 1
        let pad = Self.targetWidth
        let frame = panelFrame.union(NSRect(x: target.x - pad, y: target.y - 2, width: pad * 2, height: 4))
            .insetBy(dx: -2, dy: -2).integral
        let window = overlay(frame: frame, level: level)
        let root = window.contentView?.layer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root?.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
        return (window, frame, root, generation)
    }

    private func finish(token: Int, window: NSWindow, opening: Bool, handoff: @escaping () -> Void, completion: @escaping () -> Void) {
        guard generation == token else { return }
        if opening {
            handoff()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                if self?.generation == token { window.orderOut(nil) }
                completion()
            }
        } else {
            window.orderOut(nil)
            completion()
        }
    }

    static func geometry(panelFrame: NSRect, overlay frame: NSRect, bottomInset: CGFloat, target: NSPoint) -> GenieGeometry {
        GenieGeometry(
            panel: CGRect(x: panelFrame.minX - frame.minX, y: frame.maxY - panelFrame.maxY,
                          width: panelFrame.width, height: panelFrame.height),
            contentBottom: frame.maxY - panelFrame.minY - bottomInset,
            target: CGPoint(x: target.x - frame.minX, y: frame.maxY - target.y),
            targetWidth: targetWidth,
            height: frame.height)
    }

    /// Slices the image into strips of roughly 1.5 pt (CGImage cropping is top-left based).
    static func makeStrips(image: CGImage, geometry: GenieGeometry, scale: CGFloat, in container: CALayer) -> [Strip] {
        let height = geometry.panel.height
        let count = max(16, min(300, Int(height / 1.5)))
        var strips: [Strip] = []
        strips.reserveCapacity(count)
        for i in 0..<count {
            let r0 = Int((Double(i) * Double(image.height) / Double(count)).rounded())
            let r1 = Int((Double(i + 1) * Double(image.height) / Double(count)).rounded())
            guard r1 > r0, let slice = image.cropping(to: CGRect(x: 0, y: r0, width: image.width, height: r1 - r0)) else { continue }
            let layer = CALayer()
            layer.contents = slice
            layer.contentsGravity = .resize
            layer.contentsScale = scale
            layer.magnificationFilter = .linear
            layer.minificationFilter = .linear
            container.addSublayer(layer)
            let top = geometry.panel.minY + CGFloat(r0) / CGFloat(image.height) * height
            let bottom = geometry.panel.minY + CGFloat(r1) / CGFloat(image.height) * height
            strips.append(Strip(layer: layer, top: top, bottom: bottom))
        }
        return strips
    }

    static func place(_ strip: Strip, _ frame: CGRect) {
        strip.layer.bounds = bounds(of: frame)
        strip.layer.position = center(of: frame)
    }

    private static func bounds(of frame: CGRect) -> CGRect {
        CGRect(origin: .zero, size: frame.size)
    }

    private static func center(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    private func overlay(frame: NSRect, level: NSWindow.Level) -> NSWindow {
        let window = self.window ?? {
            let w = UnconstrainedWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
            view.layer = CALayer()
            view.wantsLayer = true
            w.contentView = view
            return w
        }()
        window.level = level
        window.setFrame(frame, display: false)
        self.window = window
        return window
    }
}

/// AppKit nudges windows out from under the menu bar; the genie has to reach up into it.
final class UnconstrainedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

enum Snapshot {
    /// Renders a view (SwiftUI host included) into a bitmap at the window's backing scale.
    @MainActor static func capture(_ view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        guard view.bounds.width > 0, view.bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}
