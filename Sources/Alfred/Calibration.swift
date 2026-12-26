import AVFoundation
import AlfredCore
import SwiftUI

/// Runs the "look at the dot" routine on every screen, twice.
@MainActor
final class Calibration: ObservableObject {
    enum Phase: Equatable {
        case intro
        case looking(screen: String)
        case fitting
        case done([Score])
        case failed(String)
    }
    struct Score: Equatable, Identifiable {
        let id: String
        let name: String
        let accuracy: Double
    }

    static let inset = 50.0                // dots stay this far from the screen edge

    @Published var phase = Phase.intro
    @Published var dot = CGPoint.zero      // -1...1 on the active screen
    @Published var collecting = false
    @Published var faceVisible = false
    @Published var cameraTooHigh = false   // no room in the picture for a raised hand
    @Published var progress = 0.0

    let displays: [Display]
    let home: String                       // screen showing the instructions
    let session: AVCaptureSession
    private let cameraName: String
    private let finish: (CalibrationResult?) -> Void

    private var windows: [NSWindow] = []
    private var keyMonitor: Any?
    private var routine: Task<Void, Never>?
    private var pass = 0
    private var samples: [Sample] = []
    private var framesSeen: [String: Int] = [:]
    private var result: CalibrationResult?

    private static let dots = CalibrationDots.passes

    init(displays: [Display], session: AVCaptureSession, cameraName: String, finish: @escaping (CalibrationResult?) -> Void) {
        self.displays = displays
        self.session = session
        self.cameraName = cameraName
        self.finish = finish
        let cursor = Pointer.location
        home = (displays.first { $0.bounds.contains(cursor) } ?? displays[0]).id
    }

