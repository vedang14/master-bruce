import CoreGraphics
import Foundation
import AlfredCore
import ImageIO

// swift run -c release alfred-checks                 synthetic checks
// swift run -c release alfred-checks photo.jpg       print features for a photo, and its mirror image
// swift run -c release alfred-checks swipe two-fingers.jpg   moves a photo of a hand across a frame, through the real detector
// swift run -c release alfred-checks practice         what the recogniser makes of the last practice session
// swift run -c release alfred-checks eval            accuracy of the saved calibration

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

if CommandLine.arguments.dropFirst().first == "forms" { checkForms(); checkReading(); checkDoubts(); exit(failures == 0 ? 0 : 1) }
if CommandLine.arguments.dropFirst().first == "read" { showPage(CommandLine.arguments[2]); exit(0) }
if CommandLine.arguments.dropFirst().first == "ask", #available(macOS 26, *) { await askPage(CommandLine.arguments[2], Array(CommandLine.arguments.dropFirst(3))); exit(0) }
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "pieces" { showPieces(CommandLine.arguments[2], CommandLine.arguments[3]); exit(0) }
func percent(_ v: Double) -> String { String(format: "%.1f%%", v * 100) }

// MARK: saved calibration

if CommandLine.arguments.dropFirst().first == "eval" {
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Alfred/calibration.json")
    let saved = try JSONDecoder().decode(CalibrationResult.self, from: Data(contentsOf: file))
    // Version 0.1 did not store the dot. Frames are in order and evenly shared, so it can be worked out.
    let grid: [[[Double]]] = [
        [[0, 0], [-1, -1], [1, -1], [1, 1], [-1, 1], [-0.5, 0], [0.5, 0]],
        [[0, 0], [0, -1], [1, 0], [0, 1], [-1, 0], [-0.5, -0.5], [0.5, 0.5]],
    ]
    var position: [String: Int] = [:]
    let counts = Dictionary(grouping: saved.samples) { "\($0.screen)\($0.pass)" }.mapValues(\.count)
    let data = saved.samples.map { s -> Sample in
        if s.dot != nil { return s }
        let key = "\(s.screen)\(s.pass)", i = position[key, default: 0]
        position[key] = i + 1
        return Sample(screen: s.screen, pass: s.pass, features: s.features, dot: grid[s.pass][min(i * 7 / counts[key]!, 6)])
    }
    let fresh = CalibrationResult(samples: data, camera: saved.camera)!
    print("camera:", fresh.camera, " samples:", fresh.samples.count, saved.samples.first?.dot == nil ? "(dots inferred)" : "")
    for (screen, a) in fresh.accuracy.sorted(by: { $0.key < $1.key }) {
        let p = fresh.positions?[screen]
        print(screen.prefix(4), "saved", percent(saved.accuracy[screen] ?? 0), " now", percent(a), " within screen: error",
              p?.error.map { String(format: "%.2f", $0) } ?? [], "usable x,y", p?.usable ?? [])
    }
    // The same replay with the power-saving pace: how many frames it needs, and what it does to switching.
    for pace in [false, true] {
        var used = 0, all = 0, right = 0, wrong = 0, delay = 0.0
        for pass in 0...1 {
            let m = CalibrationResult(samples: data.filter { $0.pass != pass }.flatMap { s in
                [0, 1].map { Sample(screen: s.screen, pass: $0, features: s.features, dot: s.dot) } }, camera: "")!.model
            let s = GazeSwitcher(dwell: 0.2)
            var pacer = FacePacer(), last = "", began = ("", 0.0)
            for (i, x) in data.filter({ $0.pass == pass }).enumerated() {
                let t = Double(i) / 26
                all += 1
                if began.0 != x.screen { began = (x.screen, t) }
                if pace && !pacer.isDue(at: t) { continue }
                used += 1
                pacer.checked(at: t)
                let p = m.predict(x.features)
                pacer.read(at: t, changing: FacePacer.hintsAtChange(p, current: s.current))
                if let to = s.update(at: t, probabilities: p) {
                    if to == x.screen && to != last { right += 1; last = to; delay += t - began.1 } else { wrong += 1 }
                }
            }
        }
        print(pace ? "saving power:" : "every frame: ", "\(used * 100 / all)% of frames, \(right) of 6 changes, \(wrong) wrong,",
              String(format: "%.0f ms average to switch", delay / Double(max(right, 1)) * 1000))
    }
    // Replay each pass through the switcher, using a model that never saw that pass.
    for threshold in [0.7, 0.8, 0.9] {
        for dwell in [0.12, 0.2, 0.4] {
            var wrong = 0, right = 0
            for pass in 0...1 {
                let m = CalibrationResult(samples: data.filter { $0.pass != pass }.flatMap { s in
                    [0, 1].map { Sample(screen: s.screen, pass: $0, features: s.features, dot: s.dot) } }, camera: "")!.model
                let s = GazeSwitcher(dwell: dwell, threshold: threshold)
                var last = ""
                for (i, x) in data.filter({ $0.pass == pass }).enumerated() {
                    if let to = s.update(at: Double(i) / 26, probabilities: m.predict(x.features)) {
                        if to == x.screen && to != last { right += 1; last = to } else { wrong += 1 }
                    }
                }
            }
            print("replay threshold \(threshold) dwell \(dwell): \(right) of 6 screen changes, \(wrong) wrong switches")
        }
    }
    exit(0)
}

// MARK: replay a practice recording

if CommandLine.arguments.dropFirst().first == "effort" {
    let all = try JSONDecoder().decode([Recorded].self, from: Data(contentsOf: ownChecks.appendingPathComponent("gestures.json")))
    checkEffort(all, report: true)
    exit(0)
}

if CommandLine.arguments.count >= 2, CommandLine.arguments[1] == "practice" {
    struct Recording: Decodable { let frames: [HandFrame] }
    let file = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2])
        : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Alfred/practice.json")
    let frames = try JSONDecoder().decode(Recording.self, from: Data(contentsOf: file)).frames
    // `face X Y EYES`: replay as if your face were there.
    let a = CommandLine.arguments
    let face = a.firstIndex(of: "face").flatMap { i in a.count > i + 3 ? FacePlace(x: Double(a[i + 1])!, y: Double(a[i + 2])!, eyes: Double(a[i + 3])!) : nil }
    let r = GestureRecognizer(), paced = CommandLine.arguments.contains("paced")
    var pacer = HandPacer(), used = 0
    defer { if paced { FileHandle.standardError.write(Data("\(used * 100 / frames.count)% of hand frames checked\n".utf8)) } }
    for (i, f) in frames.enumerated() {
        // Frames without a hand were not recorded; put them back.
        if i > 0 { for t in stride(from: frames[i - 1].time + 0.034, to: f.time - 0.02, by: 0.034) {
            if pacer.isDue(at: t) { pacer.checked(at: t, nil) }
            _ = r.update(at: t, [])
        } }
        if paced && !pacer.isDue(at: f.time) { _ = r.update(at: f.time, []); continue }
        used += 1
        pacer.checked(at: f.time, f)
        if let g = r.update(at: f.time, [f], face: face) { print(String(format: "%.2f", f.time - frames[0].time), g.rawValue) }
    }
    exit(0)
}

