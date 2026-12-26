import Foundation

/// Turns noisy per-frame probabilities into deliberate screen changes.
///
/// It reports a screen only when your gaze *changes* to it. If you push the mouse to another screen
/// yourself while still looking here, nothing pulls it back.
public final class GazeSwitcher {
    public var dwell: TimeInterval
    public private(set) var current: String?

    private let threshold: Double
    private let smoothing = 0.08 // seconds
    private var smoothed: [String: Double] = [:]
    private var lastTime: TimeInterval?
    private var candidate: (screen: String, since: TimeInterval)?
    private let backLevel = 0.95, backFor = 8.0, backDwell = 1.5, steady = 1.0
    private var clearSince: TimeInterval?
    private var left: (screen: String, at: TimeInterval)?

    public init(dwell: TimeInterval, threshold: Double = 0.7) { self.dwell = dwell; self.threshold = threshold }

    public func reset() {
        current = nil
        forgetCandidate()
    }

    /// Returns the new screen at the moment the gaze settles on it.
    public func update(at time: TimeInterval, probabilities: [String: Double]?) -> String? {
        guard let p = probabilities else { forgetCandidate(); return nil }

        let blend = lastTime.map { 1 - exp(-(time - $0) / smoothing) } ?? 1
        lastTime = time
        for (screen, value) in p { smoothed[screen] = (smoothed[screen] ?? value) * (1 - blend) + value * blend }

        guard let best = smoothed.max(by: { $0.value < $1.value }), best.value >= threshold, best.key != current else {
            candidate = nil
            clearSince = nil
            return nil
        }
        if candidate?.screen != best.key { candidate = (best.key, time); clearSince = nil }
        if best.value < backLevel { clearSince = nil } else if clearSince == nil { clearSince = time }

        // Looking near the edge between two screens, the evidence wavers and the pointer would flicker between them.
        // So going straight back to the screen you just left takes clear evidence, or a steady look.
        let held = time - candidate!.since
        let settled = justLeft(best.key, time)
            ? held >= steady || clearSince.map { time - $0 >= dwell * backDwell } ?? false
            : held >= dwell
        guard settled else { return nil }
        if let current { left = (current, time) }
        current = best.key
        candidate = nil
        clearSince = nil
        return best.key
    }

    private func justLeft(_ screen: String, _ time: TimeInterval) -> Bool {
        left.map { $0.screen == screen && time - $0.at < backFor } ?? false
    }

    private func forgetCandidate() {
        candidate = nil
        clearSince = nil
        smoothed = [:]
        lastTime = nil
    }
}

/// Saves power: finding a face is most of the work, so do it rarely while you keep looking at the same screen
/// and at every camera frame once you might be looking at another.
public struct FacePacer {
    static let idleGap = 0.12, alertFor = 0.3, alertLimit = 0.8, handGap = 0.4 // seconds
    private var last = -Double.infinity
    private var alertUntil = -Double.infinity
    private var alertSince: TimeInterval?

    public init() {}

    /// `hand`: one is moving. The screen stays the same until it is done, so the face can wait.
    public func isDue(at now: TimeInterval, hand: Bool = false) -> Bool { hand ? now - last >= Self.handGap : now < alertUntil || now - last >= Self.idleGap }
    public mutating func checked(at now: TimeInterval) { last = now }

    /// `changing`: this reading hints at another screen. A real switch is over well within the limit; a gaze
    /// resting on the border between two screens would otherwise keep this at full speed for good.
    public mutating func read(at now: TimeInterval, changing: Bool) {
        guard changing else { alertSince = nil; return }
        if alertSince == nil { alertSince = now }
        if now - alertSince! < Self.alertLimit { alertUntil = now + Self.alertFor }
    }

    public static func hintsAtChange(_ p: [String: Double]?, current: String?) -> Bool {
        guard let best = p?.max(by: { $0.value < $1.value }) else { return false }
        return best.key != current
    }
}
