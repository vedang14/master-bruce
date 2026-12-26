import AppKit
import ApplicationServices
import AlfredCore

/// The window number behind an Accessibility window. Not in Apple's documentation, but unchanged for many years and
/// used by most window managers. If it ever fails, windows are matched by position instead.
@_silgen_name("_AXUIElementGetWindow") private func axWindowNumber(_ e: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// What gestures do to a screen. Needs the Accessibility permission.
@MainActor
final class Windows {
    private var minimised: [(window: AXUIElement, display: String, at: Date)] = []  // oldest first
    private static var lastPosted = -Double.infinity

    static var allowed: Bool { AXIsProcessTrusted() }

    static func askForAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// What happened, checked on the window itself and not just assumed.
    struct Outcome { let worked: Bool; let text: String }

    /// Changing full screen takes macOS about a second; a second request meanwhile would undo or confuse the first.
    private(set) var busy = false

    /// Minimises the front window. macOS cannot minimise a full-screen window, so that leaves full screen first.
    func minimise(on display: Display) async -> Outcome {
        guard !busy else { return Outcome(worked: false, text: "Still busy") }
        busy = true
        defer { busy = false }
        guard let w = Self.content(on: display), let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window here") }
        if Self.isFull(e) { await Self.leaveFullScreen(e) }
        for _ in 0..<6 {
            _ = Self.set(e, kAXMinimizedAttribute, kCFBooleanTrue)
            // Right after full screen macOS may accept this and then drop it, so look twice.
            if await Self.wait(0.7, until: { Self.isMinimised(e) }) {
                try? await Task.sleep(for: .milliseconds(250))
                if Self.isMinimised(e) {
                    minimised.append((e, display.id, Date()))
                    return Outcome(worked: true, text: "Minimised")
                }
            }
        }
        return Outcome(worked: false, text: "This window can’t be minimised")
    }

    /// Puts the front window in full screen. If the screen is empty, brings back what was minimised there.
    func enlarge(on display: Display) async -> Outcome {
        guard !busy else { return Outcome(worked: false, text: "Still busy") }
        busy = true
        defer { busy = false }
        guard let w = Self.content(on: display), let e = Self.element(for: w) else {
            return restore(on: display) ? Outcome(worked: true, text: "Brought back") : Outcome(worked: false, text: "No window here")
        }
        if Self.isFull(e) { return Outcome(worked: true, text: "Already full screen") }
        if Self.set(e, "AXFullScreen", kCFBooleanTrue), await Self.wait(2.5, until: { Self.isFull(e) }) { return Outcome(worked: true, text: "Full screen") }
        // Some windows have no full screen: make them as large as they go.
        let space = Self.space(on: display), before = Self.frame(e)
        var origin = space.origin, size = space.size
        if let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) {
            _ = Self.set(e, kAXPositionAttribute, position)
            _ = Self.set(e, kAXSizeAttribute, extent)
        }
        let after = Self.frame(e)
        return after != nil && after != before ? Outcome(worked: true, text: "Enlarged") : Outcome(worked: false, text: "This window can’t get larger")
    }

    /// Out of full screen, back to an ordinary window.
    func shrink(on display: Display) async -> Outcome {
        guard !busy else { return Outcome(worked: false, text: "Still busy") }
        busy = true
        defer { busy = false }
        guard let w = Self.content(on: display), let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window here") }
        guard Self.isFull(e) else { return Outcome(worked: false, text: "It isn’t in full screen") }
        await Self.leaveFullScreen(e)
        return Self.isFull(e) ? Outcome(worked: false, text: "It won’t leave full screen") : Outcome(worked: true, text: "Left full screen")
    }

    /// Closes the front window, and says so only once it is gone. The app can still ask about unsaved work.
    func close(on display: Display) async -> Outcome {
        guard let w = Self.content(on: display) else { return Outcome(worked: false, text: "No window to close here") }
        return await close(w)
    }

    func close(_ w: Window) async -> Outcome {
        guard !busy else { return Outcome(worked: false, text: "Still busy") }
        busy = true
        defer { busy = false }
        guard let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window to close here") }
        let app = Self.name(NSRunningApplication(processIdentifier: w.pid)), done = Outcome(worked: true, text: "Closed" + (app.isEmpty ? "" : " \(app)"))
        let others = Self.dialogs(w.pid)
        /// Looks twice: windows also vanish for a moment while they change.
        func gone(_ seconds: Double) async -> Bool {
            await Self.wait(seconds, until: { !Self.exists(w) }) ? await { try? await Task.sleep(for: .milliseconds(200)); return !Self.exists(w) }() : false
        }
        func press() { if let b = Self.value(e, kAXCloseButtonAttribute) { AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString) } }
        func asks() -> Bool { Self.value(e, "AXSheets").flatMap { $0 as? [AXUIElement] }?.isEmpty == false || Self.children(e).contains { Self.value($0, kAXRoleAttribute) as? String == kAXSheetRole } || Self.dialogs(w.pid) > others }
        let question = Outcome(worked: false, text: "It’s asking you something first")

        press()
        if await gone(1.4) { return done }
        if asks() { return question }
        // In full screen the button is hidden, and an app may accept the press and do nothing.
        if Self.isFull(e) {
            await Self.leaveFullScreen(e)
            press()
            if await gone(1.2) { return done }
            if asks() { return question }
        }
        // Its own menu, which goes to this window once it is in front.
        if await Self.bring(w) {
            let all = await Menus.all(w.pid)
            if let i = Menus.named(["close", "window"], all) ?? Menus.item(all, key: "w", modifiers: 1) ?? Menus.item(all, key: "w", modifiers: 0).flatMap({ Picker.words($0.title) == ["close"] ? $0 : nil }), Menus.press(i), await gone(1.5) { return done }
        }
        return asks() ? question : Outcome(worked: false, text: "This window can’t be closed")
    }

    /// For tests: what 0.16 did.
    static func rawClose(on display: Display) -> String {
        guard let w = content(on: display), let e = element(for: w), let b = value(e, kAXCloseButtonAttribute) else { return "no button" }
        let r = AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 2)
        return "full screen \(isFull(e)), macOS answered \(r == .success ? "success" : "\(r.rawValue)"), still there two seconds later: \(exists(w))"
    }

    /// "Close this": the tab if there are several, else the window.
    func closeEither(on display: Display) async -> Outcome {
        guard let w = Self.content(on: display), let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window to close here") }
        return Self.tabs(e) ?? 0 > 1 ? await closeTab(on: display) : await close(w)
    }

    /// Closes the tab in front, and looks whether it went.
    func closeTab(on display: Display) async -> Outcome {
        guard let w = Self.content(on: display), let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window here") }
        guard await Self.bring(w) else { return Outcome(worked: false, text: "The window did not come to the front") }
        let tabs = Self.tabs(e), title = Self.value(e, kAXTitleAttribute) as? String
        guard let i = Self.closesTab(await Menus.all(w.pid)) else { return Outcome(worked: false, text: "There’s no tab to close here") }
        _ = Menus.press(i)
        let went = await Self.wait(2.5, until: {
            guard Self.exists(w) else { return true }
            if let tabs, (Self.tabs(e) ?? tabs) < tabs { return true }
            return (Self.value(e, kAXTitleAttribute) as? String) != title
        })
        return went ? Outcome(worked: true, text: "Close tab") : Outcome(worked: false, text: "The tab did not close")
    }
    private static func closesTab(_ all: [Menus.Item]) -> Menus.Item? {
        Menus.named(["close", "tab"], all) ?? Menus.named(["close", "editor"], all) ?? Menus.item(all, key: "w", modifiers: 0)
    }

    /// As it is called in the Applications folder. The name an app gives itself may be another.
    static func name(_ app: NSRunningApplication?) -> String {
        guard let u = app?.bundleURL else { return app?.localizedName ?? "the app" }
        return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Asks the app to quit, as its menu does, and waits to see it go.
    static func quit(_ app: NSRunningApplication) async -> Outcome {
        let name = Self.name(app)
        guard app.terminate() else { return Outcome(worked: false, text: "\(name) did not quit") }
        if await wait(4, until: { app.isTerminated }) { return Outcome(worked: true, text: "Quit \(name)") }
        return Outcome(worked: false, text: "It’s asking you something first")
    }

    /// The front window of one app, on whichever screen.
    static func window(of pid: pid_t) -> Window? {
        for d in Display.connected() { if let w = windows(on: d).first(where: { $0.pid == pid && $0.frame.height >= 200 }) { return w } }
        return nil
    }

    /// Moves the front window: part of the screen, or another screen. Checked by where it ends up.
    func place(_ command: VoiceCommand, on display: Display, to other: Display?) async -> Outcome {
        guard !busy else { return Outcome(worked: false, text: "Still busy") }
        busy = true
        defer { busy = false }
        guard let w = Self.content(on: display), let e = Self.element(for: w) else { return Outcome(worked: false, text: "No window here") }
        let was = Self.isFull(e)
        if command.name == "side by side" {
            let two = Self.windows(on: display).filter { $0.frame.height >= 200 && $0.id != w.id }.first { Self.element(for: $0) != nil }
            guard !was, let two, let second = Self.element(for: two) else { return Outcome(worked: false, text: "There’s only one window here") }
            let a = await Self.settle(e, Self.part("left", of: Self.space(on: display))), b = await Self.settle(second, Self.part("right", of: Self.space(on: display)))
            return a && b ? Outcome(worked: true, text: "Side by side") : Outcome(worked: false, text: "One of them won’t fit")
        }
        if was { await Self.leaveFullScreen(e) }
        guard let now = Self.frame(e) else { return Outcome(worked: false, text: "This window can’t be moved") }
        if let other {
            let s = Self.space(on: other), size = CGSize(width: min(now.width, s.width), height: min(now.height, s.height))
            let to = CGRect(x: s.midX - size.width / 2, y: s.midY - size.height / 2, width: size.width, height: size.height)
            _ = await Self.settle(e, to)
            guard let f = Self.frame(e), other.bounds.contains(CGPoint(x: f.midX, y: f.midY)) else { return Outcome(worked: false, text: "This window can’t be moved") }
            if was { _ = Self.set(e, "AXFullScreen", kCFBooleanTrue); _ = await Self.wait(2.5, until: { Self.isFull(e) }) }
            return Outcome(worked: true, text: "Moved to \(other.name)")
        }
        let s = Self.space(on: display)
        let to = command.name == "centre" ? CGRect(x: s.midX - min(now.width, s.width) / 2, y: s.midY - min(now.height, s.height) / 2, width: min(now.width, s.width), height: min(now.height, s.height)) : Self.part(command.name, of: s)
        guard await Self.settle(e, to) else { return Outcome(worked: false, text: "This window won’t fit there") }
        return Outcome(worked: true, text: "Moved")
    }

    private static func part(_ name: String, of s: CGRect) -> CGRect {
        var r = s
        if name.contains("left") || name.contains("right") { r.size.width = (s.width / 2).rounded(.down) }
        if name.contains("right") { r.origin.x = s.maxX - r.width }
        if name.contains("top") || name.contains("bottom") { r.size.height = (s.height / 2).rounded(.down) }
        if name.contains("bottom") { r.origin.y = s.maxY - r.height }
        return r
    }

    /// Size, place, size again: a window may not grow beyond the screen it is still on.
    private static func settle(_ e: AXUIElement, _ to: CGRect) async -> Bool {
        var o = to.origin, z = to.size
        guard let p = AXValueCreate(.cgPoint, &o), let s = AXValueCreate(.cgSize, &z) else { return false }
        for _ in 0..<2 {
            _ = set(e, kAXSizeAttribute, s); _ = set(e, kAXPositionAttribute, p); _ = set(e, kAXSizeAttribute, s)
            // Some apps keep to whole lines of text or a smallest size.
            if await wait(0.6, until: { frame(e).map { abs($0.minX - to.minX) < 40 && abs($0.minY - to.minY) < 40 && abs($0.width - to.width) < 60 && abs($0.height - to.height) < 60 } ?? false }) { return true }
        }
        return frame(e).map { abs($0.minX - to.minX) < 60 && abs($0.minY - to.minY) < 60 } ?? false
    }

    /// Puts this window in front and active, and waits until it is: what is pressed next must not land in another app.
    static func bring(_ w: Window) async -> Bool {
        guard let e = element(for: w) else { return false }
        let app = AXUIElementCreateApplication(w.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func there() -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == w.pid else { return false }
            guard let f = value(app, kAXFocusedWindowAttribute) else { return true }
            var n: CGWindowID = 0
            return axWindowNumber(f as! AXUIElement, &n) != .success || n == w.id || value(f as! AXUIElement, kAXSubroleAttribute) as? String != kAXStandardWindowSubrole
        }
        if there() { return true }
        _ = set(e, kAXMainAttribute, kCFBooleanTrue)
        AXUIElementPerformAction(e, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: w.pid)?.activate()
        if await wait(0.5, until: there) { return true }
        _ = set(app, kAXFrontmostAttribute, kCFBooleanTrue)
        return await wait(0.7, until: there)
    }

    /// Still a window you could see. Apps that only hide it have closed it as far as you are concerned.
    private static func exists(_ w: Window) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], w.id) as? [[CFString: Any]] ?? []
        return list.first { $0[kCGWindowNumber] as? CGWindowID == w.id }?[kCGWindowIsOnscreen] as? Bool == true
    }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func dialogs(_ pid: pid_t) -> Int {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { [kAXDialogSubrole, kAXSystemDialogSubrole].contains(value($0, kAXSubroleAttribute) as? String ?? "") }.count
    }

    /// How many tabs, if the window says so. Never looks into the page.
    static func tabs(_ e: AXUIElement) -> Int? {
        var row = [e], seen = 0, count = 0
        while !row.isEmpty, seen < 500 {
            let x = row.removeFirst()
            seen += 1
            let role = value(x, kAXRoleAttribute) as? String
            if role == "AXWebArea" || role == "AXOutline" || role == "AXTable" { continue }
            if role == "AXRadioButton" || role == "AXTab", value(x, kAXSubroleAttribute) as? String == "AXTabButton" { count += 1; continue }
            row += children(x)
        }
        return count > 0 ? count : nil
    }

    private static func isFull(_ e: AXUIElement) -> Bool { value(e, "AXFullScreen") as? Bool == true }
    private static func isMinimised(_ e: AXUIElement) -> Bool { value(e, kAXMinimizedAttribute) as? Bool == true }

    private static func leaveFullScreen(_ e: AXUIElement) async {
        _ = set(e, "AXFullScreen", kCFBooleanFalse)
        _ = await wait(3, until: { !isFull(e) })
        // Then wait for the window to stop moving.
        var last = frame(e), still = 0
        for _ in 0..<30 where still < 4 {
            try? await Task.sleep(for: .milliseconds(80))
            let f = frame(e)
            still = f == last ? still + 1 : 0
            last = f
        }
    }

    private static func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds / 0.05) {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    /// Brings back the window minimised last on this screen, whether by gesture or by hand.
    /// Failing that, the last one a gesture minimised on any screen.
    func restore(on display: Display) -> Bool {
        minimised.removeAll { Self.value($0.window, kAXMinimizedAttribute) as? Bool != true } // closed or already back
        let mine = minimised.lastIndex { $0.display == display.id }
        let found = mine.map { minimised.remove(at: $0).window } ?? Self.minimisedByHand(on: display) ?? minimised.popLast()?.window
        guard let found, Self.set(found, kAXMinimizedAttribute, kCFBooleanFalse) else { return false }
        AXUIElementPerformAction(found, kAXRaiseAction as CFString)
        return true
    }

    private static func minimisedByHand(on display: Display) -> AXUIElement? {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let e = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(e, 0.2)
            for w in value(e, kAXWindowsAttribute) as? [AXUIElement] ?? []
            where value(w, kAXMinimizedAttribute) as? Bool == true {
                if let f = frame(w), display.bounds.contains(CGPoint(x: f.midX, y: f.midY)) { return w }
            }
        }
        return nil
    }

    /// The last key press was our own ⌃←/→, not you typing.
    static var lastKeyWasOurs: Bool {
        let age = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        return abs(ProcessInfo.processInfo.systemUptime - lastPosted - age) < 0.15
    }

    /// Slides this screen to the neighbouring desktop or full-screen app, using macOS's own ⌃← and ⌃→.
    /// They act on the screen with the pointer, so the pointer has to be there already.
    static func slide(toNext next: Bool, on display: Display) async -> Outcome {
        guard let shown = Spaces.position(on: display) else { pressSlide(toNext: next); return Outcome(worked: true, text: "Sent, could not check") }
        // macOS reports a slide only when it ends, about a second later, but takes further ones meanwhile. So quick swipes
        // count from where the screen is heading.
        let now = ProcessInfo.processInfo.systemUptime
        let from = heading[display.id].flatMap { now - $0.at < 1.5 && $0.index < shown.count ? $0.index : nil } ?? shown.index
        let to = next ? from + 1 : from - 1
        guard (0..<shown.count).contains(to) else {
            return Outcome(worked: false, text: shown.count == 1 ? "Only one desktop here" : next ? "This is the last desktop" : "This is the first desktop")
        }
        heading[display.id] = (to, now)
        pressSlide(toNext: next)
        // Never press again if it seems not to have moved: noticed late, that would go two desktops over.
        var arrived = false
        _ = await wait(2.5, until: {
            arrived = arrived || Spaces.position(on: display)?.index == to
            return arrived || heading[display.id]?.at != now // a later swipe has taken over
        })
        if arrived { return Outcome(worked: true, text: "Desktop \(to + 1) of \(shown.count)") }
        if heading[display.id]?.at != now { return Outcome(worked: true, text: "Went on to the next swipe") }
        heading[display.id] = nil
        return Outcome(worked: false, text: "The desktop did not move")
    }
    private static var heading: [String: (index: Int, at: Double)] = [:]

    private static func pressSlide(toNext next: Bool) {
        lastPosted = ProcessInfo.processInfo.systemUptime
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: next ? 124 : 123, keyDown: down)
            e?.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Makes the front window of a screen the active one, so typing goes there.
    static func focus(on display: Display) {
        guard let w = content(on: display) else { return }
        if let e = element(for: w) { AXUIElementPerformAction(e, kAXRaiseAction as CFString) }
        NSRunningApplication(processIdentifier: w.pid)?.activate()
    }

    /// The window you would say is in front: skips toolbars and other helpers, such as the separate toolbar strip
    /// Chrome puts over the page in full screen.
    static func content(on display: Display) -> Window? {
        let all = windows(on: display)
        return all.prefix(8).first { w in
            guard let e = element(for: w) else { return false }
            let kind = value(e, kAXSubroleAttribute) as? String
            return kind == kAXStandardWindowSubrole || kind == kAXDialogSubrole
        } ?? all.first { $0.frame.height >= 200 } ?? all.first
    }

    static func front(on display: Display) -> AXUIElement? { content(on: display).flatMap { element(for: $0) } }

    /// Scrolls the front window. `pages` counts windowfuls; nil goes all the way. False if there is no window.
    static func scroll(on display: Display, pages: Double?, down: Bool) -> Bool {
        guard let w = content(on: display) else { return false }
        let strips = windows(on: display).filter { $0.pid == w.pid && $0.id != w.id && $0.frame.height < 200 }
        let seen = w.frame.intersection(display.bounds), p = Pointer.location
        // The middle is where the main content is; sidebars and headers often do not scroll. Only if you have just
        // put the pointer somewhere yourself do you mean that place.
        let chosen = Pointer.moved(within: 6) && seen.insetBy(dx: 4, dy: 4).contains(p) && !strips.contains { $0.frame.contains(p) }
        let at = chosen ? p : CGPoint(x: seen.minX + seen.width * 0.55, y: seen.minY + seen.height * 0.55)
        if !chosen { Pointer.put(at) }
        let steps = 14, total = pages.map { $0 * seen.height } ?? 400_000
        Task {
            for i in 0..<steps {
                // Eases out, so your eyes can follow the text.
                let share = 2 * Double(steps - i) / Double(steps * (steps + 1))
                let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(total * share) * (down ? -1 : 1), wheel2: 0, wheel3: 0)
                e?.location = at
                e?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(12))
            }
        }
        return true
    }

    /// A shortcut for the front app, such as ⌘T.
    static func press(_ key: Int, _ flags: CGEventFlags = .maskCommand) {
        // `key` is a position on an American keyboard. If this one cannot type it, nothing is better than another shortcut.
        guard let key = Keyboard.code(key, layout: Keyboard.current()) else { return }
        lastPosted = ProcessInfo.processInfo.systemUptime
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    /// The keys above the numbers: 0 louder, 1 quieter, 7 mute, 16 play or pause.
    static func pressMedia(_ key: Int) {
        for down in [true, false] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: down ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: key << 16 | (down ? 0xA00 : 0xB00), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// The part of the screen not covered by the menu bar and Dock, in top-left coordinates.
    private static func space(on display: Display) -> CGRect {
        let full = display.screen.frame, free = display.screen.visibleFrame
        return CGRect(x: display.bounds.minX + free.minX - full.minX, y: display.bounds.minY + full.maxY - free.maxY,
                      width: free.width, height: free.height)
    }

    private static func close(_ a: CGRect, _ b: CGRect, within d: Double) -> Bool {
        abs(a.minX - b.minX) < d && abs(a.minY - b.minY) < d && abs(a.width - b.width) < d && abs(a.height - b.height) < d
    }

    struct Window { let id: CGWindowID; let pid: pid_t; let frame: CGRect }

    /// The screen with the active app's front window.
    static func activeDisplay() -> Display? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let front = list.first { $0[kCGWindowLayer] as? Int == 0 && $0[kCGWindowOwnerPID] as? pid_t == pid }
        guard let b = front?[kCGWindowBounds] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b) else { return nil }
        return Display.connected().first { $0.bounds.contains(CGPoint(x: f.midX, y: f.midY)) }
    }

    /// Ordinary windows mostly on this screen, front to back.
    static func windows(on display: Display) -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { w in
            guard w[kCGWindowLayer] as? Int == 0, (w[kCGWindowAlpha] as? Double ?? 1) > 0.05,
                  let id = w[kCGWindowNumber] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID] as? pid_t, pid != getpid(),
                  let bounds = w[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 80, frame.height > 80 else { return nil }
            let shared = frame.intersection(display.bounds)
            guard !shared.isNull, shared.width * shared.height > 0.5 * frame.width * frame.height else { return nil }
            return Window(id: id, pid: pid, frame: frame)
        }
    }

    /// For `--test windows`: sizes and states of the windows on every screen. No titles.
    static func describe(_ displays: [Display]) -> String {
        displays.map { d in
            let list = windows(on: d)
            return "\(d.name) \(d.bounds)\n" + list.map { "  window \($0.id) pid \($0.pid) \($0.frame)\n" }.joined() + Set(list.map(\.pid)).map { pid in
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 1)
                return (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map { e in
                    var n: CGWindowID = 0
                    _ = axWindowNumber(e, &n)
                    func canSet(_ a: String) -> Bool { var b = DarwinBoolean(false); return AXUIElementIsAttributeSettable(e, a as CFString, &b) == .success && b.boolValue }
                    return "  ax \(n) pid \(pid) \(frame(e) ?? .zero) \(value(e, kAXSubroleAttribute) as? String ?? "-") full \(value(e, "AXFullScreen") as? Bool as Any) settable \(canSet("AXFullScreen")) minimised \(value(e, kAXMinimizedAttribute) as? Bool as Any) settable \(canSet(kAXMinimizedAttribute))\n"
                }.joined()
            }.joined()
        }.joined()
    }

    /// The window list and Accessibility have no official shared ID, so match on the app and the exact frame.
    private static func element(for window: Window) -> AXUIElement? {
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.5) // a hung app must not freeze Alfred
        let all = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var numbered = false
        for e in all {
            var n: CGWindowID = 0
            guard axWindowNumber(e, &n) == .success else { continue }
            numbered = true
            if n == window.id { return e }
        }
        if numbered { return nil }
        let candidates = all.filter { value($0, kAXMinimizedAttribute) as? Bool != true }
        return candidates.first { frame($0).map { close($0, window.frame, within: 2) } ?? false }
            // A window that is still moving or has a shadow border is a little off.
            ?? candidates.first { frame($0).map { close($0, window.frame, within: 40) } ?? false }
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    private static func set(_ e: AXUIElement, _ attribute: String, _ v: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(e, attribute as CFString, v) == .success
    }

    private static func value(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success ? v : nil
    }
}
