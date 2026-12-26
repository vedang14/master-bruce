import AppKit
import ApplicationServices
import AlfredCore

/// The front window's page, read through Accessibility as a screen reader would: in any browser, on this Mac, and only
/// when a request needs it. Never stored or logged.
struct Page: @unchecked Sendable {
    let url: URL?
    let items: [PageItem]
    let title: String
    /// Plain words on the page, and how many items came before them.
    let texts: [(at: Int, text: String)]
    let elements: [AXUIElement]
    let tree: PageNode
    /// Text and rows: nothing to press, but they take a click.
    let spots: [(text: String, element: AXUIElement, row: Bool)]

    var site: String? { url?.host().flatMap { h in SiteSearch.site(host: h) } }
    var videoID: String? { url.flatMap { PageItem(.link, "", url: $0.absoluteString).video } }

    /// Browsers build this only when asked, so the first try may find nothing yet.
    static func read(_ window: AXUIElement, wait: Double = 3) async -> Page? {
        await Task.detached(priority: .userInitiated) {
            let began = Date()
            var woken = false, last = -1, same = 0
            // Other apps have no page to wait for.
            let wait = mayHoldPage(window) ? wait : min(wait, 0.1)
            while true {
                var budget = 4000
                if let area = webArea(window, &budget) {
                    let p = walk(area)
                    // A page just woken, or a very short one, may still be growing.
                    let n = p.items.count
                    if n > 5, wait < 0.5 || n > 40 && (!woken || n == last) || !woken && n == last { return p }
                    // A small page is done when it has stopped changing.
                    same = n == last ? same + 1 : 0
                    if n > 0, same >= (woken ? 5 : 2) { return p }
                    if Date().timeIntervalSince(began) > wait { return p }
                    last = p.items.count
                } else if !woken { woken = true; wake(window) } else if Date().timeIntervalSince(began) > wait {
                    let p = walk(window) // not a browser: the window's own buttons
                    return p.items.isEmpty ? nil : p
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }.value
    }

    /// Browsers and web-based apps describe their pages only once something like a screen reader has asked for it.
    private static func wake(_ window: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        // They may answer "not supported" and do it all the same.
        for a in ["AXManualAccessibility", "AXEnhancedUserInterface"] { AXUIElementSetAttributeValue(app, a as CFString, kCFBooleanTrue) }
    }

    private static func app(_ e: AXUIElement) -> NSRunningApplication? {
        var pid: pid_t = 0
        return AXUIElementGetPid(e, &pid) == .success ? NSRunningApplication(processIdentifier: pid) : nil
    }
    static func mayHoldPage(_ window: AXUIElement) -> Bool {
        guard let app = app(window), let u = app.bundleURL else { return true }
        if app.bundleIdentifier == "com.apple.Safari" || FileManager.default.fileExists(atPath: u.path + "/Contents/MacOS/XUL") { return true }
        return (try? FileManager.default.contentsOfDirectory(atPath: u.path + "/Contents/Frameworks"))?.contains { VoiceCommand.matches("^(electron|chromium|google chrome|microsoft edge|brave|arc|comet|vivaldi|opera|.* browser).*framework", $0) } ?? false
    }

    /// Only the address, which is quick.
    static func address(_ window: AXUIElement) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            for i in 0..<8 {
                var budget = 4000
                if let a = webArea(window, &budget) { return link(copy(a, "AXURL")) }
                if i == 0 { wake(window) }
                try? await Task.sleep(for: .milliseconds(80))
            }
            return nil
        }.value
    }