// MARK: hand photo

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "swipe" {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("cannot read photo") }
    for (name, from, to, expect) in [("image left (your right)", 800.0, 300.0, HandGesture.swipeRight), ("image right (your left)", 300, 800, .swipeLeft)] {
        let extractor = HandExtractor(), r = GestureRecognizer()
        var found: [HandGesture] = [], seen = 0, two = 0
        for i in 0..<30 {
            let ctx = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(gray: 0.6, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
            let u = min(max(Double(i - 10) / 9, 0), 1)
            ctx.draw(image, in: CGRect(x: from + (to - from) * u, y: 200, width: 330, height: 330))
            let t = Double(i) / 26, h = extractor.extract(from: ctx.makeImage()!, at: t).first
            if h != nil { seen += 1 }
            if h?.twoFingersUp == true { two += 1 }
            if let g = r.update(at: t, [h].compactMap { $0 }) { found.append(g) }
        }
        check(found == [expect], "\(name): \(found.map(\.rawValue)), hand seen in \(seen)/30 frames, two fingers in \(two)/30")
    }
    exit(failures == 0 ? 0 : 1)
}

// MARK: photo

if CommandLine.arguments.dropFirst().first == "voice" {
    // Which phrases to try: "tune" and "unseen" shaped the instructions, "final" did not.
    if #available(macOS 26, *) {
        let set = CommandLine.arguments.dropFirst(2).first ?? "final"
        if set == "read" { await checkFree() } else if set == "page" { await checkPage() } else if set == "time" { await timeVoice() } else { await checkVoice(set) }
    }
    exit(0)
}

if let path = CommandLine.arguments.dropFirst().first {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("cannot read \(path)") }
    let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: CGFloat(image.width), y: 0)
    ctx.scaleBy(x: -1, y: 1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let extractor = FaceFeatureExtractor()
    guard let a = extractor.extract(from: image), let b = extractor.extract(from: ctx.makeImage()!) else {
        fatalError("no face found")
    }
    for f in Feature.allCases {
        print("\(f)".padding(toLength: 12, withPad: " ", startingAt: 0),
              String(format: "%8.3f   mirrored %8.3f", a[f.rawValue], b[f.rawValue]))
    }
    let start = Date()
    for _ in 0..<50 { _ = extractor.extract(from: image) }
    print(String(format: "%.1f ms per frame", Date().timeIntervalSince(start) * 20))
    exit(0)
}

// MARK: simulated desk (real screen sizes; assumed 65 cm viewing distance and noise levels)

struct Noise: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    mutating func gaussian(_ sd: Double) -> Double {
        let u = Double.random(in: 1e-9..<1, using: &self), v = Double.random(in: 0..<1, using: &self)
        return sd * sqrt(-2 * log(u)) * cos(2 * .pi * v)
    }
}
var noise = Noise(state: 7)

/// Centre x, centre y, width, height in cm relative to the camera on top of the ultrawide.
let desk: [String: (Double, Double, Double, Double)] = [
    "wide": (0, -18, 80, 34), "laptop": (0, -50, 30, 19), "left": (-57, -22, 30, 53),
]

/// Head turns by `headShare` of the gaze angle and the eyes cover the rest.
func observe(_ screen: String, u: Double, v: Double, seat: (Double, Double) = (0, 0), headShare: Double = 0.6) -> [Double] {
    let (cx, cy, w, h) = desk[screen]!
    let eyeY = -15.0 + seat.1
    let ax = atan2(cx + u * w / 2 - seat.0, 65), ay = atan2(cy + v * h / 2 - eyeY, 65)
    let share = headShare + noise.gaussian(0.05)
    let yaw = ax * share, pitch = ay * share, ex = ax - yaw, ey = ay - pitch
    return [yaw + noise.gaussian(0.04), pitch + noise.gaussian(0.04), noise.gaussian(0.03),
            0.5 + seat.0 / 75 + yaw * 0.05, 0.45 + seat.1 / 42, 0.085 + noise.gaussian(0.002),
            yaw * 0.6 + noise.gaussian(0.03), -0.5 + pitch * 0.3 + noise.gaussian(0.03),
            ex * 0.35 + noise.gaussian(0.03), ey * 0.2 + noise.gaussian(0.03), 0.3 + ey * 0.3 + noise.gaussian(0.02)]
}

var samples: [Sample] = []
let dots = CalibrationDots.passes.map { $0.map { (Double($0.x) * 0.9, Double(-$0.y) * 0.9) } } // y up here
for pass in 0...1 {
    for screen in desk.keys.sorted() {
        for (u, v) in dots[pass] {
            for _ in 0..<18 { samples.append(Sample(screen: screen, pass: pass, features: observe(screen, u: u, v: v))) }
        }
    }
}

let fitStart = Date()
let result = CalibrationResult(samples: samples, camera: "simulated")!
print(String(format: "fit in %.2f s;", Date().timeIntervalSince(fitStart)),
      "per-frame accuracy", result.accuracy.sorted { $0.key < $1.key }.map { "\($0.key) \(percent($0.value))" }.joined(separator: ", "))

/// Share of 1-second looks that settle on the right screen, starting from another one.
func settled(seat: (Double, Double), headShare: Double, reach: Double = 0.6) -> Double {
    var ok = 0, total = 0
    for from in desk.keys.sorted() {
        for to in desk.keys.sorted() where to != from {
            for _ in 0..<60 {
                let s = GazeSwitcher(dwell: 0.2)
                var t = 0.0
                for screen in [from, to] {
                    let u = Double.random(in: -reach...reach, using: &noise), v = Double.random(in: -0.9...0.9, using: &noise)
                    for _ in 0..<30 {
                        _ = s.update(at: t, probabilities: result.model.predict(observe(screen, u: u, v: v, seat: seat, headShare: headShare)))
                        t += 1.0 / 30
                    }
                }
                total += 1
                if s.current == to { ok += 1 }
            }
        }
    }
    return Double(ok) / Double(total)
}
let same = settled(seat: (0, 0), headShare: 0.6)
check(same > 0.97, "1-second looks at the middle 60% of a screen land correctly (\(percent(same)))")
print("info  same, looks anywhere including the edge the two monitors share:", percent(settled(seat: (0, 0), headShare: 0.6, reach: 0.9)))
let shifted = settled(seat: (6, 3), headShare: 0.6)
check(shifted > 0.85, "still works after shifting 6 cm sideways, 3 cm up (\(percent(shifted)))")
print("info  head turns less than in calibration (45% vs 60%):", percent(settled(seat: (0, 0), headShare: 0.45)))

// Where the errors are: the ultrawide's left edge touches the portrait monitor.
for screen in desk.keys.sorted() {
    let row = [-0.9, -0.6, -0.3, 0, 0.3, 0.6, 0.9].map { u -> String in
        let hits = (0..<400).filter { _ in
            let p = result.model.predict(observe(screen, u: u, v: Double.random(in: -0.9...0.9, using: &noise)))
            return p?.max { $0.value < $1.value }?.key == screen
        }.count
        return percent(Double(hits) / 400)
    }
    check(row[1...5].allSatisfy { Double($0.dropLast())! > 93 }, "\(screen): above 93% per frame away from its edges")
    print("info  per frame, left edge to right edge,", screen, row.joined(separator: " "))
}

