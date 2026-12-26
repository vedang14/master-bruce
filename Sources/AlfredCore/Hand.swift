import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// The joints of one raised hand, in units of frame height with y pointing up. No image data.
/// x is as the camera sees it: moving your hand to your right makes x smaller.
public struct HandFrame: Codable {
    public enum Joint: Int, CaseIterable, Codable {
        case wrist, thumbTip, indexMCP, indexPIP, indexTip, middleMCP, middlePIP, middleTip
        case ringMCP, ringPIP, ringTip, littleMCP, littlePIP, littleTip
    }
    public let time: Double
    let joints: [[Double]]      // by Joint.rawValue; empty when not seen
    public let sure: Double?    // how sure the detector is, 0...1; missing in recordings made before version 0.13

    public init(time: Double, points: [Joint: CGPoint], sure: Double? = nil) {
        self.time = time
        self.sure = sure
        joints = Joint.allCases.map { j in points[j].map { [Double($0.x), Double($0.y)] } ?? [] }
    }

    public subscript(_ j: Joint) -> CGPoint? {
        let p = joints[j.rawValue]
        return p.count == 2 ? CGPoint(x: p[0], y: p[1]) : nil
    }
    /// Somewhere between two looks at the same hand; `u` runs from 0 to 1.
    static func between(_ a: HandFrame, _ b: HandFrame, _ u: Double) -> HandFrame {
        var points: [Joint: CGPoint] = [:]
        for j in Joint.allCases {
            if let p = a[j], let q = b[j] { points[j] = CGPoint(x: p.x + (q.x - p.x) * u, y: p.y + (q.y - p.y) * u) }
        }
        return HandFrame(time: a.time + (b.time - a.time) * u, points: points, sure: b.sure)
    }
    func distance(_ a: Joint, _ b: Joint) -> Double? {
        guard let p = self[a], let q = self[b] else { return nil }
        return hypot(p.x - q.x, p.y - q.y)
    }

    /// Hand size, so gestures work at any distance from the camera. The knuckle row helps when the palm is tilted.
    var palm: Double? {
        guard let length = distance(.wrist, .middleMCP) else { return nil }
        return max(length, (distance(.indexMCP, .littleMCP) ?? 0) * 1.3)
    }

    private func extended(_ tip: Joint, _ pip: Joint) -> Bool? {
        guard let t = distance(tip, .wrist), let p = distance(pip, .wrist) else { return nil }
        return t > p * 1.1
    }

    /// Index and middle finger out and not pointing down, ring finger folded. The little finger is not checked: seen from
    /// above it often looks straight when it is folded.
    public var twoFingersUp: Bool {
        guard extended(.indexTip, .indexPIP) == true, extended(.middleTip, .middlePIP) == true,
              extended(.ringTip, .ringPIP) != true,
              let tip = self[.indexTip], let base = self[.indexMCP] else { return false }
        return tip.y - base.y > -0.3 * abs(tip.x - base.x) // a flick can end with the fingers pointing sideways
    }

    /// Index and middle finger straight, whatever the others seem to do: a fast hand is often misread there.
    var twoFingersOut: Bool { extended(.indexTip, .indexPIP) == true && extended(.middleTip, .middlePIP) == true }

    /// Only the index finger out, pointing up.
    public var pointingUp: Bool {
        guard extended(.indexTip, .indexPIP) == true, extended(.middleTip, .middlePIP) == false,
              extended(.ringTip, .ringPIP) != true, let tip = self[.indexTip], let base = self[.indexMCP] else { return false }
        return tip.y - base.y > abs(tip.x - base.x)
    }

    /// Thumb to index fingertip, in palms: about 0.2 when touching, 1 or more when wide open.
    /// nil unless the hand is raised with the index finger out, so a fist or a hand on the mouse is not a pinch.
    public var pinchGap: Double? {
        guard let palm, palm > 0, let gap = distance(.thumbTip, .indexTip), let reach = distance(.indexTip, .wrist),
              reach > 0.9 * palm, let tip = self[.indexTip], let wrist = self[.wrist], tip.y > wrist.y else { return nil }
        return gap / palm
    }
}