    static func webArea(_ e: AXUIElement, _ budget: inout Int) -> AXUIElement? {
        guard budget > 0 else { return nil }
        budget -= 1
        if copy(e, kAXRoleAttribute) as? String == "AXWebArea" { return e }
        for c in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let a = webArea(c, &budget) { return a } }
        return nil
    }

    static func walk(_ root: AXUIElement) -> Page {
        var spots: [(text: String, element: AXUIElement, row: Bool)] = []
        var items: [PageItem] = [], elements: [AXUIElement] = [], texts: [(at: Int, text: String)] = [], count = 0, month = ""
        let began = Date(), web = copy(root, kAXRoleAttribute) as? String == "AXWebArea", limit = web ? 1.5 : 3, files = !web && app(root)?.bundleIdentifier == "com.apple.finder"
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, "AXURL", kAXChildrenAttribute, kAXPlaceholderValueAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXSubroleAttribute, "AXHasPopup", "AXSelected"] as CFArray
        func visit(_ e: AXUIElement, _ heading: Bool, _ depth: Int, _ list: Bool, _ group: String) -> PageNode? {
            guard count < 9000, depth < 120, Date().timeIntervalSince(began) < limit else { return nil }
            count += 1
            var v: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, names, [], &v) == .success, let x = v as? [Any], x.count == 11 else { return nil }
            let role = x[0] as? String ?? "", children = x[4] as? [AXUIElement] ?? [], subrole = x[8] as? String ?? ""
            if role == "AXColumn" { return nil } // the same cells as in the rows
            var label = [x[1], x[2], x[5]].compactMap { $0 as? String }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { String($0.prefix(2000)).latinDigits } ?? ""
            var value = subrole == "AXSecureTextField" ? "" : (x[6] as? String).map { String($0.prefix(4000)).latinDigits } ?? "" // a page may hold a whole book in one piece
            if role == "AXDateField" { value = dateParts(e) ?? "" } // its own value stays at what it was when the page opened
            let enabled = x[7] as? Bool ?? true
            var kind: PageItem.Kind?, opens = false, on: Bool?
            switch role {
            case "AXLink": kind = .link
            case "AXButton", "AXMenuItem": kind = .button; opens = x[9] as? Bool == true
            case "AXPopUpButton", "AXMenuButton": kind = .button; opens = true
            case "AXRadioButton", "AXCheckBox", "AXSwitch": kind = .toggle; on = (x[6] as? Int).map { $0 != 0 }
            case "AXTextField", "AXTextArea", "AXDateField", "AXTimeField", "AXDateTimeArea": kind = .field
            case "AXIncrementor": kind = .field; if value.isEmpty, let n = x[6] as? NSNumber { value = n.stringValue }
            case "AXComboBox": kind = .field; opens = true
            case "AXCell", "AXGridCell":
                // A day in a calendar, unless there is a button in it.
                if label.isEmpty { label = text(e, 3) }
                if Day.written(label, under: month) != nil, !hasButton(e, 3) { kind = .button }
            case kAXStaticTextRole:
                // Lines of an open list are plain text to a screen reader.
                if list { kind = .option; label = label.isEmpty ? value : label; on = x[10] as? Bool }
                else if !value.trimmingCharacters(in: .whitespaces).isEmpty { texts.append((items.count, value)) }
                if Day.monthYear(value) != nil { month = value }
            default: break
            }
            // A file in Finder: its name can be edited, but it is something to click, not to fill in.
            if files, kind == .field, label.isEmpty, !value.isEmpty { kind = nil; spots.append((value, e, true)); return .made(value, nil, heading, []) }
            if role == "AXHeading", Day.monthYear(label) != nil { month = label }
            var at: Int?, says = role == kAXStaticTextRole ? value : role == "AXImage" || role == "AXHeading" || role == "AXGroup" && label.count > 3 ? label : ""
            if let kind {
                if label.isEmpty, kind == .link || kind == .button { label = text(e, 3) }
                if label.isEmpty, kind == .field || kind == .toggle, let near = texts.last, items.count - near.at < 2 { label = near.text }
                if label.isEmpty, kind == .field { label = group }
                let address = link(x[3])?.absoluteString ?? ""
                if !label.trimmingCharacters(in: .whitespaces).isEmpty {
                    let head = heading || kind == .link && children.contains { copy($0, kAXRoleAttribute) as? String == "AXHeading" }
                    items.append(PageItem(kind, label, url: address, heading: head, value: value, on: on, enabled: enabled, opens: opens, under: month, group: kind == .field ? group : "")); elements.append(e)
                    at = items.count - 1; says = label
                    // YouTube puts the channel right after its video.
                    if address.contains("youtube.com/@") || address.contains("/channel/"), let i = items.lastIndex(where: { $0.video != nil }), items[i].by.isEmpty, items.count - i < 5 {
                        items[i].by = label.replacingOccurrences(of: "Go to channel ", with: "")
                    }
                }
            }
            if kind == .option || role == "AXDateField" { return .made(says, at, heading, []) }
            let isList = ["AXList", "AXListBox", "AXMenu"].contains(role) && subrole != "AXContentList"
            if kind == nil, role == kAXStaticTextRole || role == "AXImage", !says.isEmpty { spots.append((says, e, false)) }
            if kind == .field, !value.isEmpty, value != label { spots.append((value, e, false)) }
            let had = items.count
            defer {
                if role == "AXRow", !items[had...].contains(where: { $0.kind != .field }) { let t = text(e, 5); if !t.isEmpty { spots.append((t, e, true)) } }
            }
            let title = heading || role == "AXHeading", inside = role == "AXGroup" && !label.isEmpty && label.count < 40 ? label : group
            return .made(says.trimmingCharacters(in: .whitespacesAndNewlines), at, title, children.compactMap { visit($0, title, depth + 1, isList, inside) })
        }
        let tree = visit(root, false, 0, false, "") ?? PageNode()
        Page.note("[\(count) nodes \(Int(Date().timeIntervalSince(began) * 1000)) ms] ")
        return Page(url: link(copy(root, "AXURL")), items: items, title: [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { copy(root, $0) as? String }.first { !$0.isEmpty } ?? "", texts: texts, elements: elements, tree: tree, spots: spots)
    }

    /// What was read and pressed, for tests only.
    nonisolated(unsafe) static var times = ""
    private static let testing = CommandLine.arguments.contains("--test")
    static func note(_ s: @autoclosure () -> String) { if testing { times += s() } }

    private static func dateParts(_ e: AXUIElement) -> String? {
        var part: [String: Int] = [:]
        func look(_ e: AXUIElement, _ depth: Int) {
            for c in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where depth > 0 {
                if copy(c, kAXRoleAttribute) as? String == "AXIncrementor", let n = (copy(c, kAXValueAttribute) as? NSNumber)?.intValue ?? (copy(c, kAXValueAttribute) as? String).flatMap(Int.init), let t = copy(c, kAXTitleAttribute) as? String {
                    for k in ["day", "month", "year"] where t.lowercased().hasPrefix(k) { part[k] = n }
                } else { look(c, depth - 1) }
            }
        }
        look(e, 4)
        guard let d = part["day"], let m = part["month"], let y = part["year"], y > 1900, (1...12).contains(m), (1...31).contains(d) else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    private static func hasButton(_ e: AXUIElement, _ depth: Int) -> Bool {
        depth > 0 && (copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).contains { ["AXButton", "AXCheckBox", "AXRadioButton", "AXLink"].contains(copy($0, kAXRoleAttribute) as? String ?? "") || hasButton($0, depth - 1) }
    }

    static func text(_ e: AXUIElement, _ depth: Int) -> String {
        var left = 150 // elements to look at: some pages put thousands inside one link
        func look(_ e: AXUIElement, _ depth: Int) -> String {
            guard left > 0 else { return "" }
            left -= 1
            if ["AXStaticText", "AXTextField"].contains(copy(e, kAXRoleAttribute) as? String ?? "") {
                return copy(e, kAXSubroleAttribute) as? String == "AXSecureTextField" ? "" : (copy(e, kAXValueAttribute) as? String).map { String($0.prefix(600)) } ?? ""
            }
            guard depth > 0 else { return "" }
            return (copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).map { look($0, depth - 1) }.filter { !$0.isEmpty }.joined(separator: " ")
        }
        return String(look(e, depth).prefix(2000)).latinDigits
    }

    /// For `--test page`.
    static func describe(_ window: AXUIElement) -> String {
        var out = "", budget = 4000
        func visit(_ e: AXUIElement, _ depth: Int) {
            guard out.count < 2_000_000, depth < 120 else { return }
            let role = copy(e, kAXRoleAttribute) as? String ?? "?"
            let more = [kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute, "AXSelected", kAXExpandedAttribute, kAXEnabledAttribute, "AXHasPopup", "AXDOMIdentifier", "AXInvalid"].compactMap { a in
                copy(e, a).flatMap { v -> String? in let t = "\(v)".prefix(80); return t.isEmpty || (a == kAXEnabledAttribute && t == "1") || (a == "AXSelected" && t == "0") || (a == "AXInvalid" && t == "false") || t.hasPrefix("<AX") ? nil : a.dropFirst(2) + "=" + t } }
            if role != "AXGroup" || !more.isEmpty { out += String(repeating: " ", count: min(depth, 40)) + role.dropFirst(2) + " " + more.joined(separator: " | ") + "\n" }
            for c in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(c, depth + 1) }
        }
        visit(webArea(window, &budget) ?? window, 0)
        return out
    }

    /// The player's own button.
    func button(_ start: String) -> Int? {
        items.firstIndex { $0.kind == .button && VoiceCommand.matches("^\(start)( |$|\\()", $0.label) && !VoiceCommand.matches("play (all|next|video)", $0.label) }
    }

    /// Every press on a page goes through here, whoever asks for it. What costs money is never pressed; what sends or loses
    /// something only if you `agreed` to exactly that.
    @discardableResult
    func press(_ i: Int, agreed: Bool = false) -> Bool {
        switch Picker.care(items[i]) {
        case .never: return false
        case .ask where !agreed: return false
        default: break
        }
        // Do not scroll to it first: the browser then drops the press.
        let r = AXUIElementPerformAction(elements[i], kAXPressAction as CFString)
        Page.note("<press \(items[i].label.prefix(24)): \(r.rawValue)> ")
        return r == .success
    }

    static func copy(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    private static func link(_ v: Any?) -> URL? { v as? URL ?? (v as? String).flatMap(URL.init(string:)) }
}