/// Looking right at the border between two screens: the evidence wavers around undecided. Returns switches a minute,
/// and how long a clear look back at the screen just left takes.
func wavering(sd: Double, tau: Double) -> (Double, Double) {
    let s = GazeSwitcher(dwell: 0.2)
    var z = 3.0, t = 0.0, flips = -1
    let keep = exp(-1 / 30 / tau)
    for _ in 0..<(30 * 600) {
        t += 1.0 / 30
        z = z * keep + noise.gaussian(sd * sqrt(1 - keep * keep))
        let a = 1 / (1 + exp(-z))
        if s.update(at: t, probabilities: ["A": a, "B": 1 - a]) != nil { flips += 1 }
    }
    let r = GazeSwitcher(dwell: 0.2)
    func look(_ x: String, _ y: String, _ n: Int) -> Double? {
        var first: Double?
        for i in 0..<n { t += 1.0 / 30; if r.update(at: t, probabilities: [x: 0.985, y: 0.015]) != nil { first = first ?? Double(i + 1) / 30 } }
        return first
    }
    _ = look("A", "B", 30); _ = look("B", "A", 30)
    return (Double(flips) / 10, look("A", "B", 60) ?? 9)
}

do {
    let (a, back) = wavering(sd: 1.5, tau: 0.3), (b, _) = wavering(sd: 2.5, tau: 1)
    check(max(a, b) < 11, String(format: "right at the border between screens: %.0f to %.0f switches a minute (20 before version 0.6)", min(a, b), max(a, b)))
    check(back < 0.7, String(format: "a clear look back at the screen you just left takes %.0f ms", back * 1000))
}

do { // voice: the parts decided by code
    checkForms()
    checkReading()
    checkDoubts()
    let desk = [ScreenPlace(id: "L", name: "Laptop", bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), laptop: true),
                ScreenPlace(id: "W", name: "LG ULTRAWIDE", bounds: CGRect(x: -900, y: -1440, width: 3440, height: 1440), laptop: false),
                ScreenPlace(id: "P", name: "Q24i-20", bounds: CGRect(x: -1980, y: -1000, width: 1080, height: 1920), laptop: false)]
    func go(_ w: String, _ from: String) -> String { ScreenPlace.find(w, in: desk, from: from)?.id ?? "-" }
    check([go("laptop", "W"), go("main", "L"), go("above", "L"), go("below", "W"), go("left", "W"), go("vertical", "L"), go("right", "W")] == ["L", "W", "W", "L", "P", "P", "-"], "spoken screen names lead to the right screen")
    let pair = [ScreenPlace(id: "A", name: "A", bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), laptop: true),
                ScreenPlace(id: "B", name: "B", bounds: CGRect(x: 1512, y: 0, width: 2560, height: 1440), laptop: false)]
    check(["A", "B"].map { ScreenPlace.find("other", in: pair, from: $0)?.id } == ["B", "A"] && ScreenPlace.find("right", in: pair, from: "A")?.id == "B", "the same with a laptop and one monitor")
    let apps = ["Safari", "Google Chrome", "Google Chrome Canary", "Notes", "Mail", "System Settings", "Visual Studio Code", "Slack", "WhatsApp"]
    let wants: [(String, Openable?)] = [("Chrome", .app("Google Chrome")), ("my notes", .app("Notes")), ("email", .app("Mail")), ("vs code", .app("Visual Studio Code")), ("whats app", .app("WhatsApp")),
        ("downloads folder", .folder("downloads")), ("YouTube", .site("youtube.com")), ("bbc.co.uk", .site("bbc.co.uk")), ("the door", nil), ("invoice", nil), ("", nil)]
    let bad = wants.filter { Openable.find($0.0, apps: apps) != $0.1 }
    check(bad.isEmpty, "opens apps, folders and sites by everyday names, and nothing that does not exist \(bad.map(\.0))")
    checkDesk { check($0, $1) }
    check(VoiceCommand.parts("Open Safari and go to YouTube, then make it bigger") == ["Open Safari", "go to YouTube", "make it bigger"] && VoiceCommand.parts("search for salt and pepper").count == 1, "several requests in one sentence are taken in order")
    let direct: [(String, VoiceCommand?)] = [("Scroll down a bit on the screen that I am looking at", .init(.scrollDown, amount: .little)), ("scroll down on this page", .init(.scrollDown)),
        ("open Slack", .init(.open, name: "Slack")), ("can you pull up Slack for me", .init(.open, name: "Slack")), ("go to the laptop screen", .init(.screen, name: "laptop")), ("go to the left", nil),
        ("open the door", nil), ("go to YouTube", .init(.open, name: "YouTube")), ("start over", nil), ("switch to the main idea", nil),
        ("minimize this particular screen", .init(.minimise)), ("can you please minimise this window for me", .init(.minimise)), ("I want you to minimize the screen", .init(.minimise)), ("full screen it", .init(.enlarge)), ("enlarge this", .init(.enlarge)),
        ("make this full screen", .init(.enlarge)), ("can you make this application full-screen please", .init(.enlarge)), ("exit full screen", .init(.shrink)), ("swipe right on this particular screen", .init(.swipeRight)), ("swipe left", .init(.swipeLeft)),
        ("could you swipe to the right for me", .init(.swipeRight)), ("scroll down my Gmail window", .init(.scrollDown)), ("scroll this down a little bit for me", .init(.scrollDown, amount: .little)), ("scroll all the way to the top", .init(.scrollTop)),
        ("undo that minimise", nil), ("bring back what I minimised", nil), ("don't minimise it", nil), ("close this window", .init(.closeWindow)), ("close the tab", .init(.closeTab)), ("bring it back", .init(.restore)), ("do that again", .init(.again))]
    let off = direct.filter { VoiceCommand.quick($0.0, apps: apps) != $0.1 }
    check(off.isEmpty, "everyday phrases go straight to the right action \(off.map(\.0))")
    check(VoiceCommand.quick("Can you scroll down, please?")?.action == .scrollDown && VoiceCommand.quick("down with the flu") == nil, "simple phrases need no language model")
}