/// Where your face is, in the same units as `HandFrame`. A hand at the mouth, nose or chin looks a lot like a pinch.
public struct FacePlace: Codable {
    public let x: Double, y: Double     // between the eyes
    public let eyes: Double             // distance between them
    public init(x: Double, y: Double, eyes: Double) { self.x = x; self.y = y; self.eyes = eyes }

    /// From the numbers in `Feature`, which are fractions of the picture's width and height.
    public init?(features f: [Double], aspect: Double = 16.0 / 9) {
        guard f.count == Feature.allCases.count else { return nil }
        self.init(x: f[Feature.faceX.rawValue] * aspect, y: f[Feature.faceY.rawValue], eyes: f[Feature.eyeDistance.rawValue] * aspect)
    }

    /// Forehead to just below the chin, ear to ear.
    func covers(_ p: CGPoint) -> Bool {
        abs(p.x - x) < 1.3 * eyes && p.y < y + 1.5 * eyes && p.y > y - 2.2 * eyes
    }
    /// The fingers that would be pinching are at the face.
    public func isTouched(by hand: HandFrame) -> Bool {
        [.indexTip, .thumbTip].contains { hand[$0].map(covers) ?? false }
    }
}

/// Saves power: looks for a hand a few times a second, and at every camera frame while one is moving or has two
/// fingers up. A hand that just rests in view is checked at an in-between rate.
public struct HandPacer {
    private var last = -Double.infinity
    private var seen: (time: Double, hand: HandFrame)?
    private var activeUntil = -Double.infinity

    public init() {}

    public func isDue(at now: Double) -> Bool {
        let gap = now < activeUntil ? 0 : seen != nil ? 0.09 : 0.19
        return now - last >= gap
    }

    /// A hand is moving: every picture counts now, and everything else can wait.
    public func isActive(at now: Double) -> Bool { seen != nil && now < activeUntil }

    public mutating func checked(at now: Double, _ hand: HandFrame?) {
        last = now
        guard let hand else {
            if let s = seen, now - s.time > 0.5 { seen = nil }
            return
        }
        var moving = seen == nil || hand.twoFingersUp || hand.pointingUp // a hand that has just appeared may be about to gesture
        if let old = seen?.hand, let palm = hand.palm {
            for joint in [HandFrame.Joint.indexTip, .thumbTip] {
                if let a = old[joint], let b = hand[joint], hypot(a.x - b.x, a.y - b.y) > 0.2 * palm { moving = true }
            }
        }
        if moving { activeUntil = now + 1 }
        seen = (now, hand)
    }
}

public final class HandExtractor {
    private let sequence = VNSequenceRequestHandler()
    private static let names: [(HandFrame.Joint, VNHumanHandPoseObservation.JointName)] = [
        (.wrist, .wrist), (.thumbTip, .thumbTip), (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleTip, .middleTip), (.ringMCP, .ringMCP),
        (.ringPIP, .ringPIP), (.ringTip, .ringTip), (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleTip, .littleTip),
    ]
    public init() {}

    public func extract(from buffer: CVPixelBuffer, at time: Double) -> [HandFrame] {
        extract(time, aspect: Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer))) {
            try self.sequence.perform($0, on: buffer)
        }
    }
    public func extract(from image: CGImage, at time: Double) -> [HandFrame] {
        extract(time, aspect: Double(image.width) / Double(image.height)) { try self.sequence.perform($0, on: image) }
    }

    private func extract(_ time: Double, aspect: Double, perform: ([VNRequest]) throws -> Void) -> [HandFrame] {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        guard (try? perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { o -> HandFrame? in
            guard let all = try? o.recognizedPoints(.all) else { return nil }
            var points: [HandFrame.Joint: CGPoint] = [:]
            let sure = all.values.reduce(0) { $0 + Double($1.confidence) } / Double(max(all.count, 1))
            for (joint, name) in Self.names {
                if let p = all[name], p.confidence > 0.3 { points[joint] = CGPoint(x: p.x * aspect, y: p.y) }
            }
            return points[.wrist] == nil ? nil : HandFrame(time: time, points: points, sure: sure)
        }
    }
}

