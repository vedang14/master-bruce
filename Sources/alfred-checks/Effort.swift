import AlfredCore
import Foundation

/// The same recorded gestures, seen by a slower camera: in dim light a webcam sent 20 pictures a second instead of 30, and
/// people had to repeat themselves, which full-speed recordings cannot show.
struct Recorded: Decodable {
    struct Want: Decodable { let at: Double; let gesture: HandGesture }
    let name: String, frames: [HandFrame], want: [Want]
    let faces: [FacePlace?]     // empty if not recorded
    let swipes: Bool            // whether the swipes in it are known to be deliberate
    let mayMiss, mayAdd: Int?
    var maybe: [Want]? = nil    // the hand going back, or a gesture: cannot be told from the recording, so it does not count
    let never: [[Double]]?      // from and to: nothing at all may be recognised in between
}

struct Effort { var missed: [String: Int] = [:], wanted: [String: Int] = [:], extra: [String: Int] = [:], never = 0
    var misses: Int { missed.values.reduce(0, +) }
    var all: Int { wanted.values.reduce(0, +) }
    var extras: Int { extra.values.reduce(0, +) }
    static func + (a: Effort, b: Effort) -> Effort { Effort(missed: a.missed.merging(b.missed, uniquingKeysWith: +), wanted: a.wanted.merging(b.wanted, uniquingKeysWith: +), extra: a.extra.merging(b.extra, uniquingKeysWith: +), never: a.never + b.never) }
    var text: String { "missed \(misses) of \(all) \(missed.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }), extra \(extras) \(extra.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }), in forbidden moments \(never)" }
}

/// `keep` says which pictures arrive: number and time.
func effort(_ one: Recorded, keep: (Int, Double) -> Bool) -> Effort {
    let r = GestureRecognizer()
    var e = Effort(), got: [(at: Double, gesture: HandGesture)] = [], last = one.frames[0].time, n = 0
    for (i, f) in one.frames.enumerated() {
        for t in stride(from: last + 0.034, to: min(f.time - 0.02, last + 2), by: 0.034) { n += 1; if keep(n, t) { _ = r.update(at: t, []) } }
        last = f.time; n += 1
        // At rest a hand is looked at ten times a second anyway; what gets lost are pictures of a moving one.
        guard i > 0 && f.time - one.frames[i - 1].time > 0.09 || keep(n, f.time) else { continue }
        if let g = r.update(at: f.time, [f], face: one.faces.isEmpty ? nil : one.faces[i]) { got.append((f.time, g)) }
    }
    e.never = got.filter { g in one.never?.contains { $0[0] < g.at && g.at < $0[1] } ?? false }.count
    if !one.swipes { got.removeAll { $0.gesture == .swipeLeft || $0.gesture == .swipeRight } }
    for w in one.want {
        e.wanted[w.gesture.rawValue, default: 0] += 1
        if let i = got.firstIndex(where: { $0.gesture == w.gesture && abs($0.at - w.at) < 0.7 }) { got.remove(at: i) } else { e.missed[w.gesture.rawValue, default: 0] += 1; if CommandLine.arguments.contains("list") { print("      missed", String(format: "%.2f", w.at - one.frames[0].time), w.gesture.rawValue) } }
    }
    if CommandLine.arguments.contains("list") { let t0 = one.frames[0].time; print("     ", one.name, "extra", got.map { String(format: "%.2f ", $0.at - t0) + $0.gesture.rawValue }) }
    got.removeAll { g in one.maybe?.contains { $0.gesture == g.gesture && abs($0.at - g.at) < 0.7 } ?? false }
    for g in got { e.extra[g.gesture.rawValue, default: 0] += 1 }
    return e
}

func checkEffort(_ all: [Recorded], report: Bool = false) {
    // The last number: how much of it may be missed. One flick cut off at the start of a recording accounts for 3 to 4% of the slower two.
    let ways: [(String, Int, (Int, Int) -> Bool, Double)] = [("30 pictures a second", 1, { _, _ in true }, 0.01), ("20 a second (dim light)", 3, { n, p in n % 3 != p }, 0.11), ("15 a second (dark)", 2, { n, p in n % 2 != p }, 0.15)]
    for (name, phases, keep, limit) in ways {
        var sum = Effort()
        for p in 0..<phases { if CommandLine.arguments.contains("list") { print("  phase", p) }; for one in all { let e = effort(one) { n, _ in keep(n, p) }; if report, p == 0 { print("   ", one.name + ":", e.text) }; sum = sum + e } }
        check(Double(sum.misses) <= limit * Double(sum.all) && sum.never == 0, "\(name): \(sum.text)")
    }
}
