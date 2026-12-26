import AppKit
import ApplicationServices
import AlfredCore
import Carbon.HIToolbox

/// Presses, keys and menus in any app, as the mouse would.
extension Assistant {
    // MARK: numbers

    func number(on display: Display) async -> Result {
        guard let w = Windows.front(on: display) else { return ("No window here", false) }
        let found = await Page.pressable(w, within: display.bounds)
        guard !found.isEmpty else { marks.hide(); return ("Nothing to press here", false) }
        marks.show(found, on: display)
        return ("Say a number", true)
    }

    /// Presses, right-clicks, double-clicks or points at one thing: by its number, by its name, or where the pointer is.
    func point(_ c: VoiceCommand, on display: Display) async -> Result {
        if let n = c.nth {
            guard marks.all.indices.contains(n - 1) else { return ("There is no number \(n)", false) }
            let m = marks.all[n - 1]
            guard let f = Page.frame(m.element) else { marks.hide(); return ("Can't see that here", false) }
            // The page may have moved or changed since the numbers were drawn.
            guard abs(f.midX - m.whole.midX) < 5, abs(f.midY - m.whole.midY) < 5 else { marks.hide(); return ("Can't see that here", false) }
            if Self.presses(c.on), let live = Page.item(m.element), Picker.care(live) != .free, let ask = ask(live, c, m.element) { return ask }
            if Self.presses(c.on), !c.sure, let ask = ask(PageItem(m.kind, m.label), c, m.element) { return ask }
            marks.hide()
            return await touch(m.element, f, m.label, m.kind, c.on)
        }
        if c.name.isEmpty {
            let p = Pointer.location
            guard display.bounds.contains(p) else { return ("Move the pointer there first", false) }
            if Self.presses(c.on), let (e, item) = Page.under(p), let ask = ask(item, c, e) { return ask }
            await mouse(p, c.on, stay: true)
            return (c.title, true)
        }
        guard let w = Windows.front(on: display) else { return ("Can't see that here", false) }
        let found = await Page.everything(w, within: display.bounds), items = found.map { PageItem($0.kind == .text ? .link : $0.kind, $0.label) }
        guard let i = Picker.find(c.name, in: items, among: Array(items.indices), atLeast: 0.8) else { return ("Can't see that here", false) }
        if Self.presses(c.on), let ask = ask(items[i], c, found[i].element) { return ask }
        return await touch(found[i].element, found[i].frame, found[i].label, found[i].kind, c.on)
    }

    /// A right click only opens a menu, and pointing does nothing.
    private static func presses(_ how: String) -> Bool { how != "right" && how != "hover" }

    private func touch(_ e: AXUIElement, _ f: CGRect, _ label: String, _ kind: PageItem.Kind, _ how: String) async -> Result {
        forget()
        let name = "“\(label.count > 40 ? label.prefix(37) + "…" : label)”", middle = CGPoint(x: f.midX, y: f.midY)
        if how.isEmpty {
            if kind == .field { return await enter(e, label) }
            // Text and rows have nothing to press but take a click.
            if kind != .text, AXUIElementPerformAction(e, kAXPressAction as CFString) == .success { return ("Pressed \(name)", true) }
            await mouse(middle, "", stay: false)
            return ("Clicked \(name)", true)
        }
        await mouse(middle, how, stay: how != "double")
        return (["right": "Right-clicked", "double": "Double-clicked", "hover": "Pointing at"][how]! + " \(name)", true)
    }

    /// Puts the cursor in a field, ready for "type ...".
    func enter(_ e: AXUIElement, _ label: String) async -> Result {
        forget()
        AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        if !(await Machine.wait(0.3) { Page.copy(e, kAXFocusedAttribute) as? Bool == true }), let f = Page.frame(e) { await mouse(CGPoint(x: f.midX, y: f.midY), "", stay: false) }
        return ("In “\(label.prefix(40))”, say “type …”", true)
    }