    func open() {
        for display in displays {
            let w = OverlayWindow(contentRect: display.screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.backgroundColor = .black
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: CalibrationView(model: self, screen: display.id))
            w.setFrame(display.screen.frame, display: true)
            w.orderFrontRegardless()
            if display.id == home { w.makeKey() }
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 53: self.close(with: nil)                 // Esc
            case 36, 49, 76: self.primaryAction()          // Return, Space, Enter
            default: break
            }
            return nil
        }
    }

    func primaryAction() {
        switch phase {
        case .intro where faceVisible, .failed: begin()
        case .done: close(with: result)
        default: break
        }
    }

    func begin() {
        routine?.cancel()
        samples = []
        framesSeen = [:]
        result = nil
        progress = 0
        routine = Task { await run() }
    }

    func close(with result: CalibrationResult?) {
        routine?.cancel()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NSCursor.setHiddenUntilMouseMoves(false)
        windows.forEach { $0.orderOut(nil) }
        windows = []
        finish(result)
    }

    func receive(_ features: [Double]?) {
        if faceVisible != (features != nil) { faceVisible = features != nil }
        if phase == .intro, let height = features?[Feature.faceY.rawValue] {
            let high = height < (cameraTooHigh ? 0.45 : 0.4)
            if high != cameraTooHigh { cameraTooHigh = high }
        }
        guard collecting, case .looking(let screen) = phase else { return }
        framesSeen[screen, default: 0] += 1
        if let features { samples.append(Sample(screen: screen, pass: pass, features: features, dot: [dot.x, dot.y])) }
    }

    private func run() async {
        NSCursor.setHiddenUntilMouseMoves(true)
        let total = Double(displays.count * Self.dots.joined().count)
        var shown = 0.0
        for (index, dots) in Self.dots.enumerated() {
            pass = index
            for display in displays {
                for (i, spot) in dots.enumerated() {
                    collecting = false
                    if i == 0 {
                        dot = spot
                        phase = .looking(screen: display.id)
                    } else {
                        withAnimation(.easeInOut(duration: 0.3)) { dot = spot }
                    }
                    // Time for the eyes to arrive before any frame counts; longer when changing screens.
                    guard await pause(i == 0 ? 1.8 : 0.7) else { return }
                    collecting = true
                    guard await pause(0.65) else { return }
                    collecting = false
                    shown += 1
                    progress = shown / total
                }
            }
        }

        phase = .fitting
        for display in displays {
            let got = samples.filter { $0.screen == display.id }.count, seen = framesSeen[display.id] ?? 0
            if seen == 0 { phase = .failed("The camera stopped sending video. Check that it is connected."); return }
            if Double(got) < Double(seen) * 0.5 {
                phase = .failed("The camera lost your face while you looked at \(display.name). "
                    + "Try more light on your face, or angle the camera slightly toward that side.")
                return
            }
        }
        let samples = samples, camera = cameraName
        let fitted = await Task.detached { CalibrationResult(samples: samples, camera: camera) }.value
        guard !Task.isCancelled else { return }
        guard let fitted else { phase = .failed("There was not enough data to learn from."); return }
        result = fitted
        showScores()
    }

    private func showScores() {
        guard let result else { return }
        phase = .done(displays.map {
            Score(id: $0.id, name: $0.name, accuracy: result.accuracy[$0.id] ?? 0)
        })
        NSApp.activate(ignoringOtherApps: true)
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private struct CalibrationView: View {
    @ObservedObject var model: Calibration
    let screen: String

    var body: some View {
        ZStack {
            Color(white: isActive ? 0.13 : 0.04)
            switch model.phase {
            case .looking(let active):
                if active == screen { target }
            case .intro: if isHome { intro }
            case .fitting: if isHome { ProgressView().controlSize(.large) }
            case .done(let scores): if isHome { done(scores) }
            case .failed(let reason): if isHome { failed(reason) }
            }
        }
        .animation(.easeOut(duration: 0.2), value: isActive)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var isHome: Bool { model.home == screen }
    private var isActive: Bool {
        switch model.phase {
        case .looking(let active): return active == screen
        default: return isHome
        }
    }

    private var target: some View {
        GeometryReader { g in
            let inset = Calibration.inset
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 3).frame(width: 56, height: 56)
                Circle().trim(from: 0, to: model.progress).stroke(Color.accentColor, lineWidth: 3)
                    .rotationEffect(.degrees(-90)).frame(width: 56, height: 56)
                Circle().fill(.white).frame(width: model.collecting ? 14 : 24, height: model.collecting ? 14 : 24)
                    .animation(.easeInOut(duration: 0.25), value: model.collecting)
            }
            .position(x: g.size.width / 2 + model.dot.x * (g.size.width / 2 - inset),
                      y: g.size.height / 2 + model.dot.y * (g.size.height / 2 - inset))
        }
    }

    private var intro: some View {
        card {
            Preview(session: model.session)
                .frame(width: 320, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Label(model.faceVisible ? "I can see you" : "Looking for your face…",
                  systemImage: model.faceVisible ? "checkmark.circle.fill" : "face.dashed")
                .foregroundStyle(model.faceVisible ? .green : .secondary)
            if model.cameraTooHigh {
                Text("Tilt the camera down until this message goes away. That leaves room for your hand, so gestures work without reaching up.")
                    .foregroundStyle(.orange)
            }
            Text("Follow the dot").font(.largeTitle.bold())
            Text("Look at the dot as it moves across your \(model.displays.count) screens, twice. "
                + "Sit and move the way you normally do. It takes about a minute and a half.")
                .foregroundStyle(.secondary)
            Button("Start") { model.begin() }.buttonStyle(.borderedProminent).disabled(!model.faceVisible)
            hint("Return to start, Esc to cancel. Video never leaves this Mac and is never saved.")
        }
    }

    private func done(_ scores: [Calibration.Score]) -> some View {
        let weakest = scores.min { $0.accuracy < $1.accuracy }
        return card {
            Text(weakest.map { $0.accuracy >= 0.85 } ?? false ? "Ready" : "Usable, but not great").font(.largeTitle.bold())
            Grid(horizontalSpacing: 40, verticalSpacing: 8) {
                ForEach(scores) { s in
                    GridRow {
                        Text(s.name).gridColumnAlignment(.leading)
                        Text(s.accuracy, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            .foregroundStyle(s.accuracy >= 0.85 ? .green : .orange)
                    }
                }
            }
            if let weakest, weakest.accuracy < 0.85 {
                Text("\(weakest.name) is the hardest to tell apart. Turning your head slightly toward it helps, as does more light on your face.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Redo") { model.begin() }
                Button("Use this") { model.primaryAction() }.buttonStyle(.borderedProminent)
            }
            hint("How often a single camera frame was read correctly. Alfred combines several before it moves the pointer.")
        }
    }

    private func failed(_ reason: String) -> some View {
        card {
            Text("That didn't work").font(.largeTitle.bold())
            Text(reason).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { model.close(with: nil) }
                Button("Try again") { model.begin() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 18, content: content)
            .font(.title3)
            .multilineTextAlignment(.center)
            .controlSize(.large)
            .frame(width: 460)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.tertiary)
    }
}

struct Preview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView { PreviewView(session: session) }
    func updateNSView(_ view: NSView, context: Context) {}
}

private final class PreviewView: NSView {
    private let video: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        video = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        video.videoGravity = .resizeAspectFill
        layer?.addSublayer(video)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        video.transform = CATransform3DIdentity
        video.frame = bounds
        video.transform = CATransform3DMakeScale(-1, 1, 1) // like looking in a mirror
    }
}