/// Plays and presses what you ask for, knowing what is on the screen and what you did before.
@MainActor
final class Assistant {
    var talk = Conversation()
    var opened = 0              // how much was on the page before a field was opened
    var log: ((String) -> Void)?
    let marks = Marks()
    /// What you were asked to say yes to: these words, on this very thing, a moment ago.
    struct Promise { let label: String, element: AXUIElement?, at: Double }
    var promised: Promise?
    var before: Set<String> = [] // the labels on the page before a field was opened
    /// Where addresses are opened. Tests use a separate browser.
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var now: Double { ProcessInfo.processInfo.systemUptime }
    typealias Result = (text: String, worked: Bool)

    /// You have just called: gets the page ready while you speak.
    func prepare(_ display: Display) { Task { _ = await look(display, newerThan: 0.5); _ = await view(display) } }

    /// What is on the page in front, read moments ago or now. Kept only for the request at hand.
    private var seen: (page: Page, display: String, at: Double)?
    private var looking: Task<Page?, Never>?
    func look(_ display: Display, newerThan age: Double = 4) async -> Page? {
        if let s = seen, s.display == display.id, now - s.at < age { return s.page }
        if let looking { return await looking.value }
        guard let w = Windows.front(on: display) else { return nil }
        let t = Task { await Page.read(w, wait: 2.5) }
        looking = t
        let page = await t.value
        looking = nil
        seen = page.map { ($0, display.id, now) }
        return page
    }
    /// The page has changed, or you are done.
    func forget() { seen = nil; read = nil }

