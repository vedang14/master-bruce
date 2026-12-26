import AppKit
import SwiftUI

/// The small dark pill you talk to. It opens the moment you call and never takes clicks or keyboard focus.
@MainActor
final class Pill {
    struct Step: Identifiable { let id: Int; var text: String; var state: State }
    enum State { case waiting, working, done, failed }
    enum Mood { case listening, thinking, acting }

    final class Model: ObservableObject {
        @Published var open = false
        @Published var mood = Mood.listening
        @Published var text = ""
        @Published var steps: [Step] = []
        @Published var answer: String?
        @Published var message: String?     // something went wrong
        @Published var kept = false          // stays until you turn it off
        @Published var dozing = false        // only the eye, until you speak to it
        var still = false                   // for a picture
        var level = 0.0 { didSet { heard?(level) } } // read on every drawn frame, so not published
        var heard: ((Double) -> Void)?
    }

    let model = Model()
    /// Goes back to listening instead of closing.
    var stays = false
    private var closing: Task<Void, Never>?
    private lazy var window: NSPanel = {
        let w = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 760, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: PillView(model: model))
        return w
    }()

    /// Builds everything ahead of time.
    func prepare() { window.contentView?.layoutSubtreeIfNeeded() }

    func open(on display: Display?) {
        closing?.cancel()
        isWaiting = false
        model.mood = .listening
        model.text = ""
        model.steps = []
        model.message = nil
        model.answer = nil
        model.level = 0
        model.dozing = false
        if let f = display?.screen.visibleFrame { window.setFrameOrigin(CGPoint(x: f.midX - 380, y: f.minY + 14)) }
        window.orderFrontRegardless()
        withAnimation(.spring(duration: 0.28, bounce: 0.3)) { model.open = true }
    }

    func hear(_ text: String) {
        closing?.cancel()
        withAnimation(.snappy(duration: 0.18)) { model.text = text; model.mood = .listening; model.steps = []; model.message = nil; model.answer = nil } }
    func think() { withAnimation(.snappy(duration: 0.2)) { model.mood = .thinking } }
    func level(_ l: Double) { model.level += (l - model.level) * (l > model.level ? 0.6 : 0.25) }
    func plan(_ texts: [String]) {
        withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
            model.mood = .acting
            model.steps = texts.enumerated().map { Step(id: $0.offset, text: $0.element, state: .waiting) }
        }
    }
    func step(_ i: Int, _ state: State, _ text: String? = nil) {
        withAnimation(.snappy(duration: 0.2)) {
            model.steps[i].state = state
            if let text { model.steps[i].text = text }
        }
    }
    func doze(_ on: Bool) {
        guard on != model.dozing else { return }
        closing?.cancel()
        withAnimation(.spring(duration: 0.4, bounce: 0.15)) { model.dozing = on; if on { clear() } }
    }
    private func clear() { model.mood = .listening; model.text = ""; model.steps = []; model.message = nil; model.answer = nil }

    /// Something has to be fetched first.
    func wait(_ text: String) {
        closing?.cancel()
        withAnimation(.snappy(duration: 0.2)) { model.message = text }
        isWaiting = true
    }
    private(set) var isWaiting = false

    /// Shown while dozing, and gone again: it was probably not meant for Alfred.
    func hint(_ text: String) {
        withAnimation(.snappy(duration: 0.2)) { model.message = text }
        close(after: 1.6)
    }

    /// A word about itself, for a moment.
    func say(_ text: String) {
        withAnimation(.snappy(duration: 0.2)) { model.message = text }
        close(after: 2.4)
    }

    func fail(_ text: String) {
        withAnimation(.snappy(duration: 0.2)) { model.mood = .acting; model.steps = []; model.message = text }
        close(after: 4.5)
    }

    /// Grows as the answer comes in.
    func answer(_ text: String) {
        closing?.cancel()
        withAnimation(.snappy(duration: 0.25)) { model.mood = .acting; model.steps = []; model.message = nil; model.answer = text }
    }

    func close(after seconds: Double = 0) {
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if stays { withAnimation(.snappy(duration: 0.25)) { clear() }; return }
            withAnimation(.easeIn(duration: 0.16)) { model.open = false }
            try? await Task.sleep(for: .seconds(0.2))
            if !Task.isCancelled { window.orderOut(nil) }
        }
    }
}

