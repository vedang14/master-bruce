import Foundation

/// Rough position within one screen, from ridge regression on the face features.
///
/// Webcam gaze is good enough for this in some directions only (left-right on a wide screen, say), so each
/// axis is tested on unseen calibration data and used only if it clearly beats guessing.
/// Units: -1...1 from one edge of the calibration dots to the other.
public struct PositionModel: Codable {
    let center: [Double]
    let scale: [Double]
    let weights: [[Double]]          // [x, y][feature + bias]
    public let error: [Double]       // typical (RMS) error per axis on unseen data
    public let usable: [Bool]        // per axis

    /// `samples` must all be from one screen and carry their dot.
    init?(samples: [Sample]) {
        let labelled = samples.filter { $0.dot?.count == 2 }
        let passes = [0, 1].map { p in labelled.filter { $0.pass == p } }
        guard passes.allSatisfy({ $0.count >= 30 }), let all = Self.fit(labelled) else { return nil }

        var squared = [0.0, 0.0], spread = [0.0, 0.0]
        for (train, test) in [(passes[0], passes[1]), (passes[1], passes[0])] {
            guard let m = Self.fit(train) else { return nil }
            for s in test {
                let p = Self.apply(m, s.features)
                for axis in 0...1 {
                    squared[axis] += pow(p[axis] - s.dot![axis], 2)
                    spread[axis] += pow(s.dot![axis], 2)   // error of always guessing the centre
                }
            }
        }
        (center, scale, weights) = all
        error = squared.map { sqrt($0 / Double(labelled.count)) }
        usable = (0...1).map { squared[$0] < 0.5 * spread[$0] }
    }

    /// nil on an axis that is not reliable enough to use.
    public func predict(_ features: [Double]) -> [Double?] {
        let p = Self.apply((center, scale, weights), features)
        return (0...1).map { usable[$0] ? p[$0] : nil }
    }

    private typealias Fit = (center: [Double], scale: [Double], weights: [[Double]])

    private static func apply(_ m: Fit, _ f: [Double]) -> [Double] {
        m.weights.map { w in
            let sum = f.indices.reduce(w[f.count]) { $0 + w[$1] * (f[$1] - m.center[$1]) / m.scale[$1] }
            return min(1, max(-1, sum))
        }
    }

    private static func fit(_ s: [Sample]) -> Fit? {
        let dims = Feature.allCases.count, n = Double(s.count)
        let center = (0..<dims).map { d in s.reduce(0) { $0 + $1.features[d] } / n }
        let scale = (0..<dims).map { d in
            max(sqrt(s.reduce(0) { $0 + pow($1.features[d] - center[d], 2) } / n), Feature(rawValue: d)!.minScale)
        }
        // Normal equations: (X'X + ridge) w = X'y, with both axes as right-hand sides.
        var a = [[Double]](repeating: [Double](repeating: 0, count: dims + 3), count: dims + 1)
        for sample in s {
            let x = (0..<dims).map { (sample.features[$0] - center[$0]) / scale[$0] } + [1]
            for i in 0...dims {
                for j in 0...dims { a[i][j] += x[i] * x[j] }
                a[i][dims + 1] += x[i] * sample.dot![0]
                a[i][dims + 2] += x[i] * sample.dot![1]
            }
        }
        for i in 0..<dims { a[i][i] += 0.1 * n }
        for i in 0...dims {
            let pivot = (i...dims).max { abs(a[$0][i]) < abs(a[$1][i]) }!
            a.swapAt(i, pivot)
            guard abs(a[i][i]) > 1e-9 else { return nil }
            for r in 0...dims where r != i {
                let k = a[r][i] / a[i][i]
                for c in i..<(dims + 3) { a[r][c] -= k * a[i][c] }
            }
        }
        return (center, scale, [1, 2].map { rhs in (0...dims).map { a[$0][dims + rhs] / a[$0][$0] } })
    }
}

/// Decides when the pointer should move within a screen: only after your gaze has clearly moved to another
/// part of it and stayed there. Never because the mouse moved.
public final class GazeFollower {
    private let smoothing = 0.2, dwell = 0.25 // seconds
    private var smoothed: [Double?] = [nil, nil]
    private var anchor: [Double?] = [nil, nil]
    private var lastTime: TimeInterval?
    private var movedSince: TimeInterval?

    public init() {}

    public func reset() {
        smoothed = [nil, nil]; anchor = [nil, nil]; lastTime = nil; movedSince = nil
    }

    /// Accept the current gaze as settled, e.g. because you just placed the mouse yourself.
    public func hold() { anchor = smoothed; movedSince = nil }

    /// Returns the new spot (nil on unreliable axes) when the gaze has moved.
    public func update(at time: TimeInterval, spot: [Double?], error: [Double]) -> [Double?]? {
        let blend = lastTime.map { 1 - exp(-(time - $0) / smoothing) } ?? 1
        lastTime = time
        for i in 0...1 {
            guard let v = spot[i] else { smoothed[i] = nil; anchor[i] = nil; continue }
            smoothed[i] = (smoothed[i] ?? v) * (1 - blend) + v * blend
            if anchor[i] == nil { anchor[i] = smoothed[i] }
        }
        let moved = (0...1).contains { i in
            guard let s = smoothed[i], let a = anchor[i] else { return false }
            return abs(s - a) > max(1.5 * error[i], 0.3)
        }
        guard moved else { movedSince = nil; return nil }
        if movedSince == nil { movedSince = time }
        guard time - movedSince! >= dwell else { return nil }
        hold()
        return smoothed
    }
}
