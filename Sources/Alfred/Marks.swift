import AppKit
import AlfredCore

/// Small numbers on everything that can be pressed, so anything can be reached by saying its number, named or not.
@MainActor
final class Marks {
    struct Mark { let label: String; let kind: PageItem.Kind; let element: AXUIElement; let frame: CGRect, whole: CGRect } // frame: the part in view
    private(set) var all: [Mark] = []
    private var window: NSPanel?
    private var leaving: Task<Void, Never>?
    var shown: Bool { window != nil }

    func show(_ marks: [Mark], on display: Display) {
        hide()
        all = marks
        let w = NSPanel(contentRect: display.screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.contentView = Badges(marks.map { CGRect(x: $0.frame.minX - display.bounds.minX, y: $0.frame.minY - display.bounds.minY, width: $0.frame.width, height: $0.frame.height) })
        w.setFrame(display.screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
        leaving = Task { [weak self] in try? await Task.sleep(for: .seconds(45)); if !Task.isCancelled { self?.hide() } }
    }

    /// For tests.
    func save(to file: String) {
        guard let v = window?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(filePath: file))
    }

    func hide() {
        leaving?.cancel()
        window?.orderOut(nil)
        window = nil
        all = []
    }

    final class Badges: NSView {
        private let spots: [CGRect]
        init(_ spots: [CGRect]) { self.spots = spots; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }

        override func draw(_ dirty: NSRect) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            var taken: [CGRect] = []
            for (i, s) in spots.enumerated() {
                let text = NSAttributedString(string: "\(i + 1)", attributes: [.font: font, .foregroundColor: NSColor.white])
                let t = text.size(), size = CGSize(width: max(18, t.width + 9), height: 16)
                // At the start of a wide thing, over the corner of a small one; moved along if another number is there.
                var box = CGRect(x: s.minX - (s.width < 60 ? 6 : 2), y: s.height > 40 ? s.minY + 2 : s.midY - 8, width: size.width, height: size.height)
                box.origin.x = min(max(1, box.minX), bounds.width - size.width - 1)
                box.origin.y = min(max(1, box.minY), bounds.height - size.height - 1)
                for _ in 0..<6 { if let hit = taken.first(where: { $0.intersects(box) }) { box.origin.x = hit.maxX + 1 } else { break } }
                taken.append(box)
                let shape = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
                NSColor(calibratedWhite: 0.08, alpha: 0.88).setFill()
                shape.fill()
                NSColor.white.withAlphaComponent(0.35).setStroke()
                shape.lineWidth = 0.5
                shape.stroke()
                text.draw(at: CGPoint(x: box.midX - t.width / 2, y: box.midY - t.height / 2))
            }
        }
    }
}