/// Unwanted switches per minute while looking at one spot.
func flicker(_ screen: String, u: Double, v: Double, seat: (Double, Double)) -> Double {
    let s = GazeSwitcher(dwell: 0.2)
    var t = 0.0, count = 0
    for i in 0..<(30 * 123) {
        t += 1.0 / 30
        let to = s.update(at: t, probabilities: result.model.predict(observe(screen, u: i < 90 ? 0 : u, v: i < 90 ? 0 : v, seat: seat)))
        if i >= 90, to != nil { count += 1 }
    }
    return Double(count) / 2
}
for (name, seat) in [("sitting as calibrated", (0.0, 0.0)), ("after shifting 4 cm", (3.0, -2.5))] {
    let worst = [-0.5, 0, 0.5].map { flicker("wide", u: $0, v: -0.95, seat: seat) }.max()!
    print("info  looking at the bottom of the ultrawide, \(name): \(worst) switches a minute")
    if seat.0 == 0 { check(worst <= 1, "looking at the bottom of the ultrawide does not flicker") }
}
do { // clicks after shifting
    func some(_ n: Int, _ seat: (Double, Double)) -> [Sample] {
        desk.keys.sorted().flatMap { k in (0..<n).map { _ in
            Sample(screen: k, pass: 2, features: observe(k, u: .random(in: -0.8...0.8, using: &noise), v: .random(in: -0.8...0.8, using: &noise), seat: seat)) } }
    }
    func accuracy(_ m: GazeModel, _ all: [Sample]) -> Double {
        Double(all.filter { x in m.predict(x.features)?.max { $0.value < $1.value }?.key == x.screen }.count) / Double(all.count)
    }
    var taps: [Sample] = [], all: [Sample] = []
    for (name, seat, gain) in [("not shifting", (0.0, 0.0), -0.015), ("shifting 7 cm", (6, 4), -0.015), ("shifting 18 cm", (15, 10), 0)] {
        all = some(1000, seat); taps = some(10, seat)
        let before = accuracy(result.model, all), after = result.adjusted(clicks: taps).map { accuracy($0.model, all) } ?? 0
        check(after >= before + gain, "\(name), then 10 clicks per screen: \(percent(before)) to \(percent(after))")
    }
    let wrong = taps.map { Sample(screen: $0.screen == "wide" ? "laptop" : "wide", pass: 2, features: $0.features) }
    check(result.adjusted(clicks: wrong).map { accuracy($0.model, some(1000, (0, 0))) } ?? 1 > 0.8, "clicks that contradict the calibration cannot ruin it")
}

var away = observe("wide", u: 0, v: 0)
away[Feature.yaw.rawValue] = 1.3; away[Feature.noseX.rawValue] = 0.8
check(result.model.predict(away) == nil, "looking far to the right, where there is no screen, is ignored")

// MARK: switching behaviour

func run(_ s: GazeSwitcher, _ frames: Int, from t: inout Double, _ p: [String: Double]?) -> [String] {
    (0..<frames).compactMap { _ in t += 1.0 / 30; return s.update(at: t, probabilities: p) }
}
let a = ["A": 0.97, "B": 0.03], b = ["A": 0.03, "B": 0.97], unsure = ["A": 0.5, "B": 0.5]
var t = 0.0
let s = GazeSwitcher(dwell: 0.2)
check(run(s, 30, from: &t, a) == ["A"], "a steady look switches exactly once")
check(run(s, 4, from: &t, b).isEmpty && run(s, 30, from: &t, a).isEmpty, "a 130 ms blink or flicker does nothing")
check(run(s, 60, from: &t, unsure).isEmpty, "an uncertain gaze does nothing")
check(run(s, 30, from: &t, nil).isEmpty && run(s, 30, from: &t, a).isEmpty, "looking away and back to the same screen does nothing")
let before = t
var switchedAt: Double?
while switchedAt == nil && t < before + 2 { t += 1.0 / 30; if s.update(at: t, probabilities: b) != nil { switchedAt = t } }
check((switchedAt ?? 9) - before < 0.4, String(format: "a real switch takes %.0f ms after the eyes arrive", ((switchedAt ?? 9) - before) * 1000))

// MARK: saving power

do {
    var pacer = FacePacer(), used = 0, switched: Double?
    let s = GazeSwitcher(dwell: 0.2)
    for i in 0..<300 {   // 8 s still on the laptop, then a look at the left monitor
        let t = Double(i) / 30, screen = i < 240 ? "laptop" : "left"
        guard pacer.isDue(at: t) else { continue }
        if i < 240 { used += 1 } 
        pacer.checked(at: t)
        let p = result.model.predict(observe(screen, u: 0, v: 0))
        pacer.read(at: t, changing: FacePacer.hintsAtChange(p, current: s.current))
        if s.update(at: t, probabilities: p) == "left" { switched = switched ?? t - 8 }
    }
    check(used < 100, "looking at one screen, the face is checked in \(used * 100 / 240)% of frames")
    check((switched ?? 9) < 0.55, String(format: "and switching still takes only %.0f ms", (switched ?? 9) * 1000))
}

// MARK: position within a screen

var spots: [Sample] = []
for pass in 0...1 {
    for screen in desk.keys.sorted() {
        for (u, v) in dots[pass] {
            for _ in 0..<18 { spots.append(Sample(screen: screen, pass: pass, features: observe(screen, u: u, v: v), dot: [u, v])) }
        }
    }
}
let placed = CalibrationResult(samples: spots, camera: "simulated")!
// 0.25 took every good calibration for a damaged one, so nothing worked after a restart.
func reread(_ r: CalibrationResult) -> CalibrationResult? { (try? JSONEncoder().encode(r)).flatMap { try? JSONDecoder().decode(CalibrationResult.self, from: $0) } }
check([result, placed].allSatisfy { reread($0)?.isSound == true }, "a calibration still counts after a restart")
if var broken = (try? JSONEncoder().encode(result)).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any], var model = broken["model"] as? [String: Any] {
    model["gatePoints"] = [[0.0, 0.0]]
    broken["model"] = model
    let r = (try? JSONSerialization.data(withJSONObject: broken)).flatMap { try? JSONDecoder().decode(CalibrationResult.self, from: $0) }
    check(r?.isSound != true, "a damaged one does not")
}
let mine = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Alfred/calibration.json")
if let d = try? Data(contentsOf: mine) { check((try? JSONDecoder().decode(CalibrationResult.self, from: d))?.isSound == true, "the calibration on this Mac counts") }
let widePosition = placed.positions!["wide"]!
check(widePosition.usable[0], String(format: "left-right on the ultrawide is usable (error %.0f%% of its width)", widePosition.error[0] * 50))
let labels = spots.map(\.dot).shuffled(using: &noise)
let shuffled = spots.enumerated().map { i, s in Sample(screen: s.screen, pass: s.pass, features: s.features, dot: labels[i]) }
check(CalibrationResult(samples: shuffled, camera: "")!.positions!.values.allSatisfy { $0.usable == [false, false] }, "positions that carry no signal are not used")

do {
    let f = GazeFollower(), error = widePosition.error
    var t = 0.0
    func look(_ u: Double, _ seconds: Double) -> [[Double?]] {
        (0..<Int(seconds * 30)).compactMap { _ in
            t += 1.0 / 30
            return f.update(at: t, spot: widePosition.predict(observe("wide", u: u, v: 0)), error: error)
        }
    }
    check(look(-0.7, 10).isEmpty, "a steady look for 10 s does not move the pointer")
    let hops = look(0.7, 2)
    check((1...2).contains(hops.count) && (hops.last?[0] ?? 0)! > 0.3, "looking across the ultrawide moves the pointer across")
    f.hold()
    check(look(0.7, 5).isEmpty, "after you place the mouse yourself, it stays there")
}

// MARK: hand gestures

