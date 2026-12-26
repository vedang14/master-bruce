import Foundation

public struct Sample: Codable {
    public let screen: String   // display UUID
    public let pass: Int        // 0 or 1: calibration runs twice so accuracy is measured on unseen data
    public let features: [Double]
    public let dot: [Double]?   // where the dot was, -1...1; missing in calibrations made before version 0.2
    public init(screen: String, pass: Int, features: [Double], dot: [Double]? = nil) {
        self.screen = screen; self.pass = pass; self.features = features; self.dot = dot
    }

    /// A file from elsewhere, or a damaged one, must not bring the app down.
    public var isSound: Bool { features.count == Feature.allCases.count && features.allSatisfy(\.isFinite) }

    /// Drops frames that would teach the wrong thing: blinks (which look like looking down at the laptop)
    /// and frames where the head was still turning toward the dot.
    static func cleaned(_ samples: [Sample]) -> [Sample] {
        func median(_ s: [Sample], _ f: Feature) -> Double { s.map { $0.features[f.rawValue] }.sorted()[s.count / 2] }
        let groups = Dictionary(grouping: samples) { "\($0.screen) \($0.pass) \($0.dot ?? [])" }
        let typical = groups.compactMapValues { g in
            g[0].dot == nil ? nil : (open: median(g, .eyeOpen), yaw: median(g, .yaw), nose: median(g, .noseX))
        }
        return samples.filter { s in
            guard let t = typical["\(s.screen) \(s.pass) \(s.dot ?? [])"] else { return true }
            return s.features[Feature.eyeOpen.rawValue] > 0.7 * t.open
                && abs(s.features[Feature.yaw.rawValue] - t.yaw) < 0.2
                && abs(s.features[Feature.noseX.rawValue] - t.nose) < 0.1
        }
    }
}

/// Multinomial logistic regression from face features to "which screen".
///
/// Not a Gaussian model or nearest mean: the ultrawide spans a much larger angle than the portrait
/// monitor beside it, so the midpoint between screen centres falls well inside the ultrawide.
/// Logistic regression puts the boundary where the samples actually separate.
public struct GazeModel: Codable {
    public let screens: [String]
    let center: [Double]
    let scale: [Double]
    let weights: [[Double]]      // [screen][feature + bias]
    let gatePoints: [[Double]]
    public var gateLimit: Double
    var isSound: Bool {
        let n = Feature.allCases.count
        return screens.count >= 2 && center.count == n && scale.count == n && weights.count == screens.count && weights.allSatisfy { $0.count == n + 1 } && !gatePoints.isEmpty && gatePoints.allSatisfy { $0.count == Feature.gate.count }
    }

    /// `clicks` are moments when you clicked on a screen, and so were looking at it. Thirty per screen count as
    /// much as that screen's whole calibration.
    public init?(samples calibration: [Sample], clicks: [Sample] = [], gateLimit: Double = .infinity) {
        let known = Set(calibration.map(\.screen)), clicks = clicks.filter { known.contains($0.screen) }
        let samples = calibration + clicks
        let names = Array(Set(samples.map(\.screen))).sorted()
        guard names.count >= 2 else { return nil }
        let dims = Feature.allCases.count, n = Double(samples.count)

        let center = (0..<dims).map { d in samples.reduce(0) { $0 + $1.features[d] } / n }
        let scale = (0..<dims).map { d -> Double in
            let variance = samples.reduce(0) { $0 + pow($1.features[d] - center[d], 2) } / n
            return max(sqrt(variance), Feature(rawValue: d)!.minScale)
        }
        let x = samples.map { s in (0..<dims).map { (s.features[$0] - center[$0]) / scale[$0] } + [1] }
        let y = samples.map { names.firstIndex(of: $0.screen)! }
        // Screens count equally even if the face was lost for part of one of them.
        let counts = names.indices.map { k in Double(y.filter { $0 == k }.count) }
        let clicked = names.map { n in Double(clicks.filter { $0.screen == n }.count) }
        let sampleWeight = y.indices.map { i -> Double in
            let k = y[i], share = clicked[k] == 0 ? 0 : 0.5 * min(clicked[k] / 30, 1)
            let own = i < calibration.count ? (1 - share) / (counts[k] - clicked[k]) : share / clicked[k]
            return own / Double(names.count)
        }

        // Convex problem: full-batch gradient descent with momentum is enough and deterministic.
        var w = names.map { _ in [Double](repeating: 0, count: dims + 1) }
        var velocity = w
        let l2 = 0.002, rate = 0.3, momentum = 0.9
        for _ in 0..<600 {
            var grad = w.map { row in row.enumerated().map { $0.offset < dims ? l2 * $0.element : 0 } }
            for i in x.indices {
                let p = Self.softmax(w.map { Self.dot($0, x[i]) })
                for k in names.indices {
                    let error = (p[k] - (y[i] == k ? 1 : 0)) * sampleWeight[i]
                    for d in 0...dims { grad[k][d] += error * x[i][d] }
                }
            }
            for k in names.indices {
                for d in 0...dims {
                    velocity[k][d] = momentum * velocity[k][d] - rate * grad[k][d]
                    w[k][d] += velocity[k][d]
                }
            }
        }

        self.screens = names
        self.center = center
        self.scale = scale
        self.weights = w
        self.gatePoints = x.map { row in Feature.gate.map { row[$0.rawValue] } }
        self.gateLimit = gateLimit
    }

