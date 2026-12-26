import Foundation

/// Requests recognised from the whole sentence, before it is split into steps: questions, notes, and searches on one website.
extension VoiceCommand {
    private static let polite = #"^((hey|ok|okay|so|and|also|um|uh|well|now|please|just|quickly|can you|could you|would you|will you|i want you to|i'd like you to|i need you to),? )*"#

    static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let r = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<max(1, m.numberOfRanges)).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    public static func matches(_ pattern: String, _ s: String) -> Bool { s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Every step, if ordinary code can tell. Nil: ask the language model.
    /// `page` is what is on the screen: words that name something there mean that.
    public static func direct(_ said: String, apps: [String] = [], page: [PageItem] = [], last: String? = nil) -> [VoiceCommand]? {
        // Rules are for short sentences; on very long ones some would take seconds. A long question is still one.
        guard said.count <= 240 else { return said.count < 1200 && asks(said) && !isNegated(said) ? [.init(.question, name: said)] : nil }
        if let done = desk(said, apps: apps) { return done }
        if let two = inOneBreath(said, apps: apps) { return joined(two) }
        if matches(polite + "(write|make|take|jot) .*\\bnote\\b", said) { if let one = whole(said) { return [one] } }
        else if let here = Form.onPage(said, page, last: last) { return here }
        else if let one = Form.spoken(said) { return [one] }
        if let one = whole(said) { return [one] }
        // A title may contain "and go" or "then": it is several steps only if every later one is a known command.
        if let one = pick(said), one.action == .play, !one.name.isEmpty {
            let more = parts(said).dropFirst().map { quick($0, apps: apps) }
            if more.isEmpty || more.contains(where: { $0 == nil || $0?.action == .play }) { return [one] }
        }
        let steps = parts(said).map { quick($0, apps: apps) }
        return steps.contains { $0 == nil } ? nil : joined(steps.compactMap { $0 })
    }

    /// How long a silence means that you are done, in seconds. A short command has nothing to follow; in the middle of a
    /// title, a question or a date people stop to think.
    public static func patience(_ plan: [VoiceCommand], _ said: String) -> Double {
        if isUnfinished(said) || plan.isEmpty { return 2.4 }
        return plan.map { c -> Double in
            switch c.action {
            case .note: return 2.2
            case .change: return c.on.isEmpty ? 2.2 : 1.5
            case .search, .question: return 1.6
            case .play, .click: return c.name.isEmpty ? 0.9 : 1.5
            case .open: return 1.1
            // Someone may go on: "copy ... that link", "lock the ... door".
            case .lock, .screenOff, .sleep, .quit, .closeApp, .place, .menu, .key: return 1.0
            default: return 0.8
            }
        }.max() ?? 2.4
    }
    public static func endsListening(_ s: String) -> Bool { matches(#"^\W*((ok|okay|thanks|thank you|alright|please),? )*(stop listening|that's all|that is all|that will be all|go to sleep|we're done|i'm done|you can (stop|go)( now)?|bye|goodbye|stop now)( now| for now| please| thanks?| thank you)*\W*$"#, s.replacingOccurrences(of: "’", with: "'")) }
    public static func startsListening(_ s: String) -> Bool { matches(#"^\W*((ok|okay|please|can you|now),? )*(keep listening|stay (on|open|awake|with me)|don't stop listening|listen continuously|always listen)( for now| please| to me)*\W*$"#, s.replacingOccurrences(of: "’", with: "'")) }

    /// "Open YouTube and search for jazz" is a search on YouTube.
    static func joined(_ steps: [VoiceCommand]) -> [VoiceCommand] {
        var out: [VoiceCommand] = []
        for s in steps {
            if s.action == .search, s.on.isEmpty, let l = out.last, l.action == .open, let site = SiteSearch.name(l.name) {
                out[out.count - 1] = VoiceCommand(.search, name: s.name, on: site)
            } else if s.action == .search, s.on == "tab" { out.append(VoiceCommand(.search, name: s.name)) } else { out.append(s) }
        }
        return out
    }

    public static func whole(_ said: String) -> VoiceCommand? {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:"))).replacingOccurrences(of: "’", with: "'")
        return note(s) ?? searchThenPlay(s) ?? siteSearch(s) ?? question(s)
    }

    private static func note(_ s: String) -> VoiceCommand? {
        let make = polite + #"(?:write|make|take|create|add|jot|start|leave)(?: me| down| up)* (?:a |an |the |another )?(?:new |quick |short |small |little )*note(?: down)?(?: for me| in (?:my )?notes| to self| to myself)?"#
        // The words themselves.
        if let g = groups(make + #"(?:,? (?:saying|that says|which says|that|to say|reading)|:|,) (.+)$"#, s) ?? groups(make + #" (to .+)$"#, s)
            ?? groups(polite + #"(?:note(?: down)?|jot down|write down)(?: that| this down|:|,)? (.+)$"#, s), let words = g.last, !words.isEmpty {
            return .init(.note, name: words)
        }
        // Something to write about.
        if let g = groups(make + #" (?:about|on|for|regarding|explaining|with|of) (.+)$"#, s), let about = g.last { return .init(.note, name: about, on: "draft") }
        return nil
    }

    private static func siteSearch(_ s: String) -> VoiceCommand? {
        let find = #"(?:search|look|find|show|play|pull up|get|bring up|google|put on)(?: up| for| me| something| the| some)*"#
        func clean(_ q: String) -> String {
            q.replacingOccurrences(of: #",? (?:in|into|on|using) the search ?(?:bar|box|field)|,? (?:for me|please)$"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
        }
        func made(_ q: String, _ site: String) -> VoiceCommand? {
            let q = clean(q)
            guard let site = SiteSearch.name(site), !q.isEmpty else { return nil }
            return .init(.search, name: q, on: site)
        }
        let c = clean(s), sites = SiteSearch.pattern
        if let g = groups(polite + #"(?:open|go to|search|on|in) (?:up )?("# + sites + #")(?: for|,? and (?:then )?(?:search|look|find|play|type|show)(?: up| for| me| in)*) (.+)$"#, c), g.count >= 2 { return made(g[g.count - 1], g[g.count - 2]) }
        if let g = groups(polite + #"search (?:on |in )?(?:this |the |my )?("# + sites + #")(?: page| tab)?(?: for)? (.+)$"#, c), g.count >= 2 { return made(g[g.count - 1], g[g.count - 2]) }
        if matches(polite + #"(play|put on)\b"#, c) { return nil }
        if let g = groups(polite + find + #" (.+?) (?:on|in|from) (?:this |the |my )?("# + sites + #")$"#, c), g.count >= 2 { return made(g[g.count - 2], g[g.count - 1]) }
        if let g = groups(polite + find + #" (?:a |an |the |some |any )?((?:\w+ ){0,3})videos? (?:of|about|on|for|explaining|showing) (.+)$"#, c), g.count >= 2 { return made(g[g.count - 2] + g[g.count - 1], "youtube") }
        return nil
    }

    /// Whether the sentence asks for something to be told at all.
    static func asks(_ said: String) -> Bool {
        !matches(polite + #"(are|do|did|will|would|have|were|can|could|should) (you|we|they|he|she|i)\b"#, said)
            && (said.contains("?") || matches(#"\b(who|whose|what|whats|what's|when|where|why|how|which|curious|wonder|any idea|know|explain|tell me|describe|convert|translate|meaning|definition|difference)\b"#, said))
    }

    private static func question(_ s: String) -> VoiceCommand? {
        // "Search the web and tell me who won."
        if let g = groups(polite + #"(?:search|look|google|find|check|go)\b.*? and (?:then )?(?:tell me|let me know|give me|summari[sz]e|explain)(?: (?:about|what you find|the answer))?,? ?(.*)$"#, s), !matches(#"\b(window|screen|desktop|tab|my)\b"#, s) {
            return .init(.question, name: g.last!.split(separator: " ").count > 2 ? g.last! : s)
        }
        let asks = polite + #"(tell me (?!to\b)|explain |describe |summari[sz]e |do you know |any idea |i want to know |i'd like to know |i wonder |find out |check (if|whether|what|who|when|how) |give me (a |an |the )?((quick|short|brief|crisp|very|small) )*(summary|overview|rundown|answer|idea|update) |(who|whose|whom|what|when|where|why|how|which|what's|who's|when's|where's|how's|whats)\b|(is|are|was|were|does|do|did|will|should|has|have|can) (?!you|he|she|they|we|i|my|your|our|his|her|it|this|that|me)\w)"#
        let facts = polite + #"(convert .+ (to|into) |translate .+ (to|into) |(the |current )*(population|capital|price|weather|temperature|meaning|definition|height|age|distance|time|score|exchange rate|stock price) (of|in|for|between|from) )"#
        guard matches(asks, s) || matches(facts, s), s.split(separator: " ").count >= 3 else { return nil }
        // About what is on the screen, or possibly a command: the language model decides.
        if matches(#"\b(windows?|screens?|desktops?|pages?|tabs?|monitors?|display|scroll|minimi[sz]e|open (it|them|that)|(before|after|below|above) (this|that|it)|further (down|up)|this (bit|article|video|app)|my (photos|files|documents|downloads|calendar|messages|email|mail|notes|music))\b"#, s) { return nil }
        if matches(#"\b(he|she|they) (said|told|asked)\b"#, s) { return nil }
        return .init(.question, name: s)
    }
}

/// Websites Alfred can search directly.
public enum SiteSearch {
    private static let all: [(name: String, says: String, url: String)] = [
        ("youtube", "youtube|you tube", "https://www.youtube.com/results?search_query="), ("amazon", "amazon", "https://www.amazon.com/s?k="),
        ("wikipedia", "wikipedia", "https://en.wikipedia.org/w/index.php?search="), ("github", "github|git hub", "https://github.com/search?q="),
        ("reddit", "reddit", "https://www.reddit.com/search/?q="), ("google maps", "google maps|maps", "https://www.google.com/maps/search/"),
        ("linkedin", "linkedin|linked in", "https://www.linkedin.com/search/results/all/?keywords="), ("spotify", "spotify", "https://open.spotify.com/search/"),
        ("netflix", "netflix", "https://www.netflix.com/search?q="), ("google", "google", "https://www.google.com/search?q="),
    ]
    static let pattern = all.map(\.says).joined(separator: "|")
    static func name(_ said: String) -> String? { all.first { VoiceCommand.matches("^(\($0.says))$", said) }?.name }

    /// The site a page belongs to: "www.youtube.com" is youtube.
    public static func site(host: String) -> String? {
        let h = host.lowercased()
        if h.hasPrefix("maps.google.") { return "google maps" }
        return all.first { s in !s.name.contains(" ") && h.range(of: "(^|\\.)\(s.name)\\.[a-z.]+$", options: .regularExpression) != nil && (s.name != "google" || h.hasPrefix("www.google.") || h == "google.com") }?.name
    }

    public static func url(_ words: String, on site: String) -> URL? {
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~")
        let base = all.first { $0.name == site }?.url ?? "https://www.google.com/search?q="
        return words.addingPercentEncoding(withAllowedCharacters: ok).flatMap { URL(string: base + $0) }
    }
}

/// Turns an answer that arrives bit by bit into sentences fit to be read aloud.
public struct SpokenText {
    private var rest = ""
    public private(set) var all = ""
    public init() {}

    public mutating func add(_ s: String) -> [String] { rest += s; return take(end: false) }
    public mutating func finish() -> [String] { take(end: true) }
    /// What came before was only talk about looking things up.
    public mutating func startOver() { rest = ""; all = "" }

    private mutating func take(end: Bool) -> [String] {
        var out: [String] = []
        while let cut = Self.sentenceEnd(rest, end: end) {
            let s = Self.clean(String(rest[..<cut]))
            rest = String(rest[cut...])
            guard s.contains(where: \.isLetter) || s.contains(where: \.isNumber) else { continue }
            all += (all.isEmpty ? "" : " ") + s
            out += Self.short(s)
        }
        return out
    }

    private static func sentenceEnd(_ s: String, end: Bool) -> String.Index? {
        var i = s.startIndex
        while i < s.endIndex {
            let next = s.index(after: i)
            if s[i] == "\n" { return next }
            if ".!?".contains(s[i]), next < s.endIndex, s[next].isWhitespace {
                let word = s[..<i].split { $0.isWhitespace }.last.map { $0.lowercased() } ?? ""
                let short = ["dr", "mr", "mrs", "ms", "st", "vs", "no", "approx", "jr", "sr", "prof", "u.s", "u.k", "e.g", "i.e", "a.m", "p.m"].contains(word) || (word.count == 1 && s[i] == ".")
                if !short { return next }
            }
            i = next
        }
        return end && !s.isEmpty ? s.endIndex : nil
    }

    /// No links, marks or stage directions: they cannot be said, and the text may quote a web page.
    public static func clean(_ s: String) -> String {
        var t = s
        for (p, r) in [(#"\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\((?:https?://)[^)]*\)"#, ""), (#"https?://\S+"#, ""), (#"\[[^\]]*\]"#, ""), (#"[*_`#>|]+"#, ""), (#"^\s*[-•]\s+"#, ""), (#"\s*[–—]\s*"#, ", "), (#"\s+"#, " "), (#" ([.,!?])"#, "$1")] {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The voice makes under ten seconds at a time. Long sentences are split where one would breathe.
    static func short(_ s: String, limit: Int = 125) -> [String] {
        guard s.count > limit else { return [s] }
        let head = s.prefix(limit)
        let cut = head.lastIndex { ",;:".contains($0) }.flatMap { s.distance(from: s.startIndex, to: $0) > 30 ? s.index(after: $0) : nil } ?? head.lastIndex(of: " ") ?? head.endIndex
        return [String(s[..<cut]).trimmingCharacters(in: .whitespaces)] + short(String(s[cut...]).trimmingCharacters(in: .whitespaces), limit: limit)
    }
}
