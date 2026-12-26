import AppKit
import ApplicationServices
import Carbon.HIToolbox
import AlfredCore

/// Fills in forms the way you would: opens the calendar and presses the day, picks from the list, types the place.
/// Then looks whether the page took it. All of it happens on this Mac, through Accessibility.
extension Assistant {
    func change(_ c: VoiceCommand, on display: Display) async -> Result {
        let r = await carryOut(c, on: display)
        // What a failed step left open would hide the rest of the page from the next one. Not while asking you something.
        if r.worked, opened > 0 { // a box of filters that stays open would hide the page from what you ask next
            await pause(150)
            if let p = await fresh(display, wait: 0.2), p.items.count < opened / 2 {
                if let x = Form.done(p.items, before: before) ?? p.items.firstIndex(where: Form.closes) { p.press(x, agreed: true) } else { Keys.press(kVK_Escape) }
            }
        }
        if !r.worked, opened > 0, !r.text.hasSuffix("?") {
            for _ in 0..<3 {
                await pause(200)
                guard let p = await fresh(display, wait: 0.2), p.items.count < opened * 2 / 3 || p.items.contains(where: { $0.kind == .option }) else { break }
                Keys.press(kVK_Escape)
            }
        }
        return r
    }

    private func carryOut(_ c: VoiceCommand, on display: Display) async -> Result {
        opened = 0
        guard var page = await fresh(display) else { return ("Can't see that here", false) }
        Windows.focus(on: display) // keys must go there
        defer { forget() }
        if c.name.isEmpty { return await type(c.on) }
        var name = c.name
        if name == Form.same {
            guard let last = talk.lastField(now) else { return await click(VoiceCommand(.click, name: c.on), on: display) }
            name = last
        }
        let field = Form.field(name), title = field?.rawValue ?? (c.on == "nonstop" ? "stops" : name)
        // A list closing after the step before may still cover the rest of the page.
        if field.flatMap({ Form.find($0, in: page.items) }) ?? Form.find(named: name, in: page.items) == nil, choices(page).isEmpty || talk.lastField(now) != nil {
            let again = await until(1.5, display) { p in (field.flatMap { Form.find($0, in: p.items) } ?? Form.find(named: name, in: p.items)) != nil }
            if again.met, let p = again.page { page = p } else if let p = again.page, let x = p.items.firstIndex(where: Form.closes) {
                // A pop-up in the way: close it as you would, and look again.
                p.press(x)
                if let q = await until(2, display, { p in (field.flatMap { Form.find($0, in: p.items) } ?? Form.find(named: name, in: p.items)) != nil }).page { page = q }
            }
        }
        guard let i = field.flatMap({ Form.find($0, in: page.items) }) ?? Form.find(named: name, in: page.items) else {
            // The list may be open already, or the choice may be a button of its own.
            if let o = Form.option(c.on, in: page.items, among: choices(page)), !c.on.isEmpty { return await press(page, o, "\(title.capitalizedFirst): \(page.items[o].label)", name, display) }
            return ("There's no \(title) on this page", false)
        }
        talk.changed(name, now: now)
        if c.on.isEmpty {
            if field?.isDate == true || page.items[i].opens { page.press(i) } // so you can see the choices
            return ("Change it to what?", false)
        }
        opened = page.items.count
        before = Set(page.items.map(\.label))
        if field?.isDate == true {
            let (from, near) = Form.reckon(field!, page.items)
            guard let day = Day.mentions(c.on, today: from, near: near).first?.day else { return ("Change it to what?", false) }
            return await set(day, field!, page, i, display)
        }
        if let f = field, f.isCount { return await count(f, c.on, page, i, display) }
        if c.on == Form.clear { return await write("", page, i, title, suggestions: false, display) }
        return await choose(c.on, field, title, page, i, display)
    }

    private func fresh(_ display: Display, wait: Double = 1.5) async -> Page? {
        guard let w = Windows.front(on: display) else { return nil }
        return await Page.read(w, wait: wait)
    }
    private func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// Looks again until this is true of the page, or time is up. Gives the page as it was last seen.
    private func until(_ seconds: Double, _ display: Display, _ done: (Page) -> Bool) async -> (page: Page?, met: Bool) {
        let end = now + seconds
        var last: Page?
        repeat {
            await pause(60)
            if Task.isCancelled { return (last, false) }
            last = await fresh(display, wait: 0.2)
            if let last, done(last) { return (last, true) }
        } while now < end
        return (last, false)
    }