/// A simple right hand, 0.24 of the frame high from wrist to knuckles. `x` as the camera sees it.
func hand(_ t: Double, x: Double, y: Double = 0.4, two: Bool = false, gap: Double = 0.5, fist: Bool = false) -> HandFrame {
    let s = 0.24
    func p(_ dx: Double, _ dy: Double) -> CGPoint {
        CGPoint(x: x + dx * s + noise.gaussian(0.004), y: y + dy * s + noise.gaussian(0.004))
    }
    var j: [HandFrame.Joint: CGPoint] = [
        .wrist: p(0, 0), .indexMCP: p(-0.25, 1), .middleMCP: p(0, 1), .ringMCP: p(0.2, 0.95), .littleMCP: p(0.4, 0.85),
        .ringPIP: p(0.2, 1.2), .ringTip: p(0.2, 0.7), .littlePIP: p(0.4, 1.05), .littleTip: p(0.35, 0.65),
        .middlePIP: p(0, 1.3), .middleTip: p(0, 0.75), .indexPIP: p(-0.25, 1.3), .indexTip: p(-0.25, 0.75), .thumbTip: p(-0.2, 0.7),
    ]
    if two { j[.middlePIP] = p(0, 1.45); j[.middleTip] = p(0.05, 1.95); j[.indexPIP] = p(-0.27, 1.4); j[.indexTip] = p(-0.3, 1.85) }
    else if !fist { j[.indexPIP] = p(-0.35, 1.3); j[.indexTip] = p(-0.5, 1.3 + gap * 0.3); j[.thumbTip] = p(-0.5, 1.3 - gap * 0.7) }
    return HandFrame(time: t, points: j)
}
/// Plays frames at 26 per second; the closure gets progress 0...1 through each part.
func gestures(_ parts: [(Double, (Double, Double) -> HandFrame?)]) -> [HandGesture] {
    let r = GestureRecognizer()
    var t = 0.0, out: [HandGesture] = []
    for (seconds, make) in parts {
        let n = max(Int(seconds * 26), 1)
        for i in 0..<n { t += 1.0 / 26; if let g = r.update(at: t, [make(t, Double(i) / Double(n))].compactMap { $0 }) { out.append(g) } }
    }
    return out
}
let gone: (Double, (Double, Double) -> HandFrame?) = (0.8, { _, _ in nil })
func moveTwo(_ a: Double, _ b: Double, _ s: Double, dropout: Double = 0) -> (Double, (Double, Double) -> HandFrame?) {
    (s, { t, u in Double.random(in: 0..<1, using: &noise) < dropout ? nil : hand(t, x: a + (b - a) * u, two: true) })
}
func gapTo(_ a: Double, _ b: Double, _ s: Double) -> (Double, (Double, Double) -> HandFrame?) { (s, { t, u in hand(t, x: 0.9, gap: a + (b - a) * u) }) }
func always(_ g: [HandGesture], _ make: () -> [(Double, (Double, Double) -> HandFrame?)]) -> Bool { (0..<100).allSatisfy { _ in gestures(make()) == g } }

let ready = moveTwo(1.1, 1.1, 0.4)
check(always([.swipeRight]) { [ready, moveTwo(1.1, 0.9, 0.12), moveTwo(0.9, 0.9, 0.5), gone] }, "a small quick flick to your right is a right swipe")
check(always([.swipeLeft]) { [ready, moveTwo(1.1, 1.3, 0.12), moveTwo(1.3, 1.3, 0.5), gone] }, "a small quick flick to your left is a left swipe")
check(always([.swipeRight]) { [ready, moveTwo(1.1, 0.7, 0.35), gone] }, "a bigger, slower swipe still works")
check(always([.swipeRight]) { [ready, moveTwo(1.1, 0.9, 0.12), moveTwo(0.9, 0.9, 2), moveTwo(0.9, 1.1, 0.12), moveTwo(1.1, 1.1, 0.5), gone] }, "snapping the hand back, even 2 s later, does not swipe the other way")
check(always([.swipeRight, .swipeRight, .swipeLeft]) {
    let there = [moveTwo(1.1, 0.9, 0.12), moveTwo(0.9, 0.9, 0.3), moveTwo(0.9, 1.1, 0.35), moveTwo(1.1, 1.1, 0.2)]
    return [ready] + there + there + [moveTwo(1.1, 1.3, 0.12), moveTwo(1.3, 1.3, 0.3), gone]
}, "right, right, left in quick succession all count")
let blurry = (0..<200).filter { _ in gestures([ready, moveTwo(1.1, 0.8, 0.2, dropout: 0.4), moveTwo(0.8, 0.8, 0.4, dropout: 0.4), gone]) == [.swipeRight] }.count
check(blurry > 180, "flicks survive losing 40% of frames to motion blur (\(blurry / 2)%)")
check(always([]) { [moveTwo(1.1, 1.1, 1), moveTwo(1.1, 0.7, 2.5), gone] }, "drifting slowly with two fingers up does nothing")
let rest = gapTo(0.12, 0.12, 0.6), wide = gapTo(1.4, 1.4, 1)
let shut = gapTo(0.12, 0.12, 0.12), open = gapTo(0.8, 0.8, 0.15)
check(always([.doublePinch]) { [gapTo(1.1, 1.1, 0.5), shut, open, shut, gapTo(1.1, 1.1, 1), gone] }, "pinching twice minimises, and letting go does nothing")
check(always([.doublePinch]) { [gapTo(0.12, 0.12, 1), open, shut, open, gapTo(0.12, 0.12, 0.5), wide, gone] }, "opening the fingers just before a double pinch, and letting go after it, never enlarges")
check(always([.doublePinch, .spread, .spread, .doublePinch]) {
    [wide, shut, open, shut, gapTo(0.12, 0.12, 1.5), wide, rest, wide, shut, open, shut, wide, rest, gone]
}, "minimise, enlarge, enlarge, minimise in a row are told apart")
check(always([.doublePinch]) { [wide, shut, open, shut, wide, rest, gone] }, "after a double pinch, closing the fingers once does nothing")
check(always([]) { [gapTo(1.1, 1.1, 0.5), gapTo(0.12, 0.12, 0.15), gapTo(1.1, 1.1, 1), gone] }, "a single quick pinch does nothing")
check(always([.spread]) { [gapTo(0.12, 0.12, 0.6), gapTo(0.12, 1.4, 0.2), wide, gone] }, "resting fingers together, then opening them, enlarges")
func point(_ from: Double, _ to: Double, _ seconds: Double) -> (Double, (Double, Double) -> HandFrame?) {
    (seconds, { t, u in
        let h = hand(t, x: 0.9, y: from + (to - from) * u, two: true)
        var j: [HandFrame.Joint: CGPoint] = [:]
        for k in HandFrame.Joint.allCases { j[k] = h[k] }
        j[.middleTip] = CGPoint(x: h[.middleMCP]!.x, y: h[.middleMCP]!.y - 0.05) // only the index finger is out
        return HandFrame(time: t, points: j)
    })
}
check(always([.lift]) { [point(0.2, 0.2, 0.4), point(0.2, 0.5, 0.3), point(0.5, 0.5, 0.4), gone] }, "index finger up and rising brings a window back")
check(always([.lift]) { [point(0.2, 0.2, 0.4), point(0.2, 0.5, 0.3), point(0.5, 0.2, 0.3), point(0.2, 0.2, 0.3), gone] }, "lowering it again does nothing")
check(always([]) { [point(0.1, 0.5, 0.4), point(0.5, 0.5, 1), gone] }, "a hand on its way up with the index finger out does nothing")
check(always([]) { [point(0.4, 0.4, 2), gone] }, "pointing without moving does nothing")
check(always([]) { [moveTwo(0.9, 0.9, 0.5), (0.5, { t, _ in hand(t, x: 0.9, fist: true) }), gone] }, "folding two fingers into a fist does nothing")
check(always([]) { [(2, { t, u in hand(t, x: 1.1 - 0.5 * u, fist: true) }), gone] }, "a moving fist does nothing")
check(always([]) { [gapTo(0.5, 0.6, 1), gapTo(0.6, 0.4, 1), gone] }, "a relaxed hand does nothing")