/// Follows one hand from frame to frame.
///
/// The detector also sees hands in a face, clothes, a chair or someone further back, and reports them in any order. Taking
/// whichever is highest made the "hand" leap across the picture whenever that changed, which looks like a very fast swipe.
public struct HandTracker {
    static let smallest = 1.4    // a palm against the distance between your eyes; 1.5 in reality, and nearer the camera is larger
    static let lowest = 4.2      // knuckles below the eyes, in eye distances: about the collarbone
    static let settle = 0.2      // a hand that has just appeared does not gesture yet
    static let patience = 0.6
    static let reach = 1.0, speed = 12.0   // how far a hand gets between two looks: palms, and palms a second
    private var last: (time: Double, hand: HandFrame, palm: Double)?
    private var since = 0.0
    /// The distance between your eyes when you face the camera. It looks shorter with your head turned.
    private var eyes = 0.0, eyesAt = 0.0

    public private(set) var isNew = false          // not the hand of the last frame: forget everything about that one
    public private(set) var settled = false

    public init() {}

    private static func middle(_ h: HandFrame) -> CGPoint? { h[.middleMCP] ?? h[.indexMCP] }

    public mutating func follow(_ hands: [HandFrame], at now: Double, face: FacePlace?, busy: Bool) -> HandFrame? {
        isNew = false
        if let face {
            eyes = max(face.eyes, eyes * pow(0.5, (now - eyesAt) / 60))
            eyesAt = now
        }
        let good = hands.filter { h in
            guard let palm = h.palm, palm > 0, let at = Self.middle(h) else { return false }
            guard let face, eyes > 0 else { return true }
            return palm > Self.smallest * eyes && at.y > face.y - Self.lowest * eyes
        }
        func tip(_ h: HandFrame) -> Double { Double(h[.indexTip]?.y ?? 0) }
        let highest = good.max { tip($0) < tip($1) }
        if let l = last, now - l.time < Self.patience {
            // Even a flick moves the knuckles only a little from one frame to the next.
            // The nearest of three points, as one of them is sometimes misread.
            func away(_ h: HandFrame) -> Double {
                [HandFrame.Joint.wrist, .middleMCP, .indexTip].compactMap { j in
                    guard let a = h[j], let b = l.hand[j] else { return nil }
                    return hypot(a.x - b.x, a.y - b.y) / l.palm
                }.min() ?? .infinity
            }
            let reach = min(Self.reach + Self.speed * (now - l.time), 3)
            let same = good.filter { away($0) < reach && (0.5...2).contains($0.palm! / l.palm) }.min { away($0) < away($1) }
            if let same, busy || tip(same) + l.palm >= tip(highest!) {
                last = (now, same, same.palm!)
                settled = now - since >= Self.settle
                return same
            }
            // It may be back in the next frame. Another hand only takes over when nothing is under way.
            if same == nil, busy || highest == nil || now - l.time < 0.15 { return nil }
        }
        guard let highest else { return nil }
        last = (now, highest, highest.palm!)
        since = now
        isNew = true
        settled = Self.settle <= 0
        return highest
    }
}

public enum HandGesture: String, Codable {
    case swipeLeft, swipeRight   // as you see it
    case doublePinch, spread
    case lift                    // index finger up, hand rising
}

/// Turns hand frames into gestures. Tuned on a recording of real use (see NOTES.md).
///
/// A swipe is a quick flick: speed matters, not distance. The hand then drifts back to where it started,
/// and that return is never a swipe. Fingers often open just before a pinch, so opening them only counts
/// as a spread if they had been resting together and then stay open.
public final class GestureRecognizer {
    static let flickTime = 0.25, flickTravel = 0.6     // seconds, palms
    static let mostly = 0.5                            // of a flick, both fingers are out
    static let swingBack = 0.4                         // too soon for a deliberate swipe the other way
    static let overshoot = 1.5, slow = 2.0             // a hand swinging back: palms past its start, palms a second
    static let returnTime = 3.0                        // how long the hand may hold before coming back
    static let closed = 0.3, reopened = 0.42, wide = 1.2    // thumb to index finger, palms
    static let place = 0.8                             // a pinching hand stays where it is, palms
    // Many people hold their hand up in front of their face, so where the hand is says little. How clearly a gesture is made
    // does: a hand resting at the mouth or chin hovers half open. At the face, only clear ones count.
    static let tight = 0.2, clearlyTight = 0.18                      // fingertips really touch
    static let clearlyOpen = 0.55, openBefore = 0.75  // between two pinches, and shortly before the first
    static let clearRest = 0.45                         // seconds together before a spread
    static let afterFace = 0.6                         // a hand leaving the face still counts as at the face
    static let doubleTime = 0.65                       // from the first pinch to the second
    static let restBeforeSpread = 0.25, openForSpread = 0.28
    static let release = 1.2                           // letting go this soon after a double pinch is not a spread