    /// Options of an open list, and buttons that are choices themselves.
    private func choices(_ p: Page) -> [Int] { p.items.indices.filter { [.option, .toggle].contains(p.items[$0].kind) || p.items[$0].kind == .button && !p.items[$0].opens } }

    private func press(_ page: Page, _ i: Int, _ done: String, _ name: String, _ display: Display) async -> Result {
        guard Picker.care(page.items[i]) == .free else { return ("Better pressed by hand: “\(page.items[i].label.prefix(50))”", false) }
        guard page.press(i) else { return ("Can't change that", false) }
        talk.changed(name, now: now)
        return (done, true)
    }

    // MARK: days

    private func set(_ day: Day, _ field: Form.Field, _ page: Page, _ i: Int, _ display: Display) async -> Result {
        let label = page.items[i].label.lowercased(), name = label.hasPrefix("check") ? (field == .back ? "Check-out" : "Check-in") : field.rawValue.capitalizedFirst
        let done = "\(name): \(day.said())"
        if Form.holds(page.items[i], "", day: day), !VoiceCommand.matches("\\breturn\\b.*\\bdepart|\\bdepart.*\\breturn", page.items[i].label) { return (done, true) }
        // The browser's own date field: day, month and year are small fields of their own.
        if await native(day, page.elements[i]) { return (done, true) }

        page.focusAndPress(i)
        var open = await until(2.5, display) { Form.toward(day, in: $0.items) != .none }
        if !open.met { page.press(i); open = await until(1.5, display) { Form.toward(day, in: $0.items) != .none } }
        guard open.met, var p = open.page else {
            // No calendar: a plain field to type into.
            guard page.items[i].kind == .field else { return ("The calendar did not open", false) }
            return await write(day.said(), page, i, field.rawValue, suggestions: false, display).worked ? (done, true) : ("The calendar did not open", false)
        }
        // One button for both days: such a calendar takes the first day, then the second.
        var days = [day]
        let now = Day.mentions(page.items[i].label + " " + page.items[i].value).map(\.day)
        if now.count >= 2, now[0] <= now[1], Form.find(.departure, in: page.items) == Form.find(.back, in: page.items) {
            if field == .departure { if now[1] > day { days.append(now[1]) } } else if now[0] < day { days.insert(now[0], at: 0) }
        }
        for (n, d) in days.enumerated() {
            if n > 0 { await pause(250); p = await fresh(display, wait: 0.2) ?? p }
            let r = await pick(d, p, display)
            if let r { // the other day is only a courtesy
                if d == day { return r }
            }
        }
        await pause(250)
        let shows = { (q: Page) in Form.find(field, in: q.items).map { Form.holds(q.items[$0], "", day: day) } ?? false }
        // Close the calendar where the page wants a last word.
        if let after = await fresh(display, wait: 0.2), Form.toward(day, in: after.items) != .none {
            if let ok = Form.done(after.items, before: self.before) { after.press(ok, agreed: true) } else if !shows(after) {
                let soon = await until(0.6, display) { shows($0) || Form.toward(day, in: $0.items) == .none }
                if !soon.met { Keys.press(kVK_Escape) }
            }
        }
        return await until(2.5, display, shows).met ? (done, true) : ("The page did not take \(day.said())", false)
    }

    /// Goes to the month and presses the day. Nil when done.
    private func pick(_ day: Day, _ start: Page, _ display: Display) async -> Result? {
        var p = start
        for _ in 0..<26 {
            if Task.isCancelled { return ("Stopped", false) }
            switch Form.toward(day, in: p.items) {
            case .press(let cell): return p.press(cell) ? nil : ("That day can't be chosen", false)
            case .later(let arrow), .earlier(let arrow):
                let was = p.items.map(\.label)
                p.press(arrow)
                guard let next = await until(1.5, display, { Form.toward(day, in: $0.items) != .none && $0.items.map(\.label) != was }).page else { return ("The calendar did not open", false) }
                p = next
            case .unavailable: return ("That day can't be chosen", false)
            case .none: return ("The calendar did not open", false)
            }
        }
        return ("That day can't be chosen", false)
    }