struct PillView: View {
    @ObservedObject var model: Pill.Model

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if model.open {
                content
                    .padding(.leading, 8)
                    .padding(.trailing, model.dozing ? 8 : 17)
                    .padding(.vertical, 8)
                    .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Livery.ink.opacity(0.97)) }
                    // A hairline, gold while he is told to stay.
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(model.kept && !model.dozing ? AnyShapeStyle(Livery.metal) : AnyShapeStyle(.white.opacity(0.1)), lineWidth: model.kept && !model.dozing ? 0.75 : 0.5)
                    }
                    .opacity(model.dozing ? 0.75 : 1)
                    .scaleEffect(model.dozing ? 0.85 : 1, anchor: .bottom)
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                    .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, 26)
        .frame(width: 760, height: 200)
        .environment(\.colorScheme, .dark)
    }

    private var done: Bool { !model.steps.isEmpty && model.steps.allSatisfy { $0.state == .done } }
    /// What Alfred says is set in a serif, what you say in the plain system face.
    private static let his = Font.system(size: 14.5, design: .serif)

    private var content: some View {
        HStack(spacing: 11) {
            Group {
                // Nothing moves while he rests.
                if model.dozing { Emblem(line: 0.045) } else if model.still { Eye(look: model.mood == .thinking ? CGSize(width: 0.8, height: -0.5) : .zero, size: 1 + model.level * 0.4) }
                else { LivingEye(model: model, thinking: model.mood == .thinking) }
            }
                .frame(width: 24, height: 24)
                // A small bow when the work is done.
                .keyframeAnimator(initialValue: 0.0, trigger: done) { v, bow in v.offset(y: bow * 2).scaleEffect(y: 1 - bow * 0.08, anchor: .bottom) } keyframes: { _ in
                    CubicKeyframe(done ? 1 : 0, duration: 0.16)
                    CubicKeyframe(0, duration: 0.3)
                }
            if model.dozing { EmptyView() } else if let message = model.message {
                Text(message).font(Self.his).foregroundStyle(Livery.ivory.opacity(0.95)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else if let answer = model.answer {
                VStack(alignment: .leading, spacing: 4) {
                    if !model.text.isEmpty { Text(model.text).font(.system(size: 11.5)).foregroundStyle(Livery.ivory.opacity(0.45)).lineLimit(1) }
                    Text(answer).font(Self.his).foregroundStyle(Livery.ivory).lineLimit(5).lineSpacing(3).frame(width: min(520, 60 + CGFloat(answer.count) * 8), alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 3)
            } else if !model.steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    // What it heard stays in view next to what it did.
                    if !model.text.isEmpty { Text("“\(model.text)”").font(.system(size: 11.5)).foregroundStyle(Livery.ivory.opacity(0.45)).lineLimit(1) }
                    HStack(spacing: 14) { ForEach(model.steps) { StepView(step: $0) } }.font(Self.his)
                }
            } else if model.text.isEmpty {
                TimelineView(.animation) { t in Wave(level: model.level, time: t.date.timeIntervalSinceReferenceDate) }
                    .frame(width: 46, height: 18)
            } else {
                Text(model.text).foregroundStyle(Livery.ivory.opacity(model.mood == .thinking ? 0.55 : 1)).lineLimit(1).truncationMode(.head)
            }
        }
        .font(.system(size: 14))
        .frame(maxWidth: 620)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// The eye, alive. It is moved by the part of macOS that draws the screen, so it flows even while Alfred is busy.
private struct LivingEye: NSViewRepresentable {
    let model: Pill.Model
    let thinking: Bool
    func makeNSView(context: Context) -> EyeView { let v = EyeView(); model.heard = { [weak v] in v?.open($0) }; return v }
    func updateNSView(_ v: EyeView, context: Context) { v.think(thinking) }
}

final class EyeView: NSView {
    private let ring = CAGradientLayer(), gaze = CALayer(), pearl = CAGradientLayer(), glint = CALayer()
    private var thinking = false
    private static let d = 24.0, e = 9.4

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let d = Self.d, e = Self.e, whole = CGRect(x: 0, y: 0, width: d, height: d)
        ring.frame = whole
        ring.colors = [CGColor(red: 0.93, green: 0.86, blue: 0.72, alpha: 1), CGColor(red: 0.80, green: 0.69, blue: 0.51, alpha: 1), CGColor(red: 0.52, green: 0.43, blue: 0.29, alpha: 1)]
        ring.startPoint = CGPoint(x: 0, y: 1); ring.endPoint = CGPoint(x: 1, y: 0)
        let line = CAShapeLayer()
        line.path = CGPath(ellipseIn: whole.insetBy(dx: 0.6, dy: 0.6), transform: nil)
        line.fillColor = nil; line.strokeColor = .white; line.lineWidth = 1.2
        ring.mask = line
        gaze.frame = whole
        pearl.frame = CGRect(x: (d - e) / 2, y: (d - e) / 2, width: e, height: e)
        pearl.cornerRadius = e / 2
        pearl.colors = [CGColor(red: 0.85, green: 0.82, blue: 0.76, alpha: 1), CGColor(red: 0.98, green: 0.965, blue: 0.93, alpha: 1)]
        glint.frame = CGRect(x: e * 0.54, y: e * 0.54, width: e * 0.26, height: e * 0.26)
        glint.cornerRadius = e * 0.13
        glint.backgroundColor = CGColor(red: 0.05, green: 0.049, blue: 0.052, alpha: 1)
        pearl.addSublayer(glint); gaze.addSublayer(pearl)
        layer?.addSublayer(ring); layer?.addSublayer(gaze)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeBackingProperties() {
        let s = window?.backingScaleFactor ?? 2
        for l in [ring, gaze, pearl, glint, ring.mask!] { l.contentsScale = s }
    }

    /// Where it is looking at this moment.
    var gazing: CGPoint { gaze.presentation()?.position ?? gaze.position }

    /// Wider as you speak.
    func open(_ level: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.14)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        pearl.transform = CATransform3DMakeScale(1 + level * 0.4, 1 + level * 0.4, 1)
        CATransaction.commit()
    }

    /// A slow wandering look: up to one side, a pause as if weighing something, across, a pause, and back. Never a hard turn.
    func think(_ on: Bool) {
        guard on != thinking else { return }
        thinking = on
        let at = gaze.presentation()?.position ?? gaze.position, home = CGPoint(x: Self.d / 2, y: Self.d / 2)
        gaze.removeAllAnimations()
        gaze.position = home
        guard on else {
            let back = CASpringAnimation(keyPath: "position")
            back.fromValue = at; back.toValue = home
            back.mass = 1; back.stiffness = 90; back.damping = 17; back.duration = back.settlingDuration
            gaze.add(back, forKey: "home")
            return
        }
        let (keys, times) = Self.wander(from: CGPoint(x: at.x - home.x, y: at.y - home.y))
        let first = CAKeyframeAnimation(keyPath: "position")
        first.values = keys.map { NSValue(point: CGPoint(x: home.x + $0.x, y: home.y + $0.y)) }
        first.keyTimes = times.map { NSNumber(value: $0) }
        first.duration = Self.round
        let (more, moreTimes) = Self.wander(from: nil)
        let on = CAKeyframeAnimation(keyPath: "position")
        on.values = more.map { NSValue(point: CGPoint(x: home.x + $0.x, y: home.y + $0.y)) }
        on.keyTimes = moreTimes.map { NSNumber(value: $0) }
        on.duration = Self.round; on.repeatCount = .infinity
        on.beginTime = gaze.convertTime(CACurrentMediaTime(), from: nil) + Self.round
        gaze.add(first, forKey: "first"); gaze.add(on, forKey: "wander")
    }

    static let round = 3.6
    /// Where it looks over one round, in points from the middle. The first round sets out from where the eye is.
    static func wander(from start: CGPoint?) -> ([CGPoint], [Double]) {
        // Each look: until when it moves there, until when it rests.
        let looks: [(to: CGPoint, there: Double, rest: Double)] = [(CGPoint(x: 4.6, y: 3.4), 0.22, 0.33), (CGPoint(x: -4.8, y: 2.8), 0.55, 0.66), (CGPoint(x: 0.4, y: -3.0), 0.84, 0.9), (CGPoint(x: 1.6, y: -1.8), 1, 1)]
        var points: [CGPoint] = [], times: [Double] = [], from = start ?? looks.last!.to, began = 0.0
        for l in looks {
            // Along a gentle arc, slow at both ends; it drifts a little while it rests, as real eyes do.
            let n = 24, dx = l.to.x - from.x, dy = l.to.y - from.y
            for i in 0..<n {
                let t = Double(i) / Double(n), k = t * t * t * (t * (6 * t - 15) + 10), bend = sin(.pi * k) * 0.14
                points.append(CGPoint(x: from.x + dx * k - dy * bend, y: from.y + dy * k + dx * bend))
                times.append(began + (l.there - began) * t)
            }
            points.append(l.to); times.append(l.there)
            if l.rest > l.there { from = CGPoint(x: l.to.x * 0.94, y: l.to.y * 0.96) } else { from = l.to }
            began = l.rest
        }
        if times.last! < 1 { points.append(from); times.append(1) }
        return (points, times)
    }
}

private struct Wave: View {
    let level: Double, time: Double
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                let middle = 1 - abs(Double(i) - 3) / 4.5
                let wobble = 0.55 + 0.45 * sin(time * 9 + Double(i) * 1.7) * cos(time * 4.3 + Double(i))
                Capsule().fill(Livery.ivory.opacity(0.9)).frame(width: 2, height: 2 + 16 * level * middle * wobble)
            }
        }
    }
}

private struct StepView: View {
    let step: Pill.Step
    var body: some View {
        HStack(spacing: 7) {
            Group {
                switch step.state {
                case .waiting: Circle().strokeBorder(Livery.ivory.opacity(0.35), lineWidth: 1).padding(1)
                case .working: Circle().fill(Livery.gold).padding(3.5)
                case .done: Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Livery.gold)
                case .failed: Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Livery.claret)
                }
            }
            .frame(width: 13, height: 13)
            Text(step.text).foregroundStyle(Livery.ivory.opacity(step.state == .waiting ? 0.5 : 1)).lineLimit(1)
        }
    }
}
