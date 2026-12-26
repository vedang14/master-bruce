import AVFoundation
import AlfredCore
import SwiftUI

/// A window to try gestures in. It shows what Alfred recognises and changes nothing on your screens.
@MainActor
final class Practice: NSObject, ObservableObject, NSWindowDelegate {
    @Published var seeing = "Raise a hand in front of the camera"
    @Published var last: HandGesture?
    @Published var counts: [HandGesture: Int] = [:]
    @Published var gap: Double?

    let session: AVCaptureSession
    private let recognizer = GestureRecognizer()
    private let finish: () -> Void
    private var window: NSWindow?
    private var recording = Recording()
    private static let file = URL.applicationSupportDirectory.appending(path: "Alfred/practice.json")

    /// Joint positions only, kept so that missed gestures can be studied and tuned.
    private struct Recording: Codable {
        var frames: [HandFrame] = []
        var found: [Found] = []
        struct Found: Codable { let time: Double; let gesture: HandGesture }
    }

    init(session: AVCaptureSession, finish: @escaping () -> Void) {
        self.session = session
        self.finish = finish
    }

    func open() {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 600), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Practice Gestures"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self
        w.contentView = NSHostingView(rootView: PracticeView(model: self))
        w.center()
        window = w
        show()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(recording).write(to: Self.file, options: .atomic)
        window = nil
        finish()
    }

    func receive(_ hands: [HandFrame], face: FacePlace?, at now: TimeInterval) {
        recording.frames = (recording.frames + hands).suffix(5000)
        count(recognizer.update(at: now, hands, face: face), at: now)
        let hand = recognizer.hand
        gap = hand?.twoFingersUp == true ? nil : hand?.pinchGap
        let text = hand == nil ? "Raise a hand in front of the camera"
            : hand!.twoFingersUp ? "Two fingers up: flick left or right"
            : hand!.pointingUp ? "One finger up: raise your hand"
            : gap != nil ? "Thumb and finger: pinch twice, or open" : "I can see your hand"
        if text != seeing { seeing = text }
    }

    private func count(_ gesture: HandGesture?, at now: TimeInterval) {
        guard let gesture else { return }
        last = gesture
        counts[gesture, default: 0] += 1
        recording.found.append(.init(time: now, gesture: gesture))
    }
}

extension HandGesture {
    var symbol: String {
        switch self {
        case .swipeLeft: return "arrow.left"
        case .swipeRight: return "arrow.right"
        case .doublePinch: return "arrow.down.right.and.arrow.up.left"
        case .spread: return "arrow.up.left.and.arrow.down.right"
        case .lift: return "arrow.up"
        }
    }
    var name: String {
        switch self {
        case .swipeLeft: return "Swipe left"
        case .swipeRight: return "Swipe right"
        case .doublePinch: return "Minimise"
        case .spread: return "Enlarge"
        case .lift: return "Bring back"
        }
    }
    var how: String {
        switch self {
        case .swipeLeft, .swipeRight: return "Two fingers, quick flick"
        case .doublePinch: return "Pinch twice"
        case .spread: return "Fingers together, then open wide"
        case .lift: return "Point up, hold briefly, then raise your hand"
        }
    }
}

struct PracticeView: View {
    @ObservedObject var model: Practice

    var body: some View {
        VStack(spacing: 16) {
            Preview(session: model.session)
                .frame(width: 496, height: 279)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(model.seeing).font(.title3)
            ProgressView(value: min(model.gap ?? 0, 1.2), total: 1.2)
                .frame(width: 240).opacity(model.gap == nil ? 0 : 1)
            HStack(spacing: 12) {
                ForEach([HandGesture.swipeLeft, .swipeRight, .doublePinch, .lift, .spread], id: \.self) { g in
                    VStack(spacing: 6) {
                        Image(systemName: g.symbol).font(.title)
                        Text(g.name).font(.callout.bold())
                        Text(g.how).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .frame(height: 32, alignment: .top)
                        Text("\(model.counts[g] ?? 0)").font(.title2.bold()).monospacedDigit()
                    }
                    .frame(width: 122, height: 144)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(model.last == g ? Color.accentColor.opacity(0.3) : Color.secondary.opacity(0.12)))
                }
            }
            Text("Nothing on your screens changes while this window is open.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
    }
}

/// Briefly shows which gesture was recognised, on the screen it applies to.
@MainActor
final class GestureBadge {
    private var window: NSWindow?
    private var hide: Task<Void, Never>?

    func show(_ gesture: HandGesture, on display: Display, saying text: String? = nil) {
        hide?.cancel()
        window?.orderOut(nil)
        let size = 132.0, f = display.screen.frame
        let w = NSWindow(contentRect: CGRect(x: f.midX - size / 2, y: f.minY + f.height * 0.15, width: size, height: size),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: VStack(spacing: 10) {
                Image(systemName: gesture.symbol).font(.system(size: 40, weight: .semibold)).opacity(text == nil ? 1 : 0.4)
                Text(text ?? gesture.name).font(.system(size: 13, weight: .medium, design: .rounded)).multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(8)
            .frame(width: size, height: size)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24)))
        w.orderFrontRegardless()
        window = w
        hide = Task {
            try? await Task.sleep(for: .milliseconds(text == nil ? 900 : 1900))
            guard !Task.isCancelled else { return }
            w.orderOut(nil)
        }
    }
}
