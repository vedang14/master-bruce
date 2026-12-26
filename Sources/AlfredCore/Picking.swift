import Foundation

/// "Play the second one", "click Subscribe", "put on some jazz": things on the page, and things to play.
extension VoiceCommand {
    /// Positions: 1, 2, 3 ... from the top, -1 the last one, `next` and `previous` count from the one chosen before.
    public static let next = 1000, previous = -1000

    private static let ordinals: [(says: String, nth: Int)] = [
        ("first|1st|top|topmost", 1), ("second|2nd", 2), ("third|3rd", 3), ("fourth|4th", 4), ("fifth|5th", 5), ("sixth|6th", 6), ("seventh|7th", 7), ("eighth|8th", 8),
        ("ninth|9th", 9), ("tenth|10th", 10), ("last|bottom|final", -1), ("next|following", next), ("previous", previous)]
    private static let numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    private static let lead = #"^(?:(?:hey|ok|okay|so|and|also|um|uh|well|now|then|please|just|no|nope|actually|sorry|not that(?: one)?|instead|can you|could you|would you|will you|i want you to|i'd like you to|i need you to|i want to|i'd like to|i said|let's|go ahead and),? )*"#
    private static let start = #"play|watch|listen to|put on|start playing|start"#
    private static let choose = #"open up|open|click on|click|tap on|tap|press on|press|select|choose|pick|hit|go to|go into|go for|show me|show|take|start"#
    private static let film = #"youtube videos?|videos?|songs?|clips?|tracks?|shorts?|episodes?|music videos?|movies?"#
    private static let place = #"(?:,? (?:on|in|from|of|at|off) (?:the |this |that |my )?(?:list|page|screen|youtube|youtube page|results?|search results?|search|top|here|front|window|tab)(?: (?:here|there|page|results?|that i'm looking at|i'm looking at))*|,? (?:for me|please|now|instead|here|there|that you see|you see|that appears|that comes up|that shows up|you find))*"#

