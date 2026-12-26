import AppKit
import AVFoundation
import Carbon.HIToolbox
import AlfredCore
import ServiceManagement

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let speeds: [(name: String, dwell: Double)] = [("Fast", 0.12), ("Balanced", 0.2), ("Calm", 0.4)]

    private let camera = Camera()
    private let pointer = Pointer()
    private let switcher = GazeSwitcher(dwell: 0.2)
    private let defaults = UserDefaults.standard
    private var item: NSStatusItem!
    private var hotKey: HotKey?, voiceKey: HotKey?
    private var voiceControl: Any?   // Voice, which needs macOS 26
    private var displays = Display.connected()
    private var calibrated: CalibrationResult?
    private var calibration: Calibration?
    private var pending: String?         // screen to move to once the mouse is free
    /// Camera and microphone are off while any of these holds. Kept apart: a nudge of the mouse wakes the screens of a locked Mac.
    private var dark = false, locked = Machine.locked, elsewhere = false   // elsewhere: someone else is using this Mac
    private var asleep: Bool { dark || locked || elsewhere }
    private var faceVisible = false
    private var recognised = false
    private let windows = Windows()
    private let follower = GazeFollower()
    private let recognizer = GestureRecognizer()
    private var handSeenAt = -Double.infinity, handRaisedAt = -Double.infinity
    private var clicks: [Sample] = []
    private var lastClick = 0.0, jumpedAt = -Double.infinity, unlearned = 0
    private let badge = GestureBadge()
    private var practice: Practice?
    private var facePlace: FacePlace?
    private var lookedAt = -Double.infinity             // at any screen
    private var recentHands: [HandFrame] = []
    private var looks: [Double] = []                                       // when it looked for hands, in the last second
    private var lastGesture: (gesture: HandGesture, display: Display, result: Windows.Outcome, seen: SeenGesture, at: Date)?
    private var mistakeKey: HotKey?, keepKey: HotKey?
    private var escapedAt = 0.0
    private let seenQueue = DispatchQueue(label: "alfred.seen", qos: .utility)
    private var engagedSince: TimeInterval?
    private var recentFeatures: [[Double]] = []
    private var frameAt = -Double.infinity, seeking = false                // the last picture from the camera, and whether there should be one
    private var access = (camera: AVAuthorizationStatus.notDetermined, windows: false)

    /// With one screen there is nothing to choose between: gestures and voice need no calibration.
    private var single: Bool { displays.count == 1 }
    private var current: String? { single ? displays[0].id : switcher.current }

    /// Follow your gaze within a screen too, in the directions calibration showed to be reliable.
    private var within: Bool {
        get { defaults.object(forKey: "within") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "within") }
    }
    private var gestures: Bool {
        get { defaults.object(forKey: "gestures") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "gestures") }
    }
    private var reversed: Bool {
        get { defaults.bool(forKey: "reverseSwipe") }
        set { defaults.set(newValue, forKey: "reverseSwipe") }
    }

    private var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    private static let file = URL.applicationSupportDirectory.appending(path: "Alfred/calibration.json")
    private static let clicksFile = URL.applicationSupportDirectory.appending(path: "Alfred/clicks.json")

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        switcher.dwell = defaults.object(forKey: "dwell") as? Double ?? 0.2
        calibrated = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(CalibrationResult.self, from: $0) }.flatMap { $0.isSound ? $0 : nil }
        clicks = (try? Data(contentsOf: Self.clicksFile)).flatMap { try? JSONDecoder().decode([Sample].self, from: $0) }?.filter(\.isSound) ?? []
        if let better = calibrated?.adjusted(clicks: clicks) { calibrated = better }
        log("started, Accessibility \(Windows.allowed ? "allowed" : "not allowed"), gestures \(gestures ? "on" : "off")\(problem.map { ", but: " + $0 } ?? "")")
        Task { [weak self] in
            for wait in [10, 110] { // once warmed up, and once settled
                try? await Task.sleep(for: .seconds(wait))
                if let self, self.seeking { self.log("camera: \(self.camera.pace.came) pictures a second, \(self.camera.pace.lost) more lost") }
            }
        }
        camera.onFrame = { [weak self] in self?.receive($0, $1) }
        hotKey = HotKey(kVK_ANSI_G, pressed: { [weak self] in MainActor.assumeIsolated { self?.toggle() } })
        mistakeKey = HotKey(kVK_ANSI_Z, pressed: { [weak self] in MainActor.assumeIsolated { self?.undoMistake() } })
        setUpVoice()
        observeSystem()

        Task {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            refresh()
            begin()
        }
    }

    /// The first time: calibrate if there is something to tell apart, then try the gestures, then ask for what they need.
    private func begin() {
        guard allowed, selectedCamera != nil else { return }
        if !single, calibrated == nil { return calibrate() }
        if gestures, !defaults.bool(forKey: "practised") { return practise() }
        if gestures, !Windows.allowed { Windows.askForAccess() }
    }

    private func observeSystem() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated(action) }
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            guard let self else { return }
            self.calibration?.close(with: nil)
            self.displays = Display.connected()
            self.refresh()
        }
        on(.default, AVCaptureDevice.wasConnectedNotification) { [weak self] in self?.refresh() }
        on(.default, AVCaptureDevice.wasDisconnectedNotification) { [weak self] in self?.camera.forgetLost(); self?.refresh() }
        on(.default, AVCaptureSession.runtimeErrorNotification) { [weak self] in
            Task { try? await Task.sleep(for: .seconds(2)); self?.refresh() }
        }
        // Camera off whenever you are not at the desk.
        let workspace = NSWorkspace.shared.notificationCenter
        on(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] in self?.dark = true; self?.refresh() }
        on(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.dark = false; self?.checkLock() }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.elsewhere = true; self?.refresh() }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.elsewhere = false; self?.checkLock() }
        on(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")) { [weak self] in self?.locked = true; self?.refresh(); self?.checkLock(after: 1) }
        on(DistributedNotificationCenter.default(), .init("com.apple.screenIsUnlocked")) { [weak self] in self?.checkLock() }
    }

    /// Any program can send the messages about locking, so macOS itself has the last word. It may take a moment to know.
    private func checkLock(after wait: Double = 0) {
        Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            for _ in 0..<20 {
                locked = Machine.locked
                if !locked { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            refresh()
        }
    }

    // MARK: state

    private var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    private var selectedCamera: AVCaptureDevice? {
        let all = Camera.available()
        // A calibration only holds for the camera it was made with, so don't quietly fall back to another one.
        if let name = defaults.string(forKey: "camera") ?? calibrated?.camera {
            let mine = all.first { $0.localizedName == name }
            return single ? mine ?? all.first : mine
        }
        return all.first
    }

    /// Why Alfred can't follow your eyes right now, or nil if it can.
    private var problem: String? {
        if !allowed { return "Needs camera access" }
        guard let camera = selectedCamera else { return "Camera is not connected" }
        if displays.isEmpty { return "No screen" }
        if single { return nil }
        guard let calibrated, calibrated.camera == camera.localizedName else { return "Needs calibration" }
        if !displays.allSatisfy({ calibrated.model.screens.contains($0.id) }) { return "New screen: calibrate again" }
        return nil
    }

    private func refresh() {
        switcher.reset()
        follower.reset()
        recentFeatures = []
        pending = nil
        if #available(macOS 26, *), let v = voiceControl as? Voice { // never listen to a locked Mac
            v.alwaysOn = handsFree && !asleep
            let wanted = keeps
            if asleep { v.keep(false); keeps = wanted } else if wanted { v.keep(true, quietly: true) }
        }
        if let device = selectedCamera, allowed, !asleep, calibration != nil || practice != nil || (enabled && problem == nil && (gestures || !single)) {
            if !seeking { frameAt = ProcessInfo.processInfo.systemUptime }
            seeking = true
            camera.start(device, hands: practice != nil || (gestures && calibration == nil),
                         face: calibration != nil ? .full : .saving)
        } else {
            seeking = false
            camera.stop()
        }
        updateIcon()
    }

    private func updateIcon() {
        item.button?.image = MenuIcon.image(paused: !enabled, problem: enabled && problem != nil)
        item.button?.toolTip = "Master Bruce: \(status)"
    }

    private var status: String {
        if !enabled { return "Paused" }
        if let problem { return problem }
        if seeking, ProcessInfo.processInfo.systemUptime - frameAt > 5 { return "No picture from the camera" }
        if single { return gestures ? (Windows.allowed ? "One screen: gestures and voice" : "Gestures need Accessibility access") : "One screen: voice" }
        if !faceVisible { return "Can't see your face" }
        if !recognised { return "You're looking away" }
        guard let name = displays.first(where: { $0.id == switcher.current })?.name else { return "Watching" }
        return "Looking at \(name)"
    }

    // MARK: every camera frame

    private func receive(_ face: Camera.Face, _ hands: [HandFrame]?) {
        frameAt = ProcessInfo.processInfo.systemUptime
        var features: [Double]?, checked = true
        switch face {
        case .found(let f): features = f
        case .missing: break
        case .skipped: checked = false
        }
        if checked { faceVisible = features != nil }
        if let calibration { if checked { calibration.receive(features) }; return }
        if let place = features.flatMap({ FacePlace(features: $0, aspect: camera.aspect) }) { facePlace = place } // the last one known, as a hand can hide it
        if let practice { if let hands { practice.receive(hands, face: facePlace, at: ProcessInfo.processInfo.systemUptime) }; return }
        guard enabled, !asleep, problem == nil else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if single { // facing the camera is looking at the screen
            if features != nil { lookedAt = now }
            if gestures, let hands { handle(hands, at: now) }
            return
        }
        guard let model = calibrated?.model else { return }
        pointer.remember(in: displays)

        let raw = features.flatMap(model.predict)
        if raw != nil { lookedAt = now }
        if gestures {
            if let hands { handle(hands, at: now) }
            // Your eyes may follow your hand, so stay on this screen until the gesture is over.
            if recognizer.engaged || now - handRaisedAt < 1 {
                if engagedSince == nil { engagedSince = now }
                if now - engagedSince! < 3 { return }
            } else { engagedSince = nil }
        }
        guard checked else { return }

        var probabilities = raw
        recognised = probabilities != nil
        // Ignore calibrated screens that are currently unplugged.
        if let p = probabilities {
            let present = p.filter { entry in displays.contains { $0.id == entry.key } }
            let sum = present.values.reduce(0, +)
            probabilities = sum > 0.2 ? present.mapValues { $0 / sum } : nil
        }
        if let features, recognised { recentFeatures = (recentFeatures + [features]).suffix(5) } else { recentFeatures = [] }
        learnFromClick(features, at: now)
        camera.gaze(changing: FacePacer.hintsAtChange(probabilities, current: switcher.current))
        if let screen = switcher.update(at: now, probabilities: probabilities) {
            pending = screen
            follower.reset()
        }
        if let target = pending, !Pointer.isBusy {
            pending = nil
            if let display = displays.first(where: { $0.id == target }) { pointer.jump(to: display, spot: spot(on: target)) }
            jumpedAt = now
        } else if pending == nil {
            followWithinScreen(at: now)
        }
    }

    private func handle(_ hands: [HandFrame], at now: TimeInterval) {
        looks = looks.filter { now - $0 < 1 } + [now]
        recentHands = recentHands.filter { now - $0.time < 3 } + hands
        let g = recognizer.update(at: now, hands, face: facePlace)
        if recognizer.seesHand {
            // Raising a hand can cover your face or draw your eyes: the screen you were looking at is the one you mean.
            if now - handSeenAt > 0.7 { handRaisedAt = now }
            handSeenAt = now
        }
        if let g { perform(g, at: now) } else if let g = recognizer.refused {
            log("\(g.rawValue): ignored, hand at your face")
            keep(SeenGesture(at: Date(), gesture: g, face: facePlace, hands: recentHands, refused: true))
        }
    }

    /// When you click, you are looking at that screen. This keeps the calibration right as you shift in your chair.
    private func learnFromClick(_ features: [Double]?, at now: TimeInterval) {
        let clicked = now - CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown)
        guard clicked > lastClick + 0.3 else { return }
        lastClick = clicked
        // Skip old clicks, and any just after we moved the pointer ourselves: that move may have been the mistake.
        guard let features, now - clicked < 0.4, clicked - jumpedAt > 1, now - handSeenAt > 1,
              let screen = displays.first(where: { $0.bounds.contains(Pointer.location) })?.id else { return }
        clicks.append(Sample(screen: screen, pass: 2, features: features))
        for d in displays where clicks.filter({ $0.screen == d.id }).count > 40 {
            clicks.remove(at: clicks.firstIndex { $0.screen == d.id }!)
        }
        unlearned += 1
        guard unlearned >= 5, let base = calibrated else { return }
        unlearned = 0
        let clicks = clicks
        Task {
            let better = await Task.detached(priority: .utility) { base.adjusted(clicks: clicks) }.value
            guard let calibrated, calibrated.samples.count == base.samples.count, calibration == nil else { return }
            try? JSONEncoder().encode(clicks).write(to: Self.clicksFile, options: .atomic)
            if let better { self.calibrated = better } else {
                self.clicks = [] // they contradict the calibration: start over rather than make it worse
                log("clicks did not fit the calibration and were dropped")
            }
        }
    }

    /// Rough place you are looking at, averaged over the last few frames.
    private func spot(on screen: String) -> [Double?] {
        guard within, let model = calibrated?.positions?[screen], !recentFeatures.isEmpty else { return [nil, nil] }
        let n = Double(recentFeatures.count)
        return model.predict(recentFeatures[0].indices.map { i in recentFeatures.reduce(0) { $0 + $1[i] } / n })
    }

    private func followWithinScreen(at now: TimeInterval) {
        guard within, recognised, let screen = switcher.current, let model = calibrated?.positions?[screen],
              let display = displays.first(where: { $0.id == screen }) else { return }
        let target = follower.update(at: now, spot: spot(on: screen), error: model.error)
        // The mouse always wins: while you use it, wherever you look now becomes the new starting point.
        if Pointer.isBusy || Pointer.inUse(within: 1) { follower.hold(); return }
        if let target { pointer.slide(to: target, on: display) }
    }

    private func perform(_ gesture: HandGesture, at now: TimeInterval) {
        let sliding = gesture == .swipeLeft || gesture == .swipeRight
        guard let display = displays.first(where: { $0.id == current }) else {
            return log("\(gesture.rawValue): ignored, not sure which screen you are looking at")
        }
        guard Windows.allowed else { return log("\(gesture.rawValue): ignored, no Accessibility permission") }
        guard !windows.busy else { return log("\(gesture.rawValue): ignored, still finishing the last one") }
        // Hiding or bringing up a window by mistake is annoying, so those take more certainty than a slide.
        guard sliding || now - lookedAt < 1.5 else { return log("\(gesture.rawValue): ignored, you were not looking at a screen") }
        // Hands on the mouse or keyboard are not gesturing.
        guard !Pointer.isBusy, !Pointer.inUse(within: sliding ? 0.5 : 1) else { return log("\(gesture.rawValue): ignored, mouse or keyboard in use") }
        badge.show(gesture, on: display) // at once; checking the result takes a moment
        let seen = SeenGesture(at: Date(), gesture: gesture, face: facePlace, hands: recentHands), rate = looks.count, pace = camera.pace // below 25 or so, gestures get hard
        Task {
            let result: Windows.Outcome
            switch gesture {
            case .swipeLeft, .swipeRight: result = await swipe(left: gesture == .swipeLeft, on: display)
            case .doublePinch: result = await windows.minimise(on: display)
            case .spread: result = await windows.enlarge(on: display)
            case .lift: result = windows.restore(on: display) ? .init(worked: true, text: "Brought back") : .init(worked: false, text: "Nothing is minimised")
            }
            if !result.worked { badge.show(gesture, on: display, saying: result.text) }
            log("\(gesture.rawValue) on \(display.name): \(result.worked ? "" : "failed, ")\(result.text) (looked \(rate) times a second; camera \(pace.came), lost \(pace.lost))")
            keep(seen)
            lastGesture = (gesture, display, result, seen, Date())
        }
    }

    /// "That wasn't me": puts back what the last gesture did, and sets its recording aside so it can be made impossible.
    private func undoMistake() {
        guard let l = lastGesture, Date().timeIntervalSince(l.at) < 120 else { return log("mistake reported, but no recent gesture") }
        lastGesture = nil
        keep(l.seen, in: "mistakes.json")
        log("\(l.gesture.rawValue) was a mistake, says the user")
        Task {
            var undone = true
            if l.result.worked {
                switch (l.gesture, l.result.text) {
                case (.swipeLeft, _): undone = await swipe(left: false, on: l.display).worked
                case (.swipeRight, _): undone = await swipe(left: true, on: l.display).worked
                case (_, "Minimised"): undone = windows.restore(on: l.display)
                case (_, "Brought back"): undone = await windows.minimise(on: l.display).worked
                case (_, "Full screen"): undone = await windows.shrink(on: l.display).worked
                default: break
                }
            }
            badge.show(l.gesture, on: l.display, saying: undone ? "Undone and noted" : "Noted")
        }
    }
    @objc private func reportMistake() { undoMistake() }

    private func swipe(left: Bool, on display: Display) async -> Windows.Outcome {
        // Like a trackpad: the desktop moves with your hand, so moving right reveals the one on the left.
        await slide(toNext: left != reversed, on: display)
    }

    private func slide(toNext next: Bool, on display: Display) async -> Windows.Outcome {
        pointer.jump(to: display) // in case you had moved the mouse to another screen
        return await Windows.slide(toNext: next, on: display)
    }

    /// The last gestures as the camera saw them: joint positions, never images. Without these, a gesture that went off by
    /// mistake cannot be studied. Kept on this Mac, at most 80.
    private struct SeenGesture: Codable { let at: Date; let gesture: HandGesture; let face: FacePlace?; let hands: [HandFrame]; var refused: Bool? = nil }
    private func keep(_ seen: SeenGesture, in name: String = "gestures-seen.json") {
        let file = Self.file.deletingLastPathComponent().appending(path: name)
        seenQueue.async {
            let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([SeenGesture].self, from: $0) } ?? []
            try? JSONEncoder().encode((old + [seen]).suffix(80)).write(to: file, options: .atomic)
        }
    }

    /// What gestures did, so that problems in real use can be traced. Kept on this Mac; starts over at 200 KB.
    private func log(_ text: String) {
        let file = Self.file.deletingLastPathComponent().appending(path: "gestures.log")
        let line = Data("\(Date().formatted(.iso8601)) \(text)\n".utf8)
        if let h = try? FileHandle(forWritingTo: file), let size = try? h.seekToEnd(), size < 200_000 {
            try? h.write(contentsOf: line)
            try? h.close()
        } else { try? line.write(to: file) }
    }

    // MARK: voice

    private var handsFree: Bool {
        get { defaults.bool(forKey: "handsFree") }
        set { defaults.set(newValue, forKey: "handsFree") }
    }

    /// Keep Listening. Remembered, so it is there again after a restart.
    private var keeps: Bool {
        get { defaults.bool(forKey: "keepListening") }
        set { defaults.set(newValue, forKey: "keepListening") }
    }
    @objc private func toggleKeep() {
        guard #available(macOS 26, *), let v = voiceControl as? Voice else { return }
        v.keep(!v.kept)
    }

    private var speaks: Bool {
        get { defaults.object(forKey: "speaks") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "speaks") }
    }

    private var answersOn: Bool {
        get { defaults.object(forKey: "answers") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "answers") }
    }
    @objc private func toggleAnswers() {
        answersOn.toggle()
        if #available(macOS 26, *) { (voiceControl as? Voice)?.answersOn = answersOn }
    }

    private let assistant = Assistant()

    // For `--test act`.
    func testing() { displays = Display.connected() }
    var numbered: Bool { assistant.marks.shown }
    func menuItem(_ said: String, on d: Display) async -> String? { await assistant.menuItem(said, on: d) }
    func drawn(to file: String) -> String {
        assistant.marks.save(to: file)
        return assistant.marks.all.enumerated().map { "   \($0.offset + 1) \($0.element.kind) \($0.element.label.prefix(30))" }.prefix(60).joined(separator: "\n")
    }

    private func setUpVoice() {
        guard #available(macOS 26, *) else { return }
        let v = Voice()
        v.display = { [weak self] in self?.target }
        v.perform = { [weak self] in await self?.perform($0, on: $1) ?? ("Not ready", false) }
        v.log = { [weak self] in self?.log($0) }
        voiceControl = v
        voiceKey = HotKey(kVK_ANSI_V, pressed: { MainActor.assumeIsolated { v.press() } }, released: { MainActor.assumeIsolated { v.release() } })
        keepKey = HotKey(kVK_ANSI_L, pressed: { MainActor.assumeIsolated { v.keep(!v.kept) } })
        v.onKept = { [weak self] in self?.keeps = $0 }
        v.onDenied = { [weak self] in self?.handsFree = false; (self?.voiceControl as? Voice)?.alwaysOn = false }
        v.page = { [weak self] in
            guard let self, Windows.allowed, let d = $0 ?? self.target, let p = await self.assistant.look(d) else { return Voice.Here(numbered: self?.assistant.marks.shown == true) }
            return Voice.Here(items: p.items, last: self.assistant.talk.lastField(self.assistant.now), title: p.title, view: await self.assistant.view(d), talk: await self.assistant.talkedAbout(d), numbered: self.assistant.marks.shown)
        }
        v.menu = { [weak self] in
            guard let self, Windows.allowed, let d = $1 ?? self.target else { return nil }
            return await self.assistant.menuItem($0, on: d)
        }
        v.tell = { [weak self] in
            guard let self, let d = $1 ?? self.target else { return nil }
            return await self.assistant.tell($0, on: d)
        }
        v.told = { [weak self] in if let self, let d = $2 ?? self.target { await self.assistant.told($0, $1, on: d) } }
        // Escape twice stops everything, as people expect.
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let code = e.keyCode, at = e.timestamp
            MainActor.assumeIsolated {
                guard let self, code == UInt16(kVK_Escape), !Windows.lastKeyWasOurs else { return }
                self.assistant.marks.hide()
                if at - self.escapedAt < 0.6 { self.escapedAt = 0; v.stop() } else { self.escapedAt = at }
            }
        }
        v.called = { [weak self] in if Windows.allowed { self?.assistant.prepare($0) } }
        v.asked = { [weak self] in self?.assistant.wondered($0) }
        assistant.log = { [weak self] in self?.log($0) }
        v.speaks = speaks
        v.answersOn = answersOn
        v.prepare()
        v.alwaysOn = handsFree
        if keeps { v.keep(true, quietly: true) }
    }

    /// The screen you are looking at, or the one with the pointer when Alfred can't tell. So voice works without a camera too.
    private var target: Display? {
        displays.first { enabled && $0.id == current } ?? displays.first { $0.bounds.contains(Pointer.location) } ?? displays.first
    }

    /// `place` is the screen you were looking at when you called, so that glancing at the pill or elsewhere while
    /// speaking does not change what you meant.
    func perform(_ command: VoiceCommand, on place: Display?) async -> (String, Bool) {
        guard !Machine.locked else { return ("The Mac is locked", false) }
        guard let display = place ?? target else { return ("No screen", false) }
        if command.action == .open {
            if let opened = Apps.open(command.name) { return ("Opened \(opened)", true) }
            if Windows.allowed, let done = await assistant.open(command.name, on: display) { return done }
            return ("I can't find “\(command.name)”", false)
        }
        if command.action == .search { return await assistant.search(command, on: display) }
        if command.action == .note {
            var text = command.name.prefix(1).uppercased() + command.name.dropFirst()
            if command.on == "draft", #available(macOS 26, *), let v = voiceControl as? Voice {
                guard let written = await v.draft(command.name) else { return ("No answer", false) }
                text = written
            }
            return await Notes.add(text)
        }
        if command.action == .screen {
            let places = displays.map { ScreenPlace(id: $0.id, name: $0.name, bounds: $0.bounds, laptop: $0.name == "Laptop") }
            guard let place = ScreenPlace.find(command.name, in: places, from: display.id),
                  let to = displays.first(where: { $0.id == place.id }) else { return ("There is no such screen", false) }
            pointer.jump(to: to)
            Windows.focus(on: to)
            return (to.name, true)
        }
        // These need no permission.
        switch command.action {
        case .lock, .screenOff: return await Machine.lock(off: command.action == .screenOff)
        case .sleep: return await Machine.sleep()
        case .volume: return Machine.volume(command.nth ?? 50)
        case .hideNumbers: assistant.marks.hide(); return ("Numbers hidden", true)
        case .leave: assistant.promised = nil; return ("Left alone", true)
        case .showDesktop: return await Machine.missionControl("1") ? ("Desktop", true) : ("I can't do that", false)
        case .allWindows: return await Machine.missionControl() ? ("All windows", true) : ("I can't do that", false)
        default: break
        }
        guard Windows.allowed else {
            Windows.askForAccess()
            return ("Allow Master Bruce under Accessibility first", false)
        }
        if command.action != .numbers, command.action != .point { assistant.marks.hide() }
        switch command.action {
        case .numbers: return await assistant.number(on: display)
        case .point: return await assistant.point(command, on: display)
        case .menu: return await assistant.menu(command, on: display)
        case .key: return await assistant.key(command, on: display)
        case .quit, .closeApp:
            let app = command.name.isEmpty ? Windows.content(on: display).flatMap { NSRunningApplication(processIdentifier: $0.pid) } : Apps.running(command.name)
            guard let app else { return ("\(command.name.isEmpty ? "Nothing" : command.name) isn’t open", false) }
            if command.action == .quit { return pair(await Windows.quit(app)) }
            guard let w = Windows.window(of: app.processIdentifier) else { return ("No window to close here", false) }
            return pair(await windows.close(w))
        case .place:
            var other: Display?
            if command.on == "screen" {
                let places = displays.map { ScreenPlace(id: $0.id, name: $0.name, bounds: $0.bounds, laptop: $0.name == "Laptop") }
                guard let p = ScreenPlace.find(command.name, in: places, from: display.id) else { return ("There is no such screen", false) }
                guard p.id != display.id else { return ("It’s on that screen already", true) }
                other = displays.first { $0.id == p.id }
            }
            return pair(await windows.place(command, on: display, to: other))
        case .screenshot: Windows.press(kVK_ANSI_3, [.maskCommand, .maskShift]); return (command.title, true)
        case .brighter, .darker:
            for _ in 0..<3 { Windows.pressMedia(command.action == .brighter ? 2 : 3) }
            return (command.title, true)
        case .play: return await assistant.play(command, on: display)
        case .click: return await assistant.click(command, on: display)
        case .change: return await assistant.change(command, on: display)
        case .scrollDown, .scrollUp, .scrollTop, .scrollBottom:
            let end = command.action == .scrollTop || command.action == .scrollBottom
            let down = command.action == .scrollDown || command.action == .scrollBottom
            let pages = command.amount == .little ? 0.35 : command.amount == .lot ? 2.5 : 0.75
            guard Windows.scroll(on: display, pages: end ? nil : pages, down: down) else { return ("Nothing to scroll here", false) }
            return (command.title, true)
        case .closeTab: return pair(await windows.closeTab(on: display))
        case .back, .forward, .newTab:
            // The key goes to the active app, so it must be this one.
            guard let w = Windows.content(on: display), await Windows.bring(w) else { return ("No window here", false) }
            let key = [.back: kVK_ANSI_LeftBracket, .forward: kVK_ANSI_RightBracket][command.action] ?? kVK_ANSI_T
            // Some keyboards have no [ without holding another key. ⌘← does the same in browsers.
            if Keyboard.code(key, layout: Keyboard.current()) != nil { Windows.press(key) } else { Windows.press(command.action == .back ? kVK_LeftArrow : kVK_RightArrow) }
            return (command.title, true)
        case .louder, .quieter:
            for _ in 0..<3 { Windows.pressMedia(command.action == .louder ? 0 : 1) }
            return (command.title, true)
        case .mute: Windows.pressMedia(7); return (command.title, true)
        case .playPause: Windows.pressMedia(16); return (command.title, true)
        case .nextDesktop, .previousDesktop:
            let o = await slide(toNext: command.action == .nextDesktop, on: display)
            return o.worked ? (command.title, true) : pair(o)
        case .swipeLeft, .swipeRight:
            let o = await swipe(left: command.action == .swipeLeft, on: display)
            return o.worked ? (command.title, true) : pair(o)
        case .minimise: return pair(await windows.minimise(on: display))
        case .enlarge: return pair(await windows.enlarge(on: display))
        case .shrink: return pair(await windows.shrink(on: display))
        case .closeWindow: return pair(command.on == "either" ? await windows.closeEither(on: display) : await windows.close(on: display))
        case .restore: return windows.restore(on: display) ? ("Brought back", true) : ("Nothing is minimised", false)
        case .open, .search, .screen, .again, .question, .note, .none, .lock, .screenOff, .sleep, .volume, .hideNumbers, .leave, .showDesktop, .allWindows: return ("I can't do that", false)
        }
    }

    private func pair(_ o: Windows.Outcome) -> (String, Bool) { (o.text, o.worked) }

    @objc private func toggleHandsFree() {
        handsFree.toggle()
        if #available(macOS 26, *) { (voiceControl as? Voice)?.alwaysOn = handsFree && !asleep }
    }

    @objc private func toggleSpeaks() {
        speaks.toggle()
        if #available(macOS 26, *) { (voiceControl as? Voice)?.speaks = speaks }
    }

    @objc private func speak() {
        guard #available(macOS 26, *), let v = voiceControl as? Voice else { return }
        v.press()
        v.release()
    }

    // MARK: actions

    @objc private func toggle() {
        enabled.toggle()
        refresh()
    }

    @objc private func toggleWithin() {
        within.toggle()
        follower.reset()
    }

    @objc private func toggleGestures() {
        // Already on but not allowed yet: ask again rather than switch it off.
        if gestures && !Windows.allowed { Windows.askForAccess(); return }
        gestures.toggle()
        if gestures && !Windows.allowed { Windows.askForAccess() }
        refresh()
    }

    @objc private func toggleReversed() { reversed.toggle() }

    @objc private func practise() {
        if let practice { practice.show(); return }
        guard calibration == nil, allowed, selectedCamera != nil else { return }
        let p = Practice(session: camera.session) { [weak self] in
            self?.practice = nil
            self?.refresh()
            // Now it is clear what the permission is for.
            if let self, self.gestures, !Windows.allowed { Windows.askForAccess() }
        }
        practice = p
        defaults.set(true, forKey: "practised")
        refresh()
        p.open()
    }

    @objc private func calibrate() {
        guard calibration == nil, practice == nil else { return }
        guard allowed else { openCameraSettings(); return }
        guard !single else { return }
        // Asked for by hand: a camera that is gone should not stand in the way of a new calibration.
        guard let device = selectedCamera ?? Camera.available().first else { return }
        if device != selectedCamera { defaults.set(device.localizedName, forKey: "camera") }
        let c = Calibration(displays: displays, session: camera.session, cameraName: device.localizedName) { [weak self] result in
            guard let self else { return }
            self.calibration = nil
            if let result { self.save(result) }
            self.refresh()
            // First time: show the gestures where nothing can go wrong.
            if result != nil, self.gestures, !self.defaults.bool(forKey: "practised") { self.practise() }
        }
        calibration = c
        refresh()
        c.open()
    }

    private func save(_ result: CalibrationResult) {
        calibrated = result
        clicks = []
        unlearned = 0
        try? FileManager.default.removeItem(at: Self.clicksFile)
        enabled = true
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(result).write(to: Self.file, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func openCameraSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }

    @objc private func chooseSpeed(_ sender: NSMenuItem) {
        switcher.dwell = Self.speeds[sender.tag].dwell
        defaults.set(switcher.dwell, forKey: "dwell")
    }

    @objc private func chooseCamera(_ sender: NSMenuItem) {
        defaults.set(sender.title, forKey: "camera")
        refresh()
        if calibrated?.camera != sender.title { calibrate() }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = (camera: AVCaptureDevice.authorizationStatus(for: .video), windows: Windows.allowed)
        if now != access { access = now; refresh() } // allowed in System Settings meanwhile
        updateIcon()
        func add(_ title: String, _ action: Selector?, key: String = "", on: Bool = false, to target: NSMenu? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.state = on ? .on : .off
            (target ?? menu).addItem(i)
            return i
        }
        _ = add(status, nil)
        menu.addItem(.separator())
        let follow = add("Follow My Eyes", #selector(toggle), key: "g", on: enabled)
        follow.keyEquivalentModifierMask = [.control, .option]
        _ = add("Follow Within Screens" + (calibrated?.positions == nil ? " (calibrate again)" : ""),
                calibrated?.positions == nil ? nil : #selector(toggleWithin), on: within)
        _ = add("Hand Gestures" + (gestures && !Windows.allowed ? " (allow Accessibility…)" : ""), #selector(toggleGestures), on: gestures)
        let wrong = add("That Wasn’t Me: Undo Last Gesture", lastGesture.map { Date().timeIntervalSince($0.at) < 120 } == true ? #selector(reportMistake) : nil, key: "z")
        wrong.keyEquivalentModifierMask = [.control, .option]
        _ = add("Practice Gestures…", allowed ? #selector(practise) : nil)
        if voiceControl != nil {
            let speak = add("Speak a Command (hold and talk)", #selector(speak), key: "v")
            speak.keyEquivalentModifierMask = [.control, .option]
            let keep = add("Keep Listening", #selector(toggleKeep), key: "l", on: keeps)
            keep.keyEquivalentModifierMask = [.control, .option]
            _ = add("Listen for “Alfred, …”", #selector(toggleHandsFree), on: handsFree)
            _ = add("Speak Replies", #selector(toggleSpeaks), on: speaks)
            _ = add("Answer Questions" + (Answers.available ? " (asks Claude, online)" : " (needs Claude Code)"), Answers.available ? #selector(toggleAnswers) : nil, on: Answers.available && answersOn)
        } else { _ = add("Voice Commands (need macOS 26)", nil) }
        _ = add("Reverse Swipe Direction", #selector(toggleReversed), on: reversed)
        if allowed { _ = add("Calibrate…" + (single ? " (needs two screens)" : ""), single ? nil : #selector(calibrate)) }
        else { _ = add("Allow Camera Access…", #selector(openCameraSettings)) }
        menu.addItem(.separator())

        let speed = NSMenu()
        for (i, s) in Self.speeds.enumerated() {
            add(s.name, #selector(chooseSpeed), on: abs(switcher.dwell - s.dwell) < 0.01, to: speed).tag = i
        }
        add("Speed", nil).submenu = speed
        let cameras = NSMenu()
        for device in Camera.available() {
            _ = add(device.localizedName, #selector(chooseCamera), on: device == selectedCamera, to: cameras)
        }
        add("Camera", nil).submenu = cameras
        _ = add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Master Bruce", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }
}