    private struct Point { let time: Double; var x: Double; let y: Double; let pose, out: Bool }
    private var heads: [(time: Double, x: Double)] = []
    private var palms: [(time: Double, size: Double)] = []
    private var track: [Point] = []
    private var lastPose = -Double.infinity
    private var lastFlick: (gesture: HandGesture, time: Double)?
    private var rising: [(time: Double, tip: Double, base: Double)] = []
    private var pointing: (since: Double, last: Double, y: Double)?
    private var pointedAt = -Double.infinity           // steadily, before rising
    private var stillMoving = false                    // one long swipe must not count twice
    private var lastSwipe: (gesture: HandGesture, time: Double, home: Double)?
    private var goingBack: (gesture: HandGesture, home: Double)?   // past its start and still on the same way

    private var closedFrames = 0
    private var closedSince: Double?                   // fingertips are together
    private var firstPinch: Double?                    // could still become a double pinch
    private var openedAt: Double?                      // could still become a spread
    private var doublePinchedAt: Double?
    private var lastPinchFrame = -Double.infinity
    private var lastTogether = -Double.infinity
    private var quietUntil = -Double.infinity
    private var gaps: [Double] = []                    // while the fingertips are together
    private var blip: Double?                          // when they seemed to open
    private var step = 0.0                             // since the last look
    private var clear = false                          // the gesture just found was made clearly
    private var widest = 0.0                           // since the fingers last opened
    private var recentGaps: [(time: Double, gap: Double)] = []
    private var openFirst = false                      // wide open shortly before the first pinch
    private var firstTight = 0.0                       // how close the fingertips got in it
    /// Recognised, but not acted on because the hand is at the face. For the log.
    public private(set) var refused: HandGesture?
    private var atFace = -Double.infinity
    private var firstPlace = CGPoint.zero              // where the first pinch, or the resting fingers, were

    public init() {}

    /// A gesture may be under way, so this is no time to change screens.
    public private(set) var engaged = false

    private var tracker = HandTracker()
    /// The hand being followed, if any: raised, and of a believable size.
    public private(set) var hand: HandFrame?
    public var seesHand: Bool { hand != nil }

    public func update(at now: Double, _ hands: [HandFrame], face: FacePlace? = nil) -> HandGesture? {
        refused = nil
        heads.removeAll { now - $0.time > 1 }
        if let face { heads.append((now, face.x)) }
        hand = tracker.follow(hands, at: now, face: face, busy: engaged)
        if tracker.isNew { startOver(); before = nil }
        guard let hand else { return read(now, nil, face) }
        defer { before = (now, hand) }
        sparse = false
        step = before.map { now - $0.time } ?? 0
        // Pictures get lost: in dim light, on a busy Mac, or because a fast hand is blurred. Fill in the way between.
        if let b = before, now - b.time > Self.lost, now - b.time < Self.bridge {
            sparse = true
            let steps = Int(((now - b.time) / 0.033).rounded())
            for i in 1..<max(steps, 1) {
                let u = Double(i) / Double(steps), at = b.time + (now - b.time) * u
                if let g = read(at, HandFrame.between(b.hand, hand, u), face, filled: true) { return g }
            }
        }
        return read(now, hand, face)
    }
    static let lost = 0.045, bridge = 0.25            // seconds between two looks
    private var before: (time: Double, hand: HandFrame)?
    private var sparse = false                         // pictures were lost just before this one

    private func startOver() {
        palms = []; track = []; rising = []; recentGaps = []
        lastPose = -.infinity; lastTogether = -.infinity
        lastSwipe = nil; goingBack = nil; stillMoving = false; pointing = nil; pointedAt = -.infinity
        forgetPinch()
    }