    /// `<input type="date">`.
    private func native(_ day: Day, _ e: AXUIElement) async -> Bool {
        var parts: [(String, AXUIElement)] = []
        func look(_ e: AXUIElement, _ depth: Int) {
            for c in Page.copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where depth > 0 {
                if Page.copy(c, kAXRoleAttribute) as? String == "AXIncrementor" { parts.append(([kAXTitleAttribute, kAXDescriptionAttribute].compactMap { Page.copy(c, $0) as? String }.joined(separator: " ").lowercased(), c)) } else { look(c, depth - 1) }
            }
        }
        look(e, 4)
        guard parts.count >= 3 else { return false }
        for (name, digits) in [("day", String(format: "%02d", day.day)), ("month", String(format: "%02d", day.month)), ("year", String(day.year))] {
            guard let part = parts.first(where: { $0.0.contains(name) })?.1 else { return false }
            AXUIElementSetAttributeValue(part, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            await pause(60)
            Keys.type(digits)
            await pause(60)
        }
        return true
    }

    // MARK: how many

    private static func step(_ s: String) -> Int { max(-50, min(50, Int(s) ?? 0)) }

    private func count(_ f: Form.Field, _ value: String, _ page: Page, _ i: Int, _ display: Display) async -> Result {
        func buttons(_ p: Page) -> (less: Int, more: Int, now: Int)? {
            let b = p.items.indices.filter { p.items[$0].kind == .button }
            var less = b.first { VoiceCommand.matches("^(remove|decrease|subtract|minus|reduce|fewer|less|-|−).*\\b(\(f.counted))\\b", p.items[$0].label) || VoiceCommand.matches("\\b(\(f.counted))\\b.*\\b(minus|decrease|remove)", p.items[$0].label) }
            var more = b.first { VoiceCommand.matches("^(add|increase|plus|more|\\+).*\\b(\(f.counted))\\b", p.items[$0].label) || VoiceCommand.matches("\\b(\(f.counted))\\b.*\\b(plus|increase|add)", p.items[$0].label) }
            // Plain − and + beside the word.
            if less == nil || more == nil, let t = p.texts.first(where: { VoiceCommand.matches("^(\(f.counted))\\b", $0.text) }) {
                let next = b.filter { $0 >= t.at }.prefix(2)
                if next.count == 2, next.allSatisfy({ VoiceCommand.matches(#"^(-|−|–|\+|minus|plus|decrease|increase|remove|add|less|more|subtract)\b|^[-−–+]$"#, p.items[$0].label) }) { less = next.first; more = next.last }
            }
            guard let less, let more, less < more else { return nil }
            let shown = p.texts.filter { $0.at > less && $0.at <= more + 1 }.compactMap { Int($0.text.prefix { $0.isNumber }) }.first
            return shown.flatMap { (0...999).contains($0) ? (less, more, $0) : nil }
        }
        /// A number field with arrows of its own.
        func stepper(_ p: Page) -> Int? { p.items.indices.first { Page.copy(p.elements[$0], kAXRoleAttribute) as? String == "AXIncrementor" && VoiceCommand.matches("\\b(\(f.counted))\\b", p.items[$0].label) } }
        func step(_ start: Page, _ at: Int) async -> Result {
            var p = start, i = at
            guard var n = Int(p.items[i].value), (0...999).contains(n) else { return ("Can't change that", false) }
            let want = max(0, value.hasPrefix("+") || value.hasPrefix("-") ? n + Self.step(value) : Day.count(value) ?? n)
            guard want <= 20 else { return ("That's more than this page allows", false) }
            while n != want {
                if Task.isCancelled { return ("Stopped", false) }
                AXUIElementPerformAction(p.elements[i], (want > n ? kAXIncrementAction : kAXDecrementAction) as CFString)
                var next = await until(0.6, display) { q in stepper(q).map { Int(q.items[$0].value) != n } ?? false }
                if !next.met { // some only listen to the arrow keys
                    AXUIElementSetAttributeValue(p.elements[i], kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    await pause(60)
                    Keys.press(want > n ? kVK_UpArrow : kVK_DownArrow)
                    next = await until(0.8, display) { q in stepper(q).map { Int(q.items[$0].value) != n } ?? false }
                }
                guard next.met, let q = next.page, let j = stepper(q), let m = Int(q.items[j].value) else { return ("The page stopped at \(n)", false) }
                p = q; i = j; n = m
            }
            if let ok = Form.done(p.items, before: self.before) { p.press(ok, agreed: true) }
            return ("\(f.rawValue.capitalizedFirst): \(want)", true)
        }
        if let s = stepper(page) { return await step(page, s) }
        var p = page, b = buttons(page)
        if b == nil {
            page.press(i)
            let open = await until(2.5, display) { buttons($0) != nil || stepper($0) != nil }
            if open.met, let q = open.page, let s = stepper(q) { return await step(q, s) }
            guard open.met, let q = open.page else { return page.items[i].opens || page.items[i].kind == .field ? await choose(value, f, f.rawValue, page, i, display) : ("Can't change that", false) }
            p = q; b = buttons(q)
        }
        guard var at = b else { return ("Can't change that", false) }
        let want = max(0, value.hasPrefix("+") || value.hasPrefix("-") ? at.now + Self.step(value) : Day.count(value) ?? at.now)
        guard want <= 20 else { return ("That's more than this page allows", false) }
        // One at a time, looking each time: some pages stop at a limit.
        while at.now != want {
            if Task.isCancelled { return ("Stopped", false) }
            p.press(want > at.now ? at.more : at.less)
            let from = at.now
            let step = await until(1.2, display) { q in buttons(q).map { $0.now != from } ?? false }
            guard step.met, let q = step.page, let next = buttons(q) else { return ("The page stopped at \(at.now)", false) }
            p = q; at = next
        }
        if let ok = Form.done(p.items, before: self.before) { p.press(ok, agreed: true) }
        return ("\(f.rawValue.capitalizedFirst): \(want)", true)
    }

    // MARK: lists and text

    private func choose(_ value: String, _ field: Form.Field?, _ title: String, _ page: Page, _ i: Int, _ display: Display) async -> Result {
        let x = page.items[i], done = "\(title.capitalizedFirst): "
        if x.kind == .toggle {
            // "Trip type" may be found as its first choice.
            if value == "on" || value == "off" {
                if x.on != (value == "on") { guard page.press(i) else { return ("Better pressed by hand: “\(x.label.prefix(50))”", false) } }
                let end = await until(1.5, display) { q in Form.find(named: title, in: q.items).map { q.items[$0].on == (value == "on") } ?? false }
                return end.met ? (done + value, true) : ("Can't change that", false)
            }
            guard let o = Form.option(value, in: page.items, among: page.items.indices.filter { page.items[$0].kind == .toggle }) else { return ("I don't see “\(value)” there", false) }
            return page.items[o].on == true ? (done + page.items[o].label, true) : await press(page, o, done + page.items[o].label, title, display)
        }
        // A field you type in, with or without suggestions. One that only opens a list shows its choice and takes no typing.
        if x.kind == .field, field?.isPlace == true || !x.opens, page.isEditable(i) { return await write(value, page, i, title, suggestions: field?.isPlace == true || x.opens, display) }

        // The choice may be on the page already, as tabs.
        if field == .trip || field == .cabin, let o = Form.option(value, in: page.items, among: page.items.indices.filter { page.items[$0].kind == .toggle }) { return await press(page, o, done + page.items[o].label, title, display) }
        // The browser's own list takes the first letters of a choice, without being opened.
        // Not in Safari, where the page's own lists look just the same.
        if !x.value.isEmpty, x.kind == .button, x.opens, field?.isPlace != true, NSRunningApplication(processIdentifier: browser(display))?.bundleIdentifier != "com.apple.Safari" {
            AXUIElementSetAttributeValue(page.elements[i], kAXFocusedAttribute as CFString, kCFBooleanTrue)
            await pause(80)
            Keys.type(value.replacingOccurrences(of: " class", with: ""))
            let took = await until(0.7, display) { q in q.items.indices.contains { q.items[$0].label == x.label && q.items[$0].opens && Form.holds(q.items[$0], value, day: nil) } }
            if took.met, let q = took.page, let now = q.items.first(where: { $0.label == x.label }) { return (done + now.value, true) }
        }
        let before = Set(page.items.map(\.label))
        page.press(i)
        if field?.isPlace == true { // it opens a search box
            let box = await until(2.5, display) { q in self.focusedField(q) != nil || q.items.contains { $0.kind == .field && !before.contains($0.label) } }
            if box.met, let q = box.page {
                if focusedField(q) == nil, let f = q.items.indices.first(where: { q.items[$0].kind == .field && !before.contains(q.items[$0].label) }) { q.focusAndPress(f); await pause(150) }
                if let e = focusedField(q) { return await finish(value, title, field, q, e, display) }
            }
            return ("Can't type there", false)
        }
        let open = await until(2.5, display) { q in
            q.items.contains { $0.kind == .option } || q.items.filter { !before.contains($0.label) && $0.isControl }.count > 1 || Page.menu(self.browser(display)) != nil
        }
        // Drawn by macOS itself.
        if let menu = Page.menu(browser(display)) {
            let items = menu.map { PageItem(.option, $0.title) }
            guard let o = Form.option(value, in: items, among: Array(items.indices)) else { return ("I don't see “\(value)” there", false) }
            AXUIElementPerformAction(menu[o].element, kAXPressAction as CFString)
            return (done + items[o].label, true)
        }
        if let q = open.page, field?.isPlace == true || !q.items.contains(where: { $0.kind == .option }), let typed = focusedField(q) {
            return await finish(value, title, .to, q, typed, display)   // it opened a search box
        }
        guard let q = open.page else { return ("Can't change that", false) }
        let options = q.items.indices.filter { q.items[$0].kind == .option }
        let new = q.items.indices.filter { q.items[$0].isControl && !before.contains(q.items[$0].label) }
        guard let o = Form.option(value, in: q.items, among: options.isEmpty ? new : options) ?? Form.option(value, in: q.items, among: new) else { return ("I don't see “\(value)” there", false) }
        let said = q.items[o].label
        guard Picker.care(q.items[o]) == .free, q.press(o) else { return ("Can't change that", false) }
        await pause(250)
        if let after = await fresh(display, wait: 0.2), let ok = Form.done(after.items, before: before), !before.contains(after.items[ok].label) { after.press(ok, agreed: true) }
        return (done + said, true)
    }

    private func browser(_ display: Display) -> pid_t { Windows.content(on: display)?.pid ?? 0 }

    /// The text field with the cursor. While a suggestion is highlighted, browsers call that focused instead of the field.
    private func focusedField(_ page: Page? = nil) -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, let f = Page.copy(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute) else { return nil }
        let e = f as! AXUIElement
        if Page.isText(e) { return e }
        guard let page, [kAXStaticTextRole, "AXList", "AXCell"].contains(Page.copy(e, kAXRoleAttribute) as? String ?? "") else { return nil }
        return page.items.indices.first { page.items[$0].opens && Page.isText(page.elements[$0]) && Page.copy(page.elements[$0], kAXExpandedAttribute) as? Bool == true }.map { page.elements[$0] }
    }

    private func write(_ value: String, _ page: Page, _ i: Int, _ title: String, suggestions: Bool, _ display: Display) async -> Result {
        guard !Page.isSecret(page.elements[i], page.items[i].label + " " + page.items[i].group) else { return ("Better typed by hand", false) }
        let was = focusedField(), mine = page.elements[i]
        page.focusAndPress(i)
        // The focus arrives a moment later; until then the field before still has it, and must not be overwritten.
        for _ in 0..<10 { await pause(40); if let f = focusedField(), CFEqual(f, mine) || was.map({ !CFEqual(f, $0) }) ?? true { break } }
        // Letters typed anywhere but in a text field would be shortcuts.
        var field = focusedField()
        for _ in 0..<12 where field == nil { await pause(60); field = focusedField(await fresh(display, wait: 0.2)) }
        guard let e = field else { return ("Can't type there", false) }
        return await finish(value, title, suggestions ? .to : nil, page, e, display)
    }

    /// Types into the field that has the focus, then takes the suggestion that fits.
    private func finish(_ value: String, _ title: String, _ place: Form.Field?, _ page: Page, _ e: AXUIElement, _ display: Display) async -> Result {
        guard !Page.isSecret(e, page.elements.firstIndex { CFEqual($0, e) }.map { page.items[$0].label + " " + page.items[$0].group } ?? "") else { return ("Better typed by hand", false) }
        let done = "\(title.capitalizedFirst): \(value)"
        Keys.press(kVK_ANSI_A, .maskCommand)
        await pause(50)
        Keys.press(kVK_Delete)
        await pause(50)
        Keys.type(value)
        guard !value.isEmpty else { return ("\(title.capitalizedFirst) cleared", true) }
        if place != nil {
            let before = Set(page.items.map(\.label))
            func fitting(_ q: Page) -> [Int] {
                let o = q.items.indices.filter { q.items[$0].kind == .option }
                let from = o.isEmpty ? q.items.indices.filter { [.button, .link, .toggle].contains(q.items[$0].kind) && !before.contains(q.items[$0].label) && !q.items[$0].label.lowercased().hasPrefix("toggle") } : o
                return from.filter { Picker.likeness(value, q.items[$0]) >= 0.8 }
            }
            let shown = await until(3.5, display) { !fitting($0).isEmpty }
            if shown.met, let q = shown.page, let first = Form.suggestion(value, in: q.items, among: fitting(q)) {
                let label = q.items[first].label
                q.press(first)
                await pause(300)
                let end = await until(1.5, display) { r in Form.find(named: title, in: r.items).map { Form.holds(r.items[$0], value, day: nil) } ?? false }
                if end.met { return ("\(title.capitalizedFirst): \(label.prefix(40))", true) }
                // Some lists only listen to the keyboard.
                if fitting(await fresh(display, wait: 0.2) ?? q).isEmpty { return ("\(title.capitalizedFirst): \(label.prefix(40))", true) }
                Keys.press(kVK_DownArrow); await pause(80); Keys.press(kVK_Return)
                return ("\(title.capitalizedFirst): \(label.prefix(40))", true)
            }
        }
        await pause(150)
        let shown = Page.copy(e, kAXValueAttribute) as? String ?? ""
        return shown.lowercased().contains(value.lowercased().prefix(12)) || Picker.likeness(value, PageItem(.field, shown)) >= 0.6 ? (place == nil ? done : "\(done) (no suggestion)", place == nil) : ("The page did not take that", false)
    }

    /// "Type hello": into whatever has the cursor.
    private func type(_ words: String) async -> Result {
        await pause(120)
        guard let e = focusedField() else { return ("Click where I should type first", false) }
        // What is written beside the field may be the only thing that says what it is for.
        let around = await Windows.activeDisplay().asyncly { await self.fresh($0, wait: 0.2) }.flatMap { p in p.elements.firstIndex { CFEqual($0, e) }.map { p.items[$0].label + " " + p.items[$0].group } } ?? ""
        guard !Page.isSecret(e, around) else { return ("Better typed by hand", false) }
        Keys.type(words.replacingOccurrences(of: "\n", with: " "))
        return ("Typed", true)
    }
}

extension Page {
    /// Text fields want the cursor; buttons want a press; some want both.
    func focusAndPress(_ i: Int) {
        if items[i].kind == .field { AXUIElementSetAttributeValue(elements[i], kAXFocusedAttribute as CFString, kCFBooleanTrue) }
        press(i)
    }
    func isEditable(_ i: Int) -> Bool {
        var can = DarwinBoolean(false)
        return Self.isText(elements[i]) && AXUIElementIsAttributeSettable(elements[i], kAXValueAttribute as CFString, &can) == .success && can.boolValue
    }
    static func isText(_ e: AXUIElement) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(copy(e, kAXRoleAttribute) as? String ?? "") }
    /// Passwords and cards.
    /// Unmarked ones are known by the words on them or `around` them.
    static func isSecret(_ e: AXUIElement, _ around: String = "") -> Bool {
        copy(e, kAXSubroleAttribute) as? String == "AXSecureTextField" || Picker.secret(([kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute, "AXDOMIdentifier"].compactMap { copy(e, $0) as? String } + [around]).joined(separator: " "))
    }
    /// The open menu of a plain `<select>`.
    static func menu(_ pid: pid_t) -> [(title: String, element: AXUIElement)]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let f = copy(app, kAXFocusedUIElementAttribute) else { return nil }
        var e = f as! AXUIElement
        for _ in 0..<4 where copy(e, kAXRoleAttribute) as? String != kAXMenuRole {
            guard let c = (copy(e, kAXChildrenAttribute) as? [AXUIElement])?.first(where: { copy($0, kAXRoleAttribute) as? String == kAXMenuRole }) ?? copy(e, kAXParentAttribute).map({ $0 as! AXUIElement }) else { return nil }
            e = c
        }
        guard copy(e, kAXRoleAttribute) as? String == kAXMenuRole else { return nil }
        let all = (copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).compactMap { m in (copy(m, kAXTitleAttribute) as? String).map { ($0, m) } }.filter { !$0.0.isEmpty }
        return all.isEmpty ? nil : all
    }
}

private extension Optional {
    func asyncly<T>(_ f: (Wrapped) async -> T?) async -> T? { if let self { return await f(self) } else { return nil } }
}

/// Typing, for the app in front.
@MainActor
enum Keys {
    static func press(_ key: Int, _ flags: CGEventFlags = []) { Windows.press(key, flags) }
    static func type(_ text: String) {
        for ch in text {
            let u = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                e?.post(tap: .cghidEventTap)
            }
            usleep(4000)
        }
    }
}