    /// Probability per screen, or nil when the head pose is unlike anything seen in calibration
    /// (phone in hand, talking to someone).
    public func predict(_ features: [Double]) -> [String: Double]? {
        guard gateDistance(features) <= gateLimit else { return nil }
        let p = Self.softmax(weights.map { Self.dot($0, standardise(features)) })
        return Dictionary(uniqueKeysWithValues: zip(screens, p))
    }

    func gateDistance(_ features: [Double]) -> Double {
        let x = standardise(features)
        let g = Feature.gate.map { x[$0.rawValue] }
        var best = Double.infinity
        for q in gatePoints {
            var d = 0.0
            for i in g.indices { d += (g[i] - q[i]) * (g[i] - q[i]) }
            best = min(best, d)
        }
        return sqrt(best)
    }

    private func standardise(_ f: [Double]) -> [Double] {
        f.indices.map { (f[$0] - center[$0]) / scale[$0] } + [1]
    }
    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in a.indices { s += a[i] * b[i] }
        return s
    }
    private static func softmax(_ z: [Double]) -> [Double] {
        let top = z.max() ?? 0
        let e = z.map { exp($0 - top) }
        let sum = e.reduce(0, +)
        return e.map { $0 / sum }
    }
}

/// Where the dot goes in each calibration pass, -1...1 with y pointing down. Different spots in each pass, so the
/// accuracy score tests places the model was not trained on. Both passes visit the top and bottom edges: that is
/// where a screen is easiest to confuse with one above or below it.
public enum CalibrationDots {
    public static let passes: [[CGPoint]] = [
        [(0, 0), (-0.5, 0), (-1, -1), (0, -1), (1, -1), (0.5, 0), (1, 1), (0.35, 1), (-0.35, 1), (-1, 1)],
        [(0, 0), (-0.5, -0.5), (-0.6, -1), (0.6, -1), (1, 0), (0.5, 0.5), (0.7, 1), (0, 1), (-0.7, 1), (-1, 0)],
    ].map { $0.map { CGPoint(x: $0.0, y: $0.1) } }
}

public struct CalibrationResult: Codable {
    public private(set) var model: GazeModel
    /// Share of frames classified correctly per screen, trained on one pass and tested on the other.
    public let accuracy: [String: Double]
    public let samples: [Sample]
    public let camera: String
    public let positions: [String: PositionModel]?   // missing in calibrations made before version 0.2
    public var isSound: Bool { !samples.isEmpty && samples.allSatisfy(\.isSound) && model.isSound }

    public init?(samples: [Sample], camera: String) {
        let passes = [0, 1].map { p in samples.filter { $0.pass == p } }
        var hits: [String: Int] = [:], totals: [String: Int] = [:], distances: [Double] = []
        for (train, test) in [(passes[0], passes[1]), (passes[1], passes[0])] {
            guard let m = GazeModel(samples: Sample.cleaned(train)) else { return nil }
            for s in test {
                totals[s.screen, default: 0] += 1
                if m.predict(s.features)?.max(by: { $0.value < $1.value })?.key == s.screen {
                    hits[s.screen, default: 0] += 1
                }
                distances.append(m.gateDistance(s.features))
            }
        }
        guard !distances.isEmpty else { return nil }
        distances.sort()
        let p99 = distances[Int(Double(distances.count - 1) * 0.99)]
        let clean = Sample.cleaned(samples)
        guard let model = GazeModel(samples: clean, gateLimit: max(p99 * 2, 1)) else { return nil }
        self.model = model
        self.accuracy = totals.reduce(into: [:]) { $0[$1.key] = Double(hits[$1.key] ?? 0) / Double($1.value) }
        self.samples = samples
        self.camera = camera
        self.positions = Dictionary(grouping: clean, by: \.screen).compactMapValues(PositionModel.init(samples:))
    }

    /// The same calibration, adjusted by what your clicks showed. nil if the clicks contradict it.
    public func adjusted(clicks: [Sample]) -> CalibrationResult? {
        let clean = Sample.cleaned(samples)
        guard let m = GazeModel(samples: clean, clicks: clicks, gateLimit: model.gateLimit) else { return nil }
        for (_, mine) in Dictionary(grouping: clean, by: \.screen) {
            func right(_ m: GazeModel) -> Int {
                mine.filter { s in m.predict(s.features)?.max { $0.value < $1.value }?.key == s.screen }.count
            }
            guard Double(right(m)) > Double(right(model)) - 0.07 * Double(mine.count) else { return nil }
        }
        var copy = self
        copy.model = m
        return copy
    }
}