    // MARK: questions about the page

    private var read: (view: PageView, at: Double)?
    private var asked = PageTalk()
    private func key(_ p: Page) -> String { p.url?.absoluteString ?? p.title }
    /// The page as lists, tables and text, for questions about it.
    func view(_ display: Display) async -> PageView? {
        guard let page = await look(display) else { return nil }
        if let read, let seen, read.at == seen.at { return read.view }
        let at = seen?.at, v = await Task.detached(priority: .userInitiated) { PageView(title: page.title, items: page.items, tree: page.tree) }.value
        if let at, at == seen?.at { read = (v, at) }
        return v
    }
    func talkedAbout(_ display: Display) async -> PageTalk? { await look(display).flatMap { asked.fresh(now, key($0)) } }

    /// The answer, from this page and on this Mac. Nil: the page does not say.
    func tell(_ said: String, on display: Display) async -> (question: PageQuestion, answer: PageAnswer?)? {
        guard var v = await view(display) else { return nil }
        let before = await talkedAbout(display)
        guard var q = PageQuestion.parse(said, v, before) else { return nil }
        if v.covered, let page = seen?.page, let x = page.items.firstIndex(where: Form.closes) {
            // Close what lies over the page, as you would, and look again.
            page.press(x)
            forget()
            try? await Task.sleep(for: .milliseconds(700))
            guard let w = await view(display) else { return (q, nil) }
            v = w
            q = PageQuestion.parse(said, v, before) ?? q
        }
        // The list is still loading, for instance after a filter was set.
        if case .best = q.kind, v.entries.isEmpty {
            let until = now + 3
            while now < until, v.entries.isEmpty, !Task.isCancelled { forget(); try? await Task.sleep(for: .milliseconds(300)); v = await view(display) ?? v }
            q = PageQuestion.parse(said, v, before) ?? q
        }
        if let a = v.answer(q, before) { return (q, a) }
        guard #available(macOS 26, *), VoiceBrain.isAvailable else { return (q, nil) }
        let entry = v.entry(for: q, before)
        let text = try? await (q.kind == .about ? VoiceBrain.sum(v) : VoiceBrain.read(said, v, entry: entry))
        return (q, text.map { PageAnswer(text: $0, entry: entry) })
    }
    /// It has been said, so "open it" and "and the fastest?" have a meaning.
    func told(_ q: PageQuestion, _ a: PageAnswer, on display: Display) async {
        if let p = await look(display, newerThan: 60) { asked.said(q, a.entry, page: key(p), now: now) }
    }