    private func mouse(_ p: CGPoint, _ how: String, stay: Bool) async {
        let was = Pointer.location, right = how == "right"
        Pointer.put(p)
        try? await Task.sleep(for: .milliseconds(40))
        func send(_ t: CGEventType, _ n: Int64) {
            let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: right ? .right : .left)
            e?.setIntegerValueField(.mouseEventClickState, value: n)
            e?.post(tap: .cghidEventTap)
        }
        send(.mouseMoved, 0)
        guard how != "hover" else { return }
        for n in 1...(how == "double" ? 2 : 1) {
            send(right ? .rightMouseDown : .leftMouseDown, Int64(n))
            try? await Task.sleep(for: .milliseconds(30))
            send(right ? .rightMouseUp : .leftMouseUp, Int64(n))
            try? await Task.sleep(for: .milliseconds(50))
        }
        if !stay { Pointer.put(was) }
    }

    // MARK: asking first

    /// Nil: go ahead. What costs money stays yours; what sends or loses something needs a yes, to exactly this.
    func ask(_ x: PageItem, _ c: VoiceCommand, _ e: AXUIElement?, always: Bool = false) -> Result? {
        let label = x.label, name = label.count > 60 ? label.prefix(57) + "…" : label
        switch Picker.care(x) {
        case .never: promised = nil; return ("Better pressed by hand: “\(name)”", false)
        case .free where !always: return nil
        default: break
        }
        if c.sure, let p = promised, p.label == label, now - p.at < 45, e == nil && p.element == nil || e != nil && p.element != nil && CFEqual(e, p.element) { promised = nil; return nil }
        promised = Promise(label: label, element: e, at: now)
        return ("Shall I press “\(name)”?", false)
    }

    // MARK: menus and keys

    /// The words of a menu item in the app in front, if that is what you said.
    func menuItem(_ said: String, on display: Display) async -> String? {
        let words = VoiceCommand.menuWords(said)
        guard (1...7).contains(words.count), let w = Windows.content(on: display) else { return nil }
        return Menus.named(words, await Menus.all(w.pid))?.title
    }

    func menu(_ c: VoiceCommand, on display: Display) async -> Result {
        guard let w = Windows.content(on: display) else { return ("No window here", false) }
        forget()
        let all = await Menus.all(w.pid)
        guard !c.on.isEmpty else {
            guard let i = Menus.named(Picker.words(c.name), all) else { return ("Can't see that here", false) }
            if let ask = ask(PageItem(.button, i.title), c, i.element, always: Picker.loses(i.title)) { return ask }
            guard await Windows.bring(w) else { return ("The window did not come to the front", false) }
            // Whether it can be used now is known only once its window is in front.
            guard Page.copy(i.element, kAXEnabledAttribute) as? Bool ?? i.enabled else { return ("“\(i.title)” can’t be used right now", false) }
            return Menus.press(i) ? (i.title, true) : ("“\(i.title)” did not work", false)
        }
        guard await Windows.bring(w) else { return ("The window did not come to the front", false) }
        let parts = c.on.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        let key = c.on == "+" ? "+" : parts.last!, control = parts.contains("control"), shift = parts.contains("shift")
        let copies = c.name == "Copy" || c.name == "Cut", before = NSPasteboard.general.changeCount
        Windows.press(Menus.codes[key] ?? kVK_Escape, control ? Menus.flags(c.on) : shift ? [.maskCommand, .maskShift] : .maskCommand)
        if copies, !(await Machine.wait(0.8, { NSPasteboard.general.changeCount != before })) { return ("Nothing is selected", false) }
        return (c.name, true)
    }

    func key(_ c: VoiceCommand, on display: Display) async -> Result {
        guard let code = Menus.codes[c.name] else { return ("I can't do that", false) }
        guard let w = Windows.content(on: display), await Windows.bring(w) else { return ("No window here", false) }
        if ["return", "space"].contains(c.name) {
            // The button that has the focus is pressed by these. And ⌘Return sends, in most mail and chat.
            let e = Page.focused(w.pid), x = e.flatMap(Page.item)
            if let e, let x, x.kind != .field, let ask = ask(x, c, e) { return ask }
            let app = NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier ?? "", field = x?.kind == .field ? x!.label : ""
            let runs = c.name == "return" && (Picker.runsCommands(app: app, field: field) || Picker.sends(app: app, field: field))
            if runs || !c.on.isEmpty, let ask = ask(PageItem(.button, c.title), c, e, always: true) { return ask }
        }
        forget()
        for _ in 0..<(c.nth ?? 1) { Windows.press(code, Menus.flags(c.on)); try? await Task.sleep(for: .milliseconds(30)) }
        return (c.title, true)
    }
}