    private func read(_ now: Double, _ hand: HandFrame?, _ face: FacePlace?, filled: Bool = false) -> HandGesture? {
        defer { engaged = now - lastPose < 0.4 || firstPinch.map { now - $0 < Self.doubleTime } ?? false || openedAt != nil || rising.count >= 2 }
        track.removeAll { now - $0.time > 1 }
        palms.removeAll { now - $0.time > 1 }
        guard let hand, let palm = hand.palm, palm > 0 else {
            if now - lastPinchFrame > 0.4 { forgetPinch() }
            return nil
        }
        if let face, face.isTouched(by: hand) { atFace = now }
        // The palm looks smaller when tilted or misread for a frame, so use one of the larger recent readings.
        palms.append((now, palm))
        let size = palms.map(\.size).sorted()[palms.count * 3 / 4]
        if let g = swipe(now, hand, size) {
            forgetPinch()
            quietUntil = now + 0.6
            return g
        }
        if filled { return nil }   // these need fingertips that were really seen together
        let nearFace = now - atFace <= Self.afterFace
        // Opening a pinch also raises the index finger.
        if let gap = hand.pinchGap, gap < Self.reopened { lastTogether = now }
        if lift(now, hand, size), now >= quietUntil, now - lastTogether > 1 {
            // A finger going up to the face looks the same, and no clearer form of this one is known yet.
            if nearFace { refused = .lift; return nil }
            forgetPinch()
            quietUntil = now + 1
            return .lift
        }
        guard let g = pinch(now, hand, size), now >= quietUntil else { return nil }
        if nearFace, !clear { refused = g; return nil }
        quietUntil = now + 0.5
        return g
    }

    // MARK: swipe

    private func swipe(_ now: Double, _ hand: HandFrame, _ size: Double) -> HandGesture? {
        // Both fingertips together: pinching moves the index finger only.
        guard let a = hand[.indexTip], let b = hand[.middleTip] else { return nil }
        let pose = hand.twoFingersUp
        if pose { lastPose = now }
        let here = Point(time: now, x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, pose: pose, out: hand.twoFingersOut)
        track.append(here)

        if let s = lastSwipe {
            let back = (here.x - s.home) / size * (s.gesture == .swipeRight ? 1 : -1)
            if now - s.time > Self.returnTime { lastSwipe = nil }
            else if now - s.time > 0.15, back > -0.3 {   // home again: ready for the next one
                lastSwipe = nil
                goingBack = (s.gesture, s.home)
                // The next flick may already be under way: measure it from home, not from where the return began.
                for i in track.indices { track[i].x = s.gesture == .swipeRight ? max(track[i].x, s.home) : min(track[i].x, s.home) }
            }
        }
        if goingBack != nil, let was = track.last(where: { now - $0.time >= 0.09 }), abs(here.x - was.x) / size / (now - was.time) < Self.slow { goingBack = nil }
        // Blur can break the pose for a few frames, so it only has to show up around the flick.
        let recent = track.filter { now - $0.time < 0.4 }
        guard recent.filter(\.pose).count >= 2, Double(recent.filter(\.out).count) >= Self.mostly * Double(recent.count) else { return nil }
        let start = track.filter { now - $0.time <= Self.flickTime }.max { abs(here.x - $0.x) < abs(here.x - $1.x) }!
        let dx = (here.x - start.x) / size, dy = (here.y - start.y) / size
        if abs(dx) < 0.25 { stillMoving = false }
        guard abs(dx) > Self.flickTravel, abs(dy) < 0.8 * abs(dx), tracker.settled else { return nil }
        // Something that moves along with your head is not a hand: part of your face, hair or clothes.
        if let was = heads.last(where: { $0.time <= start.time }) ?? heads.first, let head = heads.last,
           (head.x - was.x) / (here.x - start.x) > 0.4 { return nil }

        let g: HandGesture = dx < 0 ? .swipeRight : .swipeLeft
        // Swinging back often goes past the start. In one go it only counts as a swipe if it goes well past.
        if let b = goingBack, b.gesture != g, abs(here.x - b.home) < Self.overshoot * size { return nil }
        if let s = lastSwipe, s.gesture != g || stillMoving { return nil }
        stillMoving = true
        // Swinging back past the starting point is still the return, not a new swipe.
        if let f = lastFlick, f.gesture != g, now - f.time < Self.swingBack { return nil }
        lastSwipe = (g, now, start.x)
        lastFlick = (g, now)
        return g
    }

