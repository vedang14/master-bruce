import AppKit

/// Moves the cursor between screens and returns it to where you last left it on each one.
@MainActor
final class Pointer {
    private var lastSpot: [String: CGPoint] = [:]
    private let ring = LandingRing()
    private var glide: Task<Void, Never>?

    static var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Never move the cursor mid-drag or mid-scroll: that would drop files or scroll the wrong window.
    static var isBusy: Bool {
        let state = CGEventSourceStateID.combinedSessionState
        return CGEventSource.buttonState(state, button: .left)
            || CGEventSource.buttonState(state, button: .right)
            || CGEventSource.buttonState(state, button: .center)
            || CGEventSource.secondsSinceLastEventType(state, eventType: .scrollWheel) < 0.3
    }

    func remember(in displays: [Display]) {
        let p = Self.location
        if let d = displays.first(where: { $0.bounds.contains(p) }) { lastSpot[d.id] = p }
    }

    /// You are using the mouse yourself, or typing. Only real hardware counts, not our own moves.
    static func inUse(within seconds: Double) -> Bool {
        func recent(_ type: CGEventType) -> Bool { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type) < seconds }
        return [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel].contains(where: recent)
            || (recent(.keyDown) && !Windows.lastKeyWasOurs)
    }

    /// `spot` is the rough place you are looking at on that screen, -1...1, nil where unknown.
    func jump(to display: Display, spot: [Double?] = [nil, nil]) {
        guard !display.bounds.contains(Self.location) else { return }
        let b = display.bounds
        var target = CGPoint(x: b.midX, y: b.midY)
        // A spot right at the edge is just where the mouse crossed over, not somewhere you were working.
        if let left = lastSpot[display.id], b.insetBy(dx: 40, dy: 40).contains(left) { target = left }
        target = Self.point(spot, on: display, otherwise: target)
        glide?.cancel()
        CGWarpMouseCursorPosition(target)
        CGAssociateMouseAndMouseCursorPosition(1) // otherwise macOS ignores the mouse for 0.25 s after a warp
        ring.show(at: target, on: display)
    }

    /// You moved the mouse yourself.
    static func moved(within seconds: Double) -> Bool {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < seconds
    }

    static func put(_ p: CGPoint) {
        CGWarpMouseCursorPosition(p)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Slides the pointer to another part of the screen it is already on.
    func slide(to spot: [Double?], on display: Display) {
        let start = Self.location
        guard display.bounds.contains(start) else { return }
        let end = Self.point(spot, on: display, otherwise: start)
        glide?.cancel()
        glide = Task {
            for step in 1...10 {
                guard !Task.isCancelled, !Self.isBusy, !Self.inUse(within: 0.1) else { return }
                let t = Double(step) / 10, ease = t * t * (3 - 2 * t)
                CGWarpMouseCursorPosition(CGPoint(x: start.x + (end.x - start.x) * ease, y: start.y + (end.y - start.y) * ease))
                CGAssociateMouseAndMouseCursorPosition(1)
                try? await Task.sleep(for: .milliseconds(12))
            }
        }
    }

    private static func point(_ spot: [Double?], on display: Display, otherwise p: CGPoint) -> CGPoint {
        let b = display.bounds, inset = Calibration.inset
        return CGPoint(x: spot[0].map { b.midX + $0 * (b.width / 2 - inset) } ?? p.x,
                       y: spot[1].map { b.midY + $0 * (b.height / 2 - inset) } ?? p.y)
    }
}

/// A brief ring that closes in on the cursor so your eyes find it at once.
@MainActor
private final class LandingRing {
    private let size: CGFloat = 140
    private let circle = CAShapeLayer()
    private lazy var window: NSWindow = {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: size, height: size),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        circle.frame = view.bounds
        circle.path = CGPath(ellipseIn: view.bounds.insetBy(dx: 6, dy: 6), transform: nil)
        circle.fillColor = nil
        circle.lineWidth = 4
        circle.opacity = 0
        view.layer?.addSublayer(circle)
        w.contentView = view
        return w
    }()

    func show(at p: CGPoint, on display: Display) {
        let frame = display.screen.frame // bottom-left origin
        let x = frame.minX + (p.x - display.bounds.minX), y = frame.maxY - (p.y - display.bounds.minY)
        window.setFrameOrigin(CGPoint(x: x - size / 2, y: y - size / 2))
        window.orderFrontRegardless()
        circle.strokeColor = NSColor.controlAccentColor.cgColor

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 0.2
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.9, 0]
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.4
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        circle.add(group, forKey: "land")
    }
}