/// Everyday hands, not gestures: up to the mouth or chin, fidgeting there, and down again. Finger gaps wander at random.
func everyday(toFace: Bool) -> [(HandFrame, FacePlace)] {
    func some(_ r: ClosedRange<Double>) -> Double { Double.random(in: r, using: &noise) }
    let face = FacePlace(x: 0.93, y: 0.6, eyes: 0.082)
    // `hand` puts the fingertips 0.12 left of and 0.31 above the wrist.
    let start = (some(0.7...1.2), some(-0.1...0.05))
    let end = toFace ? (face.x + 0.12 + some(-0.05...0.05), face.y - 0.09 - 0.31 + some(-0.05...0.05)) : (some(0.7...1.3), some(0.1...0.3))
    var out: [(HandFrame, FacePlace)] = [], t = 0.0, gap = some(0.2...0.8), aim = gap, place = end
    let up = some(0.3...0.7), stay = some(1...4), down = some(0.3...0.7)
    while t < up + stay + down {
        t += 1.0 / 26
        if some(0...1) < 0.12 { aim = some(0.05...1.3) }
        gap += (aim - gap) * 0.4
        if !toFace, some(0...1) < 0.06 { place = (place.0 + some(-0.25...0.25), place.1 + some(-0.1...0.1)) } // talking with your hands
        let u = min(t / up, 1, max((up + stay + down - t) / down, 0)), e = u * u * (3 - 2 * u)
        out.append((hand(t, x: start.0 + (place.0 - start.0) * e, y: start.1 + (place.1 - start.1) * e, gap: gap), face))
    }
    return out
}
func mistakes(toFace: Bool, knowsFace: Bool) -> Int {
    (0..<300).filter { _ in
        let r = GestureRecognizer()
        return everyday(toFace: toFace).contains { r.update(at: $0.0.time, [$0.0], face: knowsFace ? $0.1 : nil) != nil }
    }.count
}
let blind = mistakes(toFace: true, knowsFace: false), aware = mistakes(toFace: true, knowsFace: true)
print("info  a restless hand at the mouth sets something off in \(blind) of 300 without knowing where the face is, \(aware) with it")
check(aware <= 9, "a hand at the mouth almost never does anything") // the gaps jump about far more than a real hand
let touch = gapTo(0.07, 0.07, 0.15)                // as tight as in real use
let front = FacePlace(x: 0.8, y: 0.75, eyes: 0.06) // the raised hand below covers it
let inFront = { (parts: [(Double, (Double, Double) -> HandFrame?)]) -> [HandGesture] in
    let r = GestureRecognizer()
    var t = 0.0, out: [HandGesture] = []
    for (seconds, make) in parts { let n = Int(seconds * 26); for i in 0..<n { t += 1.0 / 26; if let g = r.update(at: t, [make(t, Double(i) / Double(n))].compactMap { $0 }, face: front) { out.append(g) } } }
    return out
}
check((0..<100).allSatisfy { _ in inFront([gapTo(0.1, 0.1, 0.7), gapTo(0.1, 1.5, 0.2), gapTo(1.5, 1.5, 0.8)]) == [.spread] }, "fingers held together, then wide open, enlarges even in front of the face")
check((0..<100).allSatisfy { _ in inFront([gapTo(1.1, 1.1, 0.5), touch, open, touch, gapTo(1.1, 1.1, 0.5)]) == [.doublePinch] }, "a clear double pinch minimises even in front of the face")
check((0..<100).allSatisfy { _ in inFront([gapTo(0.5, 0.5, 1), gapTo(0.3, 0.3, 1), gapTo(0.3, 0.6, 0.3), gapTo(0.6, 0.6, 1), shut, gapTo(0.45, 0.45, 0.15), shut, gapTo(0.5, 0.5, 0.5)]) == [] }, "resting and fidgeting at the face does nothing")
print("info  talking with a loose, moving hand sets something off in \(mistakes(toFace: false, knowsFace: true)) of 300")
// MARK: questions, notes, searches on one site

