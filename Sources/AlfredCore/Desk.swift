import Foundation

/// What people otherwise reach for the mouse or a shortcut for: the Mac itself, windows, menus, keys, and any spot on the
/// screen. Rules only, for whole sentences only: they work at once, without a language model, and talk does not set them off.
extension VoiceCommand {
    private static let lead = #"^(?:(?:hey|ok|okay|so|and|also|um|uh|well|now|then|please|just|quickly|can you|could you|would you|will you|i want you to|i'd like you to|i need you to|i want to|i'd like to|let's|go ahead and),? )*"#
    private static let tail = #"(?:,? (?:for me|please|now|right now|again|thanks|thank you|immediately))*$"#
    private static let it = #"(?:this|that|the|it|my|these|current)"#
    private static let mac = #"(?:mac|macbook|computer|laptop|machine|system)"#
    private static let screens = #"(?:screens?|displays?|monitors?)"#

    private static func says(_ p: String, _ s: String) -> Bool { matches(lead + "(?:" + p + ")" + tail, s) }
    private static func parts(_ p: String, _ s: String) -> [String]? { groups(lead + p + tail, s) }

    /// Everything the sentence asks for, if it is one of these. `apps` are the installed ones.
    public static func desk(_ said: String, apps: [String] = []) -> [VoiceCommand]? {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:"))).replacingOccurrences(of: "’", with: "'")
        guard !s.isEmpty, s.count <= 240 else { return nil }
        // "Type hello and press enter."
        if let g = groups(lead + #"(?:type|type in|write|enter) (.+?),? (?:and|then|and then) (?:press |hit )(?:the )?(enter|return|tab)(?: key)?"# + tail, s), !matches(#"\bnote\b"#, g[0]), !matches(#" (in|into) (the|my) "#, g[0]) {
            return [.init(.change, on: g[0]), .init(.key, name: g[1].lowercased() == "tab" ? "tab" : "return")]
        }
        return one(s, apps).map { [$0] }
    }