    static func pick(_ said: String) -> VoiceCommand? {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:"))).replacingOccurrences(of: "’", with: "'")
        if let g = groups(lead + "(" + start + "|" + choose + #")?(?: me)? ?(?:the |that |this |a |my )?(?:very )?("# + ordinals.map(\.says).joined(separator: "|") + #")(?: (youtube videos?|"# + film + #"|one|results?|links?|items?|options?|entry|articles?|suggestions?|recommendations?))?"# + place + "$", s) {
            let verb = g[g.count - 3].lowercased(), noun = g[g.count - 1].lowercased()
            guard let nth = ordinals.first(where: { matches("^(\($0.says))$", g[g.count - 2]) })?.nth, !noun.isEmpty || matches("^(\(start))$", verb) else { return nil }
            if matches("^(\(film))$", noun) || matches("^(play|watch|listen to|put on|start playing)$", verb) { return .init(.play, nth: nth) }
            return .init(.click, on: matches("result|link|article|entry", noun) ? "result" : "", nth: nth)
        }
        if let g = groups(lead + "(?:" + start + "|" + choose + #")?(?: me)? ?(?:the )?(?:(video|result|link|option|song) )?number (\d+|"# + numbers.joined(separator: "|") + ")" + place + "$", s), let n = Int(g[1]) ?? numbers.firstIndex(of: g[1].lowercased()).map({ $0 + 1 }), n > 0, n < 100 {
            return ["video", "song"].contains(g[0].lowercased()) || matches(#"\b(play|watch)\b"#, s) ? .init(.play, nth: n) : .init(.click, nth: n)
        }
        // "No, the one by 3Blue1Brown."
        if let g = groups(lead + "(?:" + start + "|" + choose + #")?(?: me)? ?(?:the|that) (?:one|video|song) (?:by|from|about|on|of|called|titled|named|that says|which says|with|where) (.+?)"# + place + "$", s), let w = g.last, !w.isEmpty {
            return matches(#"\b(play|watch|video|song|listen)\b"#, s) ? .init(.play, name: strip(w)) : .init(.click, name: strip(w))
        }
        if matches(lead + #"skip (?:the |this |that |these )?(?:ads?|advert|advertisement)s?$"#, s) { return .init(.click, name: "skip", on: "button") }
        if let g = groups(lead + #"(like|dislike|subscribe)(?: to)?(?: this| the| that)?(?: video| channel| song| one)?$"#, s) { return .init(.click, name: g[0].lowercased(), on: "button") }
        if let g = groups(lead + "(?:" + start + #")(?: me)?(?: (.+))?$"#, s) { return play(g[0], s) }
        if let g = groups(lead + #"(?:click on|click|tap on|tap|press on|press|select|choose|pick|hit)(?: the| that| on)* (.+?)(?: (button|link|icon))?"# + place + "$", s), !g[0].isEmpty, !matches(#"^(it|this|that|one)$"#, g[0]) {
            return .init(.click, name: g[0], on: g[1].isEmpty || g[1].lowercased() == "link" ? "" : "button")
        }
        return nil
    }

    private static func play(_ what: String, _ s: String) -> VoiceCommand? {
        // "Start" is also a word for opening apps.
        guard matches(#"\b(play|playing|watch|listen|put)\b"#, s), !matches(#"^(with|out|for time|a (part|role)|along)\b"#, what) else { return nil }
        if let g = groups(#"^(.+?) (?:on|in|from|using) (?:the |this )?("# + SiteSearch.pattern + ")$", what), let site = SiteSearch.name(g[1]), site != "youtube", site != "google" { return .init(.search, name: strip(g[0]), on: site) }
        let w = strip(what)
        if matches(#"^(|it|this|that|again|playback|(the|this|that|my) (music|video|song|clip|movie|track|audio|podcast)|music|video|song)$"#, w) { return .init(.playPause) }
        return .init(.play, name: w)
    }

    /// "The specific video called X on YouTube, please" -> "X".
    private static func strip(_ what: String) -> String {
        var w = what.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'.,"))
        for p in [#",? (for me|please|now|instead)$"#, #",? (on|from|in|using) (the |this |my )?(youtube|you tube)( page| tab| app)?$"#, #",? (for me|please|now)$"#,
                  #"^(me )?((a|an|the|this|that|some|any) )?((specific|particular|certain|exact|same|youtube|music) )*(videos?|songs?|clips?|tracks?|music)( on youtube)?,? (called|titled|entitled|named|with (the|a) (title|name)( of)?|whose (title|name) is|by the (name|title) of|which is called|that is called|that's called|that says|about|on|of|for|by|from) "#,
                  #"^(some|a bit of|a little|something (by|from|about|like)) "#] {
            w = w.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return w.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'.,"))
    }

    /// "Search YouTube for jazz and play the first video" is one thing: play the first video about jazz.
    static func searchThenPlay(_ s: String) -> VoiceCommand? {
        guard let g = groups(#"^(.+?),?(?: and)?(?: then)? ((?:play|watch|open|start|click on|click|select|put on)(?: me)? (?:the |that )?(?:very )?\w+(?: \w+){0,3})$"#, s), let last = pick(g[1]),
              last.action == .play || last.action == .click, let nth = last.nth, abs(nth) < 100, let first = whole(g[0]) ?? quick(g[0]), first.action == .search else { return nil }
        if first.on == "youtube" || (first.on.isEmpty && last.action == .play) { return .init(.play, name: first.name, nth: nth) }
        return nil
    }
}

/// What is on a page, as far as it can be chosen by voice.
public struct PageItem: Sendable, Equatable, Codable {
    /// A toggle is a tick box, radio button or tab; an option is one line of an open list; text cannot be pressed.
    public enum Kind: String, Sendable, Codable { case link, button, field, toggle, option, text }
    public let kind: Kind, label: String, url: String, heading: Bool
    public var by: String
    public var value = "", on: Bool?, enabled = true
    public var opens = false    // a list or menu opens when pressed
    public var under = ""       // the month above, for days in a calendar
    public var group = ""       // what its box is called, for fields that only say "City or airport"
    public init(_ kind: Kind, _ label: String, url: String = "", heading: Bool = false, by: String = "", value: String = "", on: Bool? = nil, enabled: Bool = true, opens: Bool = false, under: String = "", group: String = "") {
        self.group = group
        self.kind = kind; self.label = label; self.url = url; self.heading = heading; self.by = by
        self.value = value; self.on = on; self.enabled = enabled; self.opens = opens; self.under = under
    }
    public var isControl: Bool { kind == .button || kind == .field || kind == .toggle }
    /// YouTube's own number for a video.
    public var video: String? { VoiceCommand.groups(#"youtube\.com/watch\?(?:.*&)?v=([\w-]{6,})"#, url)?.first }
    /// Without "27 minutes, 3 seconds".
    public var title: String { label.replacingOccurrences(of: Self.length + "$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
    var timed: Bool { VoiceCommand.matches(Self.length + "$", label) }
    private static let length = #"[ ,]*(\d+ (hours?|minutes?|seconds?),? ?)+"#
}

public enum Picker {
    /// The videos listed on a YouTube page, in order, without adverts and Shorts. Positions in `items`.
    public static func videos(_ items: [PageItem]) -> [Int] {
        var seen: Set<String> = [], all: [Int] = []
        for (i, x) in items.enumerated() {
            guard let v = x.video, x.label.contains(where: \.isLetter), !seen.contains(v) else { continue }
            // Below an advert is a button about adverts, before the next video.
            let after = items[(i + 1)...].prefix(8).prefix { $0.video == nil || $0.video == v }
            if after.contains(where: { VoiceCommand.matches("^(my ad cent|sponsored|why this ad)", $0.label) || $0.url.contains("/aclk") || $0.url.contains("googleads") }) { continue }
            seen.insert(v); all.append(i)
        }
        // Real entries carry their length; other links to videos (chapters, the logo) do not.
        let timed = all.filter { items[$0].timed }
        return timed.count >= 3 ? timed : all
    }

    /// Search results and article lists: links that are headings.
    public static func results(_ items: [PageItem]) -> [Int] {
        var seen: Set<String> = []
        return items.indices.filter { items[$0].kind == .link && items[$0].heading && !items[$0].url.isEmpty && !items[$0].url.contains("/aclk") && items[$0].label.count > 3 && seen.insert(items[$0].url).inserted }
    }

    public static func at(_ nth: Int, of count: Int, after last: Int?) -> Int? {
        let i = nth == VoiceCommand.next ? (last ?? -1) + 1 : nth == VoiceCommand.previous ? (last ?? 0) - 1 : nth < 0 ? count + nth : nth - 1
        return (0..<count).contains(i) ? i : nil
    }

    static let small: Set = ["the", "a", "an", "of", "to", "in", "on", "and", "is", "it", "for", "by", "with", "video", "song", "one", "my", "me", "that", "this", "s"]
    public static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// How much of what you said is in this label, 0 to 1. Forgives small mishearings.
    public static func likeness(_ said: String, _ x: PageItem) -> Double {
        let all = words(said), main = all.filter { !small.contains($0) }, want = main.isEmpty ? all : main
        guard !want.isEmpty else { return 0 }
        let have = words(x.title + " " + x.by), joined = have.joined()
        var hit = 0.0
        for w in want {
            if have.contains(w) { hit += 1 }
            else if w.count >= 4, joined.contains(w) { hit += 0.9 }
            else if w.count >= 4, have.contains(where: { abs($0.count - w.count) <= 2 && distance($0, w) <= (w.count >= 7 ? 2 : 1) }) { hit += 0.8 }
        }
        return hit / Double(want.count)
    }

    /// The best match among these, or nil if none is close enough to be what you meant.
    public static func find(_ said: String, in items: [PageItem], among: [Int], atLeast: Double = 0.65) -> Int? {
        let scored = among.filter { items[$0].kind != .text }.map { i -> (Int, Double) in
            let l = likeness(said, items[i])
            // Of two that contain it, the one that says little else: "Search" over "Search with your voice".
            let extra = Double(max(0, words(items[i].title).count - words(said).count))
            return (i, l < atLeast ? 0 : l + 0.2 / (1 + extra))
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return scored.first { $0.1 == best.1 }!.0
    }

    /// "Skip" or "Skip Ad", and not "Skip navigation".
    public static func skipsAd(_ x: PageItem) -> Bool { x.kind == .button && VoiceCommand.matches(#"^skip( ads?\b.*| in \d+.*)?$"#, x.label) }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var before = row[0]; row[0] = i
            for j in 1...max(1, b.count) where !b.isEmpty {
                let old = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, before + (a[i - 1] == b[j - 1] ? 0 : 1))
                before = old
            }
        }
        return row[b.count]
    }
}

/// The videos in a YouTube results page, in order.
public enum YouTube {
    public struct Video: Equatable, Sendable {
        public let id: String, title: String, by: String
        public init(id: String, title: String, by: String) { self.id = id; self.title = title; self.by = by }
        public var item: PageItem { PageItem(.link, title, url: "https://www.youtube.com/watch?v=\(id)", by: by) }
    }
    public static func watch(_ id: String) -> URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }

    public static func videos(inPage html: String) -> [Video] {
        guard let a = html.range(of: "ytInitialData = "), let b = html.range(of: ";</script>", range: a.upperBound..<html.endIndex),
              let d = try? JSONSerialization.jsonObject(with: Data(html[a.upperBound..<b.lowerBound].utf8)) else { return [] }
        var out: [Video] = [], seen: Set<String> = []
        func text(_ x: Any?) -> String {
            let x = x as? [String: Any]
            return x?["simpleText"] as? String ?? (x?["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        }
        func list(_ x: Any) {
            if let l = x as? [Any] { l.forEach(list) }
            guard let o = x as? [String: Any] else { return }
            if let v = o["videoRenderer"] as? [String: Any], let id = v["videoId"] as? String, id.range(of: #"^[\w-]{6,20}$"#, options: .regularExpression) != nil, seen.insert(id).inserted {
                out.append(Video(id: id, title: text(v["title"]), by: text(v["ownerText"])))
            }
            // Dictionaries have no order; the lists that matter are arrays.
            for k in o.keys.sorted() where k != "videoRenderer" { list(o[k]!) }
        }
        let root = d as? [String: Any]
        let main = (((root?["contents"] as? [String: Any])?["twoColumnSearchResultsRenderer"] as? [String: Any])?["primaryContents"]) ?? d
        list(main)
        return out
    }
}

/// What you have been doing, so that "the second one" or "search for jazz" is understood. Kept in memory only.
public struct Conversation: Sendable {
    public private(set) var topic = "", site = "", listed: [PageItem] = [], chosen: Int?
    private var at = -Double.infinity
    /// The field changed last, for "no, the tenth" and "make it business".
    private var field = "", changedAt = -Double.infinity
    public init() {}
    public mutating func changed(_ name: String, now: Double) { field = name; changedAt = now }
    public func lastField(_ now: Double) -> String? { now - changedAt < 120 && !field.isEmpty ? field : nil }

    public func fresh(_ now: Double) -> Bool { now - at < 600 }
    /// You chose from a list a moment ago, so "no, the third one" still means that list, although the page has changed.
    public func correcting(_ now: Double) -> Bool { now - at < 90 && listed.count > 1 && chosen != nil }
    public mutating func searched(_ words: String, on site: String, now: Double) { topic = words; self.site = site; listed = []; chosen = nil; at = now }
    public mutating func asked(_ question: String, now: Double) {
        topic = question.replacingOccurrences(of: #"^((can|could) you )?(please )?(tell me |explain |describe |do you know )?(about |who |what |when |where |why |how |which )?((is|are|was|were|does|do|did)( the)? )?"#, with: "", options: [.regularExpression, .caseInsensitive])
        at = now
    }
    public mutating func chose(_ i: Int?, of list: [PageItem], now: Double) { listed = list; chosen = i; at = now }

    /// "Play a video about it" means what you were just talking about.
    public func fill(_ words: String, now: Double) -> String {
        guard fresh(now), !topic.isEmpty else { return words }
        if VoiceCommand.matches(#"^(it|this|that|them|him|her|the same( thing)?|this (topic|one)|that (topic|one))$"#, words) { return topic }
        return words
    }
}