do {
    let apps = ["Safari", "Notes", "Google Chrome"]
    let want: [(String, [VoiceCommand]?)] = [
        ("Who won the last Formula One championship?", [.init(.question, name: "Who won the last Formula One championship")]), ("What's the weather like in Dubai today", [.init(.question, name: "What's the weather like in Dubai today")]),
        ("Can you tell me how old the universe is?", [.init(.question, name: "Can you tell me how old the universe is")]), ("Search the web and tell me who won the match", [.init(.question, name: "who won the match")]),
        ("Who directed Inception and when was it released?", [.init(.question, name: "Who directed Inception and when was it released")]),
        ("Open YouTube", [.init(.open, name: "YouTube")]), ("Open YouTube and open another tab for cooking ideas", [.init(.open, name: "YouTube"), .init(.search, name: "cooking ideas")]), ("open another tab for Gmail", [.init(.open, name: "Gmail")]),
        ("Search for lofi music on YouTube", [.init(.search, name: "lofi music", on: "youtube")]), ("open YouTube and search for lofi music in the search bar", [.init(.search, name: "lofi music", on: "youtube")]),
        ("search YouTube for transformer explainers", [.init(.search, name: "transformer explainers", on: "youtube")]), ("find me funny videos about cats", [.init(.search, name: "funny cats", on: "youtube")]), ("look up flights to Goa", [.init(.search, name: "flights to Goa")]),
        ("Write a note saying buy milk and open the parcel", [.init(.note, name: "buy milk and open the parcel")]), ("make a note to call Sam then book a table", [.init(.note, name: "to call Sam then book a table")]), ("write me a short note about stoicism", [.init(.note, name: "stoicism", on: "draft")]),
        // Things on the page, and things to play.
        ("just play the first video on YouTube", [.init(.play, nth: 1)]), ("Play the second one", [.init(.play, nth: 2)]), ("open the third video", [.init(.play, nth: 3)]), ("can you play the first video that comes up", [.init(.play, nth: 1)]), ("no, the second one", [.init(.click, nth: 2)]),
        ("open the first result", [.init(.click, on: "result", nth: 1)]), ("play the next video", [.init(.play, nth: VoiceCommand.next)]), ("video number four", [.init(.play, nth: 4)]), ("click on the last link", [.init(.click, on: "result", nth: -1)]),
        ("play Your Only Limit Is Your Mind", [.init(.play, name: "Your Only Limit Is Your Mind")]), ("play the video called stop and go on YouTube please", [.init(.play, name: "stop and go")]), ("Can you play a specific video titled How Transformers Work", [.init(.play, name: "How Transformers Work")]),
        ("play some jazz and make it full screen", [.init(.play, name: "jazz"), .init(.enlarge)]), ("put on some lofi music", [.init(.play, name: "lofi music")]), ("play the one by 3Blue1Brown", [.init(.play, name: "3Blue1Brown")]),
        ("open YouTube and search for lofi and play the first video", [.init(.play, name: "lofi", nth: 1)]), ("search YouTube for jazz piano then play the second one", [.init(.play, name: "jazz piano", nth: 2)]),
        ("search on this YouTube your only limit is your mind", [.init(.search, name: "your only limit is your mind", on: "youtube")]), ("click on subscribe", [.init(.click, name: "subscribe")]), ("press the sign in button", [.init(.click, name: "sign in", on: "button")]), ("skip the ad", [.init(.click, name: "skip", on: "button")]),
        ("play Coldplay on Spotify", [.init(.search, name: "Coldplay", on: "spotify")]), ("play", [.init(.playPause)]), ("pause the video", [.init(.playPause)]), ("play it", [.init(.playPause)]), ("play the music", [.init(.playPause)]), ("go to the next desktop", [.init(.nextDesktop)]), ("google the best pizza", [.init(.search, name: "the best pizza", on: "web")]),
        // Still commands, or nobody's question.
        ("convert ten miles to kilometres", [.init(.question, name: "convert ten miles to kilometres")]), ("the population of Japan please", [.init(.question, name: "the population of Japan please")]),
        ("where did my window go", nil), ("can you scroll down", [.init(.scrollDown)]), ("could you minimise this window", [.init(.minimise)]), ("are you free on Thursday", nil), ("tell Sam I'm late", nil), ("what does this page say", nil)]
    let off = want.filter { VoiceCommand.direct($0.0, apps: apps) != $0.1 }
    check(off.isEmpty, "questions, notes and site searches are told apart from commands \(off.map { "\($0.0) -> \(VoiceCommand.direct($0.0, apps: apps)?.map { "\($0.action.rawValue):\($0.name):\($0.on)" } ?? [])" })")
    check(SiteSearch.url("rock & roll? 100%", on: "youtube")?.absoluteString == "https://www.youtube.com/results?search_query=rock%20%26%20roll%3F%20100%25", "search words cannot change the address")
    var t = SpokenText(), got: [String] = []
    for bit in ["Dr. Smith said it's 3.5 per", "cent. That is **up** from [last year](https://a.b/c). ", "[laugh] See https://x.y/z\nThe end"] { got += t.add(bit) }
    got += t.finish()
    check(got == ["Dr. Smith said it's 3.5 percent.", "That is up from last year.", "See", "The end"], "answers are cut into whole sentences without links or marks \(got)")
    let long = String(repeating: "a fairly long clause that goes on, ", count: 9) + "and ends."
    var l = SpokenText(); _ = l.add(long)
    let pieces = l.finish()
    check(pieces.allSatisfy { $0.count <= 125 } && pieces.joined(separator: " ") == long, "long sentences are split without losing a word")
}

// MARK: choosing on a page

do {
    let page = [PageItem(.button, "Search"), PageItem(.button, "Search with your voice"), PageItem(.link, "Shop groceries today", url: "https://www.youtube.com/watch?v=adadad1"), PageItem(.button, "My Ad Centre"),
        PageItem(.link, "Transformers, the tech behind LLMs | Deep Learning Chapter 5 27 minutes", url: "https://www.youtube.com/watch?v=aaaaaa1&pp=x", by: "3Blue1Brown"), PageItem(.link, "Transformers, the tech behind LLMs", url: "https://www.youtube.com/watch?v=aaaaaa1"),
        PageItem(.link, "Tiny trick", url: "https://www.youtube.com/shorts/ssssss1"), PageItem(.link, "How does a Transformer work 6 minutes, 30 seconds", url: "https://www.youtube.com/watch?v=bbbbbb1", by: "The Engineering Mindset"),
        PageItem(.link, "GCSE Physics - How Transformers Work 4 minutes", url: "https://www.youtube.com/watch?v=cccccc1", by: "Cognito"), PageItem(.button, "Subscribe")]
    let v = Picker.videos(page)
    check(v == [4, 7, 8], "the first video is the first real one, not an advert or a Short \(v)")
    check(Picker.at(1, of: 3, after: nil) == 0 && Picker.at(-1, of: 3, after: nil) == 2 && Picker.at(VoiceCommand.next, of: 3, after: 0) == 1 && Picker.at(VoiceCommand.next, of: 3, after: 2) == nil && Picker.at(4, of: 3, after: nil) == nil, "first, last and next lead to the right one")
    let said: [(String, Int?)] = [("3Blue1Brown", 4), ("three blue one brown transformers tech behind LLMs", 4), ("the engineering mindset", 7), ("GCSE physics", 8), ("gcse fysics how transformers work", 8), ("cooking pasta", nil)]
    let off = said.filter { Picker.find($0.0, in: page, among: v) != $0.1 }
    check(off.isEmpty, "a video is found by its title or channel, also if misheard \(off.map { "\($0.0) -> \(String(describing: Picker.find($0.0, in: page, among: v)))" })")
    check(Picker.find("search", in: page, among: Array(page.indices)) == 0 && Picker.find("subscribe", in: page, among: Array(page.indices)) == 9, "a button is found by its words")
    check(["Skip", "Skip Ad", "Skip Ads"].allSatisfy { Picker.skipsAd(PageItem(.button, $0)) } && !Picker.skipsAd(PageItem(.button, "Skip navigation")), "skipping an advert presses nothing else")
    check(["Buy now", "Place your order", "Delete", "Send"].allSatisfy(Picker.risky) && !["Subscribe", "Play", "Skip", "Next"].contains(where: Picker.risky), "never presses buttons that cost money, send or delete")
    let html = #"<script>var ytInitialData = {"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"a":[{"adSlot":{}},{"videoRenderer":{"videoId":"xYz12345678","title":{"runs":[{"text":"One; two"}]},"ownerText":{"runs":[{"text":"Me"}]}}},{"videoRenderer":{"videoId":"q\"/evil","title":{}}}]}}}};</script>"#
    check(YouTube.videos(inPage: html) == [YouTube.Video(id: "xYz12345678", title: "One; two", by: "Me")], "reads videos from a results page")
    var c = Conversation(); c.asked("Who is Kimi Antonelli", now: 0)
    check(c.fill("it", now: 5) == "Kimi Antonelli" && c.fill("jazz", now: 5) == "jazz" && c.fill("it", now: 5000) == "it", "\"a video about him\" means who you just asked about")
}

// MARK: spoken replies