    /// "Open the cheapest one", and "open it" after an answer.
    private func openAsked(_ c: VoiceCommand, on display: Display) async -> Result {
        guard let v = await view(display), let page = seen?.page else { return ("Can't see that here", false) }
        let before = await talkedAbout(display)
        guard let q = PageQuestion.parse(c.name, v, before) else { return ("Can't see that here", false) }
        var entry = before?.entry
        if case .best = q.kind {
            guard let a = v.answer(q, before) else { return ("Can't see that here", false) }
            guard let e = a.entry else { return (a.text, false) }
            asked.said(q, e, page: key(page), now: now)
            entry = e
        }
        // The list may have been put together anew since.
        guard let e = entry, let i = (v.entries.first { $0 == e } ?? v.entries.first { $0.title == e.title && $0.shown[.price] == e.shown[.price] && $0.shown[.departure] == e.shown[.departure] })?.item, page.items.indices.contains(i) else { return ("Can't see that here", false) }
        guard Picker.care(page.items[i]) == .free || VoiceCommand.matches(#"\bselect (flight|this)"#, page.items[i].label) else { return ("Better pressed by hand: “\(short(e.title))”", false) }
        let title = short(e.title) + (e.values[.price] != nil ? ", \(PageView.value(e, .price))" : "")
        if page.items[i].video != nil {
            let films = v.entries.compactMap(\.item).filter { page.items[$0].video != nil }
            return await press(page, i, list: films.map { page.items[$0] }, films.firstIndex(of: i) ?? 0, display)
        }
        defer { forget() }
        if page.press(i) { return ("Opened “\(title)”", true) }
        guard page.items[i].kind == .link, let u = URL(string: page.items[i].url), ["http", "https"].contains(u.scheme) else { return ("Can't see that here", false) }
        go(u, display)
        return ("Opened “\(title)”", true)
    }

    func wondered(_ question: String) { talk.asked(question, now: now) }

    /// "Search for jazz" while YouTube is in front means there, unless you say Google or the web.
    func search(_ c: VoiceCommand, on display: Display) async -> Result {
        var site = c.on == "web" ? "" : c.on
        if c.on.isEmpty, let w = Windows.front(on: display), let here = await Page.address(w)?.host().flatMap({ SiteSearch.site(host: $0) }) { site = here }
        let words = talk.fill(c.name, now: now)
        guard !words.isEmpty, let url = SiteSearch.url(words, on: site) else { return ("Search for what?", false) }
        talk.searched(words, on: site, now: now)
        go(url, display)
        return (VoiceCommand(.search, name: words, on: site).title, true)
    }

    /// The new page belongs in the browser you are looking at.
    private func go(_ url: URL, _ display: Display) {
        Windows.focus(on: display)
        open(url)
    }

    func play(_ c: VoiceCommand, on display: Display) async -> Result {
        let words = talk.fill(c.name, now: now)
        let page = await Windows.front(on: display).asyncMap { await Page.read($0) } ?? nil
        if let page, page.site == "youtube" {
            let shown = Picker.videos(page.items)
            // Watching what you picked from a list: "next" goes on in that list, and so does a quick correction. Later on,
            // "the second one" means the suggestions you see beside the video.
            let picked = page.videoID != nil && talk.fresh(now) && talk.chosen.map { talk.listed[$0].video == page.videoID } == true
            if picked, c.name.isEmpty, let nth = c.nth, abs(nth) == VoiceCommand.next || talk.correcting(now), let i = Picker.at(nth, of: talk.listed.count, after: talk.chosen) {
                return await watch(talk.listed, i, display, over: page)
            }
            if picked, c.nth == nil, let i = Picker.find(words, in: talk.listed, among: Array(talk.listed.indices), atLeast: 0.8), i != talk.chosen { return await watch(talk.listed, i, display, over: page) }
            if c.name.isEmpty, let nth = c.nth {
                let last = talk.fresh(now) ? talk.chosen.flatMap { c in shown.firstIndex { page.items[$0].video == talk.listed[c].video } } : nil
                if let i = Picker.at(nth, of: shown.count, after: last) {
                    return await press(page, shown[i], list: shown.map { page.items[$0] }, i, display)
                }
            } else if c.nth == nil, let i = Picker.find(words, in: page.items, among: shown, atLeast: 0.8), let at = shown.firstIndex(of: i) {
                return await press(page, i, list: shown.map { page.items[$0] }, at, display)
            }
        }
        if c.name.isEmpty {
            // Not on YouTube now, but you were just before.
            guard talk.fresh(now) else { return ("Which video?", false) }
            if !talk.listed.isEmpty, let i = Picker.at(c.nth ?? 1, of: talk.listed.count, after: talk.chosen) { return await watch(talk.listed, i, display) }
            guard !talk.topic.isEmpty else { return ("Which video?", false) }
        }
        let query = words.isEmpty ? talk.topic : words
        let found = await YouTubeSearch.videos(query).map(\.item)
        guard !found.isEmpty else {
            // Better to show the results than nothing.
            guard let url = SiteSearch.url(query, on: "youtube") else { return ("Which video?", false) }
            talk.searched(query, on: "youtube", now: now)
            go(url, display)
            return ("No video found, showing the results", false)
        }
        talk.searched(query, on: "youtube", now: now)
        guard let i = c.nth.map({ Picker.at($0, of: found.count, after: nil) }) ?? best(query, found) else { return ("No video found", false) }
        return await watch(found, i, display, over: page)
    }

    /// YouTube's own order is good; a clearly better title further down wins.
    private func best(_ words: String, _ found: [PageItem]) -> Int? {
        let first = Picker.likeness(words, found[0])
        guard first < 0.8, let i = Picker.find(words, in: found, among: Array(found.indices.prefix(8)), atLeast: 0.8), Picker.likeness(words, found[i]) > first + 0.2 else { return 0 }
        return i
    }

    private func press(_ page: Page, _ item: Int, list: [PageItem], _ i: Int, _ display: Display) async -> Result {
        guard page.press(item), let id = page.items[item].video else { return await watch(list, i, display) }
        talk.chose(i, of: list, now: now)
        if await playing(id, display, within: 4) { return ("Playing “\(list[i].title)”", true) }
        return await watch(list, i, display)
    }

    private func watch(_ list: [PageItem], _ i: Int, _ display: Display, over page: Page? = nil) async -> Result {
        guard let id = list[i].video else { return ("No video found", false) }
        // It opens in a new tab. Two videos must not play at once.
        if let page, page.videoID != nil, let b = page.button("Pause") { page.press(b) }
        talk.chose(i, of: list, now: now)
        go(YouTube.watch(id), display)
        // Opened is certain; playing is checked, and started if the browser held it back.
        return await playing(id, display, within: 8) ? ("Playing “\(list[i].title)”", true) : ("The video did not open", false)
    }

    /// Waits for the video's page, and presses its play button if it did not start by itself.
    private func playing(_ id: String, _ display: Display, within seconds: Double) async -> Bool {
        let until = now + seconds
        var there = false
        while now < until {
            try? await Task.sleep(for: .milliseconds(350))
            guard let w = Windows.front(on: display), let a = await Page.address(w), a.absoluteString.contains(id) else { continue }
            there = true
            guard let p = await Page.read(w, wait: 0.2) else { continue }
            if p.button("Pause") != nil { return true }
            if let i = p.button("Play"), until - now < seconds - 1.2 { p.press(i); log?("voice play: pressed the play button") }
        }
        return there
    }

    func click(_ c: VoiceCommand, on display: Display) async -> Result {
        if c.on == "best" { return await openAsked(c, on: display) }
        guard let w = Windows.front(on: display), let page = await Page.read(w) else { return ("Can't see that here", false) }
        let videos = page.site == "youtube" ? Picker.videos(page.items) : []
        var i: Int?
        if c.on == "form" {
            // Some pages search by themselves once everything is filled in.
            guard let b = Form.submit(page.items), page.press(b) else { return ("Filled in", true) }
            return ("Searching", true)
        }
        if let nth = c.nth {
            // "The second one": videos on YouTube, else results, else the list you chose from before.
            if c.on.isEmpty || c.on == "result", !videos.isEmpty { return await play(VoiceCommand(.play, nth: nth), on: display) }
            let results = Picker.results(page.items)
            if results.isEmpty, talk.fresh(now), !talk.listed.isEmpty { return await play(VoiceCommand(.play, nth: nth), on: display) }
            let last = talk.fresh(now) ? talk.chosen : nil
            if let at = Picker.at(nth, of: results.count, after: last) { i = results[at]; talk.chose(at, of: results.map { page.items[$0] }, now: now) }
        } else if c.name == "skip", c.on == "button" {
            i = page.items.firstIndex(where: Picker.skipsAd)
        } else if let v = Picker.find(c.name, in: page.items, among: videos, atLeast: 0.8) {
            return await press(page, v, list: videos.map { page.items[$0] }, videos.firstIndex(of: v)!, display)
        } else {
            let among = page.items.indices.filter { c.on != "button" || page.items[$0].isControl && page.items[$0].kind != .field }
            i = Picker.find(c.name, in: page.items, among: among) ?? (c.on == "button" ? Picker.find(c.name, in: page.items, among: Array(page.items.indices)) : nil)
        }
        guard let i else {
            // The browser's own buttons, or text that takes a click.
            return c.name.isEmpty || c.nth != nil || c.name == "skip" ? ("Can't see that here", false) : await point(VoiceCommand(.point, name: c.name), on: display)
        }
        let item = page.items[i]
        if let ask = ask(item, c, page.elements[i]) { return ask }
        if item.kind == .field { return await enter(page.elements[i], item.label) }
        guard page.press(i, agreed: c.sure) else {
            guard item.kind == .link, let u = URL(string: item.url), ["http", "https"].contains(u.scheme) else { return ("Can't see that here", false) }
            go(u, display)
            return ("Opened “\(short(item.title))”", true)
        }
        return ((item.kind == .button ? "Pressed" : "Opened") + " “\(short(item.title))”", true)
    }

    /// Not an app, folder or website: perhaps something on the page.
    func open(_ name: String, on display: Display) async -> Result? {
        guard let w = Windows.front(on: display), let page = await Page.read(w, wait: 0.8), Picker.find(name, in: page.items, among: Array(page.items.indices), atLeast: 0.8) != nil else { return nil }
        return await click(VoiceCommand(.click, name: name), on: display)
    }

    private func short(_ s: String) -> String { s.count > 60 ? s.prefix(57) + "…" : s }
}

private extension Optional {
    func asyncMap<T>(_ f: (Wrapped) async -> T) async -> T? { if let self { return await f(self) } else { return nil } }
}

enum YouTubeSearch {
    /// The same page the browser would show, without your account.
    static func videos(_ words: String) async -> [YouTube.Video] {
        guard let url = SiteSearch.url(words, on: "youtube") else { return [] }
        var r = URLRequest(url: url, timeoutInterval: 6)
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        r.setValue(Locale.preferredLanguages.prefix(2).joined(separator: ","), forHTTPHeaderField: "Accept-Language")
        r.httpShouldHandleCookies = false
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return [] }
        return await Task.detached { YouTube.videos(inPage: String(decoding: d, as: UTF8.self)) }.value
    }
}