extension Page {
    /// What has the focus in this app.
    static func focused(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return copy(app, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
    }
    /// Its kind and its words, as far as they matter for pressing it.
    static func item(_ e: AXUIElement) -> PageItem? {
        let role = copy(e, kAXRoleAttribute) as? String ?? ""
        let kind: PageItem.Kind = isText(e) ? .field : role == "AXLink" ? .link : ["AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role) ? .toggle : .button
        let own = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { copy(e, $0) as? String }.first { !$0.isEmpty }
        return PageItem(kind, own ?? (kind == .field ? "" : text(e, 3)), heading: false)
    }
    /// What a click at this place would press.
    static func under(_ p: CGPoint) -> (AXUIElement, PageItem)? {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &found) == .success, var e = found else { return nil }
        for _ in 0..<5 {
            if ["AXButton", "AXLink", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton"].contains(copy(e, kAXRoleAttribute) as? String ?? "") { return item(e).map { (e, $0) } }
            guard let up = copy(e, kAXParentAttribute) else { return nil }
            e = up as! AXUIElement
        }
        return nil
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = copy(e, kAXPositionAttribute), let s = copy(e, kAXSizeAttribute) else { return nil }
        var o = CGPoint.zero, z = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }

    /// What can be pressed in the whole window, toolbar included, as far as it can be seen.
    static func pressable(_ window: AXUIElement, within bounds: CGRect) async -> [Marks.Mark] {
        let all = await everything(window, within: bounds).filter { $0.kind != .text || $0.row }
        var out: [Seen] = []
        for m in all {
            // A link around a button, or a picture inside a link: one number is enough.
            if out.contains(where: { abs($0.frame.midX - m.frame.midX) < 6 && abs($0.frame.midY - m.frame.midY) < 6 }) { continue }
            out.append(m)
        }
        return out.prefix(250).map { Marks.Mark(label: $0.label, kind: $0.kind, element: $0.element, frame: $0.frame, whole: frame($0.element) ?? $0.frame) }
    }

    struct Seen: @unchecked Sendable { let label: String, kind: PageItem.Kind, element: AXUIElement, frame: CGRect, row: Bool }

    /// Everything with a name in the window, controls first, then plain text and rows.
    static func everything(_ window: AXUIElement, within bounds: CGRect) async -> [Seen] {
        // The first time, a browser needs a moment to describe its page.
        if mayHoldPage(window) { _ = await read(window, wait: 1.5) }
        return await Task.detached(priority: .userInitiated) {
            let page = walk(window), whole = (frame(window) ?? bounds).intersection(bounds)
            // Part of a page may be scrolled out of sight, under the toolbar.
            var budget = 4000
            let area = webArea(window, &budget)
            var view = whole
            if let area, let scroll = copy(area, kAXParentAttribute), let f = frame(scroll as! AXUIElement) { view = f.intersection(whole) }
            func seen(_ e: AXUIElement) -> CGRect? {
                guard let f = frame(e), f.width >= 6, f.height >= 6 else { return nil }
                let shown = f.intersection(whole)
                guard !shown.isNull, shown.width * shown.height > 0.5 * f.width * f.height else { return nil }
                if f.minY < view.minY, f.maxY > view.minY + 2, f.minX >= view.minX { return nil }
                return shown
            }
            return page.items.indices.compactMap { i in page.items[i].enabled ? seen(page.elements[i]).map { Seen(label: page.items[i].label, kind: page.items[i].kind, element: page.elements[i], frame: $0, row: false) } : nil }
                + page.spots.compactMap { s in seen(s.element).map { Seen(label: s.text, kind: .text, element: s.element, frame: $0, row: s.row) } }
        }.value
    }
}