if let d = try? Data(contentsOf: URL(filePath: "Resources/Replies/replies.json")), let index = try? JSONSerialization.jsonObject(with: d) as? [String: [[String: String]]] {
    func reply(_ a: VoiceCommand.Action, _ r: String, _ ok: Bool) -> String? { Replies.key(a, r, worked: ok) { index[$0] != nil } }
    // Every message in the app that a voice command can end with.
    let source = ["Windows", "AppController"].compactMap { try? String(contentsOfFile: "Sources/Alfred/\($0).swift", encoding: .utf8) }.joined()
    let failures = source.matches(of: #/worked: false, text: "([^"]+)"/#).map { String($0.1) } + source.matches(of: #/return \("([^"]+)", false\)/#).map { String($0.1) }
        + ["Only one desktop here", "This is the last desktop", "This is the first desktop"]
    check(failures.count > 10 && failures.allSatisfy { index[reply(.enlarge, $0, false) ?? ""] != nil }, "every failure has a spoken reply (\(failures.count)); in general words: \(failures.filter { reply(.enlarge, $0, false) == "failed" })")
    let done: [(VoiceCommand.Action, String)] = [(.minimise, "Minimised"), (.restore, "Brought back"), (.enlarge, "Full screen"), (.enlarge, "Already full screen"), (.enlarge, "Enlarged"), (.shrink, "Left full screen"),
        (.closeWindow, "Closed"), (.newTab, "New tab"), (.closeTab, "Close tab"), (.search, "Search"), (.screen, "Laptop"), (.screen, "Q24i-20"), (.open, "Opened Safari"), (.open, "Opened Downloads"), (.open, "Opened web.whatsapp.com"), (.open, "Opened Some Unknown App")]
    let silent = done.filter { index[reply($0.0, $0.1, true) ?? ""] == nil }
    check(silent.isEmpty, "everything done has a spoken reply \(silent.map(\.1))")
    check(reply(.open, "Opened Safari", true) == "open safari" && reply(.open, "Opened Some Unknown App", true) == "opened", "names what it opened if it can say the name")
    check(reply(.scrollDown, "Scroll down", true) == nil && reply(.scrollDown, "Nothing to scroll here", false) == "no scroll", "silent about scrolling, unless it fails")
    check(Replies.whole(["open safari", "full"], worked: true) == "all" && Replies.whole(["open safari", "no window"], worked: false) == "no window", "several steps get one reply")
    let missing = index.values.joined().filter { !FileManager.default.fileExists(atPath: "Resources/Replies/\($0["file"]!)") }
    check(missing.isEmpty, "every recording is there (\(index.count) replies)")
    let words = index.values.joined().compactMap { $0["words"] }
    check(words.allSatisfy { VoiceCommand.afterWakeWord($0) == nil }, "no reply sounds like a call to Alfred")
} else { check(false, "the recorded replies are missing") }

// MARK: things that are not your hand

let you = FacePlace(x: 0.9, y: 0.75, eyes: 0.1)
/// A small hand-like thing that never moves, as something on a wall may look.
func thing(_ t: Double) -> HandFrame { small(hand(t, x: 0, y: 0, two: true), to: CGPoint(x: 1.4, y: 0.6), by: 0.35) }
func small(_ h: HandFrame, to: CGPoint, by k: Double) -> HandFrame {
    var j: [HandFrame.Joint: CGPoint] = [:]
    for i in HandFrame.Joint.allCases { if let p = h[i] { j[i] = CGPoint(x: to.x + p.x * k, y: to.y + p.y * k) } }
    return HandFrame(time: h.time, points: j)
}
func watch(_ seconds: Double, _ make: (Double) -> ([HandFrame], FacePlace)) -> [HandGesture] {
    let r = GestureRecognizer()
    return (0..<Int(seconds * 30)).compactMap { i in let t = Double(i) / 30, (h, f) = make(t); return r.update(at: t, h, face: f) }
}
check(watch(20) { t in (Int(t * 30) % 7 < 4 ? [hand(t, x: 0.6, y: 0.45, two: true)] : [thing(t)], you) }.isEmpty, "the picture flipping between your hand and a thing that looks like one does nothing")
check(watch(20) { t in ([hand(t, x: 0.6, y: 0.45, two: true), hand(t, x: 1.2, y: Int(t * 30) % 5 < 2 ? 0.5 : 0.4, two: true)], you) }.isEmpty, "two raised hands do not turn into a swipe")
check(watch(20) { t in let x = 0.9 + 0.25 * sin(t * 5); return ([hand(t, x: x - 0.1, y: 0.4, two: true)], FacePlace(x: x, y: 0.75, eyes: 0.1)) }.isEmpty, "a \"hand\" that moves along with your head does nothing")
check(watch(20) { t in ([hand(t, x: 0.9 + 0.3 * sin(t * 5), y: -0.05, two: true)], you) }.isEmpty, "a hand down at the desk does nothing")
check(watch(3) { t in ([thing(t), hand(t, x: t < 1.5 ? 1.1 : t < 1.62 ? 1.1 - (t - 1.5) * 2.5 : 0.8, y: 0.4, two: true)], you) } == [.swipeRight], "a real swipe still works with that thing in view")

// MARK: real recordings

/// Deliberate gestures from real use, as finger positions. Every one must keep working, so that a fix for one gesture
/// cannot break another. build.sh runs this before it replaces the app.
// Recordings of real hands say something about their owner, so they are not part of the project.
let recordings = ownChecks.appendingPathComponent("gestures.json")
if let all = try? JSONDecoder().decode([Recorded].self, from: Data(contentsOf: recordings)) {
    for one in all {
        let r = GestureRecognizer()
        var got: [(at: Double, gesture: HandGesture)] = [], last = one.frames[0].time
        for (i, f) in one.frames.enumerated() {
            for t in stride(from: last + 0.034, to: min(f.time - 0.02, last + 2), by: 0.034) { _ = r.update(at: t, []) }
            last = f.time
            if let g = r.update(at: f.time, [f], face: one.faces.isEmpty ? nil : one.faces[i]) { got.append((f.time, g)) }
        }
        let false_ = got.filter { g in one.never?.contains { $0[0] < g.at && g.at < $0[1] } ?? false }
        if one.never != nil { check(false_.isEmpty, "\(one.name): nothing happens in the moments that went wrong" + (false_.isEmpty ? "" : ", but \(false_.map(\.gesture.rawValue))")) }
        if !one.swipes { got.removeAll { $0.gesture == .swipeLeft || $0.gesture == .swipeRight } }
        got.removeAll { g in one.maybe?.contains { $0.gesture == g.gesture && abs($0.at - g.at) < 0.7 } ?? false }
        var missed: [String] = []
        for w in one.want {
            if let i = got.firstIndex(where: { $0.gesture == w.gesture && abs($0.at - w.at) < 0.6 }) { got.remove(at: i) }
            else { missed.append(String(format: "%.1f %@", w.at - one.frames[0].time, w.gesture.rawValue)) }
        }
        let extra = got.map { String(format: "%.1f %@", $0.at - one.frames[0].time, $0.gesture.rawValue) }
        check(missed.count <= one.mayMiss ?? 0 && extra.count <= one.mayAdd ?? 0,
              "\(one.name): \(one.want.count - missed.count) of \(one.want.count) gestures" + (missed.isEmpty ? "" : ", missed \(missed)") + (extra.isEmpty ? "" : ", extra \(extra)"))
    }
    checkEffort(all)
} else if FileManager.default.fileExists(atPath: recordings.path) { check(false, "your recorded gestures can be read") }

exit(failures == 0 ? 0 : 1)