    private static func one(_ s: String, _ apps: [String]) -> VoiceCommand? {
        // The Mac itself.
        if says("lock(?: up)?(?: (?:\(it) )?(?:\(mac)|\(screens)))?|lock it(?: up)?|lock me out", s) { return .init(.lock) }
        if says("(?:turn|switch|shut|power)(?: off| down)? (?:(?:the|my|this|all|these|both|of) )*\(screens)(?: off| down)?|(?:turn|switch|shut|power) off (?:(?:the|my|this) )?laptop \(screens)|\(screens) off|black ?out (?:the |my )?\(screens)|put (?:the |my |all )*\(screens) to sleep|sleep (?:the |my )?\(screens)", s),
           matches(#"\b(off|down|black ?out|sleep)\b"#, s) {
            // "Turn the screen down" is dimmer to most people, and this one locks the Mac.
            return matches(#"\b(off|black ?out|sleep|shut)\b"#, s) ? .init(.screenOff) : .init(.darker)
        }
        if says("put (?:the |my |this )?\(mac) to sleep|(?:sleep|suspend) (?:the |my |this )?\(mac)|make (?:the |my )?\(mac) sleep", s) { return .init(.sleep) }
        if says(#"(?:take|grab|capture|make)(?: me)? (?:a |another )?(?:screen ?shot|screen ?grab|picture of (?:the|my|this) screen)(?: of (?:this|the|my|all)(?: screens?)?)?|screen ?shot(?: this| it)?"#, s) { return .init(.screenshot) }
        if says("(?:show|see|reveal)(?: me)? (?:the |my )?desktop|clear everything off (?:the|my) \(screens)", s) { return .init(.showDesktop) }
        if says(#"(?:open |show )?mission control|(?:show|see)(?: me)? (?:all|every)(?: of)?(?: the| my| open)* (?:windows?|apps)|(?:show|see)(?: me)? (?:what's|everything that's|everything) open"#, s) { return .init(.allWindows) }
        if says(#"(?:make (?:it|the screen|this|my screen) |turn (?:the |my )?(?:screen|brightness) )?(?:brighter|(?<=brightness )up)|brightness up|(?:turn up|increase|raise) (?:the |my )?(?:screen )?brightness|(?:it's|the screen is) too dark"#, s) { return .init(.brighter) }
        if says(#"(?:make (?:it|the screen|this|my screen) |turn (?:the |my )?(?:screen|brightness) )?(?:dimmer|darker|(?<=brightness )down)|brightness down|(?:turn down|decrease|reduce|lower|dim) (?:the |my )?(?:screen )?(?:brightness|screen)|(?:it's|the screen is) too bright"#, s) { return .init(.darker) }
        if let g = parts(#"(?:(?:turn|put) )?(?:the |my )?(?:volume|sound|it) (up|down) (?:by )?(?:a (?:bit|little)|\d+(?: ?%| per ?cent)?)"#, s) { return .init(g[0].lowercased() == "up" ? .louder : .quieter) }
        if let g = parts(#"(?:(?:set|turn|put|change|make) )?(?:the |my )?(?:volume|sound)(?: up| down)? (?:(?:to|at) )?([\w -]+?)(?: ?%| per ?cent)?"#, s), let n = number(g[0]) ?? ["half": 50, "full": 100, "maximum": 100, "max": 100][g[0].lowercased()], n <= 100 { return .init(.volume, nth: n) }

        // Numbers on everything that can be pressed.
        if says(#"(?:show|give|put|turn on|display)(?: me)?(?: up)?(?: the| some)? (?:numbers|labels|badges|hints)(?: on (?:everything|the screen|this|here|the page))?|numbers|number (?:everything|them|(?:the |all the )?(?:buttons|links))|what can i (?:click|press)(?: on)?(?: here)?"#, s) { return .init(.numbers) }
        if says(#"(?:hide|remove|clear|take away|turn off|no more|no)(?: the| those| these)? (?:numbers|labels|badges|hints)"#, s) { return .init(.hideNumbers) }

        // Any spot: right click, double click, hover.
        for (says, how) in [(#"right[- ]?click(?:ed)?|secondary click|open the (?:context |right[- ]click )?menu (?:for|of|on)"#, "right"), (#"double[- ]?click"#, "double"), (#"hover(?: over)?|point (?:at|to)|(?:move|put) (?:the |my )?(?:mouse|pointer|cursor) (?:to|over|on)"#, "hover")] {
            if let g = parts("(?:do a )?(?:\(says))(?: on)?(?: (?:the )?(?:number )?(.+?))?(?: button| link| icon| file| folder)?", s) {
                let what = matches(#"^(it|this|that|here|there|this one|that one)$"#, g[0]) ? "" : g[0]
                if how == "hover", what.isEmpty { return nil }
                if let n = number(what) { return .init(.point, on: how, nth: n) }
                return .init(.point, name: what, on: how)
            }
        }

        // Windows.
        if says("(?:put|place|arrange|show|make|tile) (?:(?:these|the|my|both|two|those|last|them) )*(?:windows? |apps? )?side by side|split (?:the |my )?\(screens)", s) { return .init(.place, name: "side by side") }
        let window = "(?:(?:this|that|the|my|current|front)(?: current| front)? (?:window|app|one)|this|that|it)"
        if let g = parts("(?:move|put|snap|send|place|throw|shift|bring|dock|drag|push|get) \(window)(?: over| across)? (?:to|on|onto|in|into|at|over to)(?: the| my)? (.+?)", s), let c = spot(g[0]) { return c }
        if let g = parts("(?:snap|dock|tile) \(window) (left|right)", s) { return .init(.place, name: g[0].lowercased()) }
        if says("(?:cent(?:er|re)) \(window)", s) { return .init(.place, name: "centre") }
        if says(#"(?:go to |switch to |show (?:me )?)?(?:the )?(?:next|other) window(?: of this app)?"#, s) { return .init(.key, name: "`", on: "command") }

        // Closing and quitting. A name must be an app that is here.
        if says("(?:close|shut)(?: down)? (?:this|that|it)(?: one| thing)?|close(?: this| the)? (?:thing|page|site|website)", s) { return .init(.closeWindow, on: "either") }
        if says("(?:close|shut)(?: down)? (?:(?:this|that|the|my|current|front|whole) )*window", s) { return .init(.closeWindow) }
        if says("(?:force )?quit(?: (?:this|that|it|the|current)(?: current)?(?: app| application| program)?)?|close (?:this|that|the|current)(?: current)? (?:app|application|program)", s) { return .init(.quit) }
        if let g = parts(#"(quit|exit|close|shut|shut down|kill|force quit) (?:the |my )?(.+?)(?: app| application| completely)*( windows?)?"#, s), !matches(#"\b(tabs?|screens?|full ?screen|desktop)\b|^(e-?mail|message|note|document|file|photo|book|call|map|song|chat)$"#, g[1]), case .app(let name)? = Openable.find(g[1], apps: apps) {
            let whole = matches("quit|exit|kill|shut down", g[0]) && g[2].isEmpty
            return .init(whole ? .quit : .closeApp, name: name)
        }

        // Tabs by number.
        let ordinals = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "last": 9]
        if let g = parts(#"(?:(?:go to|switch to|open|show(?: me)?|jump to) )?(?:the )?(\w+) tab"#, s), let n = ordinals[g[0].lowercased()] { return .init(.key, name: String(n), on: "command") }
        if let g = parts(#"(?:(?:go to|switch to|open|show(?: me)?|jump to) )?tab (?:number )?(\w+)"#, s), let n = number(g[0]), (1...8).contains(n) { return .init(.key, name: String(n), on: "command") }

        // Keys by name.
        if let g = parts(#"(?:press|hit|push|tap)(?: on)? (?:the )?(?:key )?(.+?)(?: (?:key|button|bar))?( twice| (?:two|three|four|five|six|seven|eight|nine|ten|\d+) times)?"#, s), let k = key(g[0]) {
            let n = g[1].contains("twice") ? 2 : number(g[1].replacingOccurrences(of: "times", with: "").trimmingCharacters(in: .whitespaces)) ?? 1
            return .init(.key, name: k.key, on: k.with, nth: n > 1 ? min(n, 20) : nil)
        }
        return usual.first { says($0.says, s) }.map { .init(.menu, name: $0.title, on: $0.keys) }
    }

    /// Where a window goes: part of this screen, or another screen.
    private static func spot(_ said: String) -> VoiceCommand? {
        let w = said.lowercased().replacingOccurrences(of: #" (?:of|on) (?:the|this|my) \#(screens)$"#, with: "", options: .regularExpression)
        if let g = groups("^(?:(left|right|other|next|main|big|laptop|upper|lower|top|bottom|vertical|portrait|tall|above|below)(?:[- ]?hand)? )?(?:mac'?s? |macbook'?s? )?(?:\(screens)|laptop|macbook)$", w) {
            let which = ["next": "other", "big": "main", "upper": "above", "top": "above", "lower": "below", "bottom": "below", "portrait": "vertical", "tall": "vertical"][g[0]] ?? g[0]
            if which.isEmpty { return matches("laptop|macbook", w) ? .init(.place, name: "laptop", on: "screen") : matches("screen above", w) ? .init(.place, name: "above", on: "screen") : nil }
            return .init(.place, name: which, on: "screen")
        }
        if let g = groups("^\(screens) (above|below)$", w) { return .init(.place, name: g[0], on: "screen") }
        if matches("^(?:cent(?:er|re)|middle)$", w) { return .init(.place, name: "centre") }
        if let g = groups(#"^(top|bottom|upper|lower)[- ](left|right)(?: corner| quarter)?$"#, w) { return .init(.place, name: (["upper": "top", "lower": "bottom"][g[0]] ?? g[0]) + " " + g[1]) }
        if let g = groups(#"^(left|right|top|bottom)(?:[- ]?hand)?(?: half| side| edge)?$"#, w) { return .init(.place, name: g[0]) }
        return nil
    }

    /// Commands nearly every app has. The app's own menu item is used if it has one, else the shortcut. `keys`: "shift+t" means ⇧⌘T.
    private static let usual: [(says: String, title: String, keys: String)] = [
        (#"copy(?: \#(it)| the (?:selection|text))?"#, "Copy", "c"), (#"paste(?: \#(it)| here| (?:that|this|it) here)?"#, "Paste", "v"), (#"cut(?: this| that| it)?"#, "Cut", "x"),
        (#"undo(?: \#(it)| the last (?:thing|change))?"#, "Undo", "z"), (#"redo(?: \#(it))?"#, "Redo", "shift+z"),
        (#"select (?:all|everything)(?: of it| of this| here)?"#, "Select All", "a"), (#"save(?: this| that| it| the (?:file|document)| my (?:work|changes))?"#, "Save", "s"),
        (#"print(?: this| that| it| the (?:page|document))?"#, "Print", "p"), (#"(?:find|search) (?:on|in|within) (?:this|the) (?:page|document|file)"#, "Find", "f"),
        (#"(?:open |make |start )?(?:a |another )?new window"#, "New Window", "n"), (#"(?:make |create )?(?:a )?new folder"#, "New Folder", "shift+n"),
        (#"(?:refresh|reload)(?: (?:this|the|that)(?: page| site| tab)?| it)?"#, "Reload", "r"),
        (#"zoom in(?: a (?:bit|little))?|make (?:the |this )?(?:text|page|letters|font) (?:bigger|larger)"#, "Zoom In", "+"), (#"zoom out(?: a (?:bit|little))?|make (?:the |this )?(?:text|page|letters|font) smaller"#, "Zoom Out", "-"),
        (#"(?:actual|normal|original|reset(?: the)?) (?:size|zoom)"#, "Actual Size", "0"),
        (#"(?:reopen|bring back|open again|restore)(?: the| that| my)?(?: last)?(?: closed)? tab(?: i (?:just )?closed)?|undo close tab"#, "Reopen Closed Tab", "shift+t"),
        (#"(?:go to |switch to )?(?:the )?next tab"#, "Next Tab", "control+tab"), (#"(?:go to |switch to |go back to )?(?:the )?(?:previous|last used) tab"#, "Previous Tab", "control+shift+tab"),
        (#"(?:go to |click |select )?(?:the )?(?:address|url|location) bar"#, "Address bar", "l"),
        (#"(?:make (?:it|this|that) )?bold"#, "Bold", "b"), (#"(?:make (?:it|this|that) )?italics?"#, "Italic", "i"), (#"underline(?: this| that| it)?"#, "Underline", "u"),
        (#"(?:open )?(?:the )?(?:app )?(?:settings|preferences) (?:of|for) (?:this|the) app"#, "Settings", ","),
    ]

    /// "Enter", "command shift T", "down arrow".
    static func key(_ said: String) -> (key: String, with: String)? {
        var w = said.lowercased().replacingOccurrences(of: "+", with: " ").split { $0 == " " || $0 == "-" }.map(String.init).filter { $0 != "and" && $0 != "plus" }
        var with: [String] = []
        while let m = w.first.flatMap({ ["command": "command", "cmd": "command", "control": "control", "ctrl": "control", "option": "option", "alt": "option", "shift": "shift"][$0] }) { with.append(m); w.removeFirst() }
        let name = w.joined(separator: " ")
        let named = ["enter": "return", "return": "return", "escape": "escape", "esc": "escape", "tab": "tab", "space": "space", "delete": "delete", "backspace": "delete", "up": "up", "up arrow": "up", "arrow up": "up", "down": "down", "down arrow": "down", "arrow down": "down",
                     "left arrow": "left", "arrow left": "left", "right arrow": "right", "arrow right": "right", "page up": "page up", "page down": "page down", "home": "home", "end": "end"]
        if let k = named[name] { return (k, with.joined(separator: "+")) }
        if !with.isEmpty, name == "left" || name == "right" { return (name, with.joined(separator: "+")) }
        // A letter alone is no key press: "press A" is a button.
        if !with.isEmpty, name.count == 1, name.first!.isLetter || name.first!.isNumber { return (name, with.joined(separator: "+")) }
        return nil
    }

    // MARK: numbers on the screen

    /// "Fourteen", "click 14", "right click number three", while the numbers are shown. Nil: something else was said.
    public static func marked(_ said: String) -> VoiceCommand? {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:"))).replacingOccurrences(of: "’", with: "'")
        if let c = one(s, []), c.action == .point, c.nth != nil { return c }
        guard let g = parts(#"(?:(?:click on|click|press|tap on|tap|select|choose|pick|open|go to|go for|hit|take|it's|that's)(?: the)? )?(?:the )?(?:number )?([\w -]+?)(?: one)?"#, s), let n = number(g[0], heard: true), n > 0 else { return nil }
        return .init(.point, nth: n)
    }

    /// 0 to 999, in figures or words. `heard`: a lone "to" or "for" is a number too.
    static func number(_ said: String, heard: Bool = false) -> Int? {
        let s = said.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        if let n = Int(s.replacingOccurrences(of: " ", with: "")), n < 1000 { return n }
        if heard, let n = ["to": 2, "too": 2, "for": 4, "won": 1, "ate": 8, "tree": 3, "sex": 6][s] { return n }
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
        var total = 0, last = 1000
        let words = s.split(separator: " ").map(String.init).filter { $0 != "and" }
        guard !words.isEmpty else { return nil }
        for (i, w) in words.enumerated() {
            if w == "hundred" { guard i > 0 || words.count > 1, last == 1 || total == 0 else { return nil }; total = max(total, 1) * 100; last = 100 }
            else if w == "a", words.dropFirst(i + 1).first == "hundred" { continue }
            else if let t = tens[w], last > 10 { total += t; last = 10 }
            else if let n = ones.firstIndex(of: w) ?? Int(w), n < 20, last > 1, last > 10 || n < 10 { total += n; last = 1 }
            else { return nil }
        }
        return total < 1000 ? total : nil
    }

    // MARK: menus and consent

    /// The words of a menu item in what you said: "choose export as PDF from the file menu" is "export as pdf".
    public static func menuWords(_ said: String) -> [String] {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:"))).replacingOccurrences(of: "’", with: "'")
        guard let g = groups(lead + #"(?:(?:choose|select|click(?: on)?|do|use|run|open|press|pick|go to) )?(?:the )?(.+?)(?:,? (?:in|from|under) (?:the )?[\w ]+ menu| menu item| option)?"# + tail, s) else { return [] }
        return Picker.words(g[0])
    }

    public static func consents(_ s: String) -> Bool { matches(#"^\W*((ok|okay|alfred),? )*(yes|yeah|yep|yup|sure|do it|go ahead|please do|go for it|confirm(ed)?|correct)(,? (please|alfred|do it|go ahead|do that|press it|send it|delete it|sure|i'm sure|that's right|thanks|thank you))*\W*$"#, s.replacingOccurrences(of: "’", with: "'")) }
    public static func refuses(_ s: String) -> Bool { matches(#"^\W*((ok|okay|alfred|oh),? )*(no|nope|nah|don't|do not|stop|cancel|leave it|never ?mind|wait|not now)\b(,? (no|please|alfred|thanks|thank you|don't|do that|do it|leave it|wait|stop|cancel|that|it|now))*\W*$"#, s.replacingOccurrences(of: "’", with: "'")) }
}