    // MARK: lift

    private func lift(_ now: Double, _ hand: HandFrame, _ size: Double) -> Bool {
        rising.removeAll { now - $0.time > 0.4 }
        guard hand.pointingUp, let tip = hand[.indexTip], let base = hand[.indexMCP] else { return false }
        // Any hand on its way up may have its index finger out. A deliberate one points first, then rises.
        if let p = pointing, now - p.last < 0.2, abs(Double(base.y) - p.y) < 0.25 * size {
            pointing!.last = now
            if now - p.since > 0.25 { pointedAt = now }
        } else { pointing = (now, now, Double(base.y)) }
        rising.append((now, tip.y, base.y))
        // The knuckle has to rise too: opening a pinch moves only the fingertip.
        guard now - pointedAt < 0.8, rising.count >= 4, let low = rising.min(by: { $0.tip < $1.tip }),
              (tip.y - low.tip) / size > 0.6, (base.y - low.base) / size > 0.35 else { return false }
        rising = []
        return true
    }

    // MARK: pinch

    private func forgetPinch() {
        closedFrames = 0; closedSince = nil; firstPinch = nil; openedAt = nil
    }

    private func pinch(_ now: Double, _ hand: HandFrame, _ size: Double) -> HandGesture? {
        // Folding two raised fingers away also brings the fingertips to the thumb.
        guard now - lastPose > 0.3, let gap = hand.pinchGap.map({ $0 * hand.palm! / size }) else {
            if now - lastPinchFrame > 0.4 { forgetPinch() }
            return nil
        }
        lastPinchFrame = now
        recentGaps.removeAll { now - $0.time > 1 }
        recentGaps.append((now, gap))
        let spot = hand[.indexMCP] ?? hand[.wrist]!
        let stayed = hypot(spot.x - firstPlace.x, spot.y - firstPlace.y) < Self.place * size

        if let since = closedSince {
            guard gap > Self.reopened else { gaps.append(gap); blip = nil; return nil }
            // One frame barely open is a misreading, not the end of a long rest.
            if blip == nil, gap < 2 * Self.reopened, now - since >= Self.restBeforeSpread { blip = now; return nil }
            // They opened when it first looked like it, or in a picture that was lost.
            let opened = blip ?? (sparse ? now - step / 2 : now)
            blip = nil
            clear = now - since >= Self.clearRest && gaps.sorted()[gaps.count / 2] < Self.tight
            firstTight = gaps.min()!
            widest = gap
            closedSince = nil
            closedFrames = 0
            // Rested together, then opened: maybe a spread. A short tap is half of a double pinch.
            let lettingGo = doublePinchedAt.map { now - $0 < Self.release } ?? false
            if now - since >= Self.restBeforeSpread, !lettingGo { openedAt = opened; firstPlace = spot }
            return nil
        }
        if gap < Self.closed {
            // A quick pinch may be in one picture only when others were lost. Then it has to be a real touch.
            closedFrames += sparse && gap < Self.tight ? 2 : 1
            guard closedFrames >= 2 else { return nil }  // ignore a single bad frame
            closedSince = now
            gaps = [gap]
            blip = nil
            openedAt = nil
            if let first = firstPinch, now - first < Self.doubleTime, stayed, openFirst || firstTight < Self.tight {
                clear = openFirst && max(firstTight, gap) < Self.clearlyTight && widest > Self.clearlyOpen
                firstPinch = nil                         // a third pinch starts again from one
                doublePinchedAt = now
                return .doublePinch
            }
            firstPinch = now
            openFirst = recentGaps.contains { $0.gap > Self.openBefore }
            firstPlace = spot
            return nil
        }
        closedFrames = 0
        widest = max(widest, gap)
        if let since = openedAt, now - since >= Self.openForSpread, gap > Self.wide {
            openedAt = nil
            firstPinch = nil
            return stayed ? .spread : nil
        }
        return nil
    }
}
