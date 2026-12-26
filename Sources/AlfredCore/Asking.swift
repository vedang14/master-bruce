import Foundation

/// A question about what is on the page, answered by comparing and counting: exact, at once, and on this Mac.
public struct PageQuestion: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case best(Measure, high: Bool, rank: Int, count: Int)
        case count
        case detail(Measure?, nth: Int?)          // about one entry: "how long is the second one"
        case column(String, high: Bool), cell(row: Int, column: Int, table: Int)
        case about                                // what is this page?
        case free                                 // the language model reads the page
    }
    public enum Limit: Sendable, Equatable {
        case below(Measure, Double), above(Measure, Double), stops(Int), word(String), without(String)
    }
    public var kind: Kind, limits: [Limit] = [], text: String
    public var opens = false      // "open the cheapest one": not a question, but found the same way
    /// It is certainly about this page. Such a question never goes online, answered or not.
    public var here = true
}

/// What was asked a moment ago, for "and the fastest?", "how long is it?" and "open it".
public struct PageTalk: Sendable {
    public var question: PageQuestion?, entry: Entry?, page = ""
    private var at = -Double.infinity
    public init() {}
    public mutating func said(_ q: PageQuestion, _ e: Entry?, page: String, now: Double) { question = q; entry = e ?? entry; self.page = page; at = now }
    /// Only on the same page, and not for long.
    public func fresh(_ now: Double, _ page: String) -> PageTalk? { now - at < 150 && page == self.page ? self : nil }
}

extension PageQuestion {
    private static let lead = #"^(?:(?:hey|ok|okay|so|and|also|um|uh|well|now|then|please|no|actually|sorry|just|but),? )*"#
    private static let the = #"(?:the |a |an |my )?"#
    private static let measures: [(says: String, m: Measure, high: Bool)] = [
        (#"cheapest|cheaper|least expensive|less expensive|lowest[- ]priced|(lowest|best|smallest|cheapest) (total |overall )?(price|fare|cost|rate)|costs? (the )?least|most affordable"#, .price, false),
        (#"most expensive|more expensive|priciest|dearest|(highest|biggest) (price|fare|cost)|costs? (the )?most|costliest"#, .price, true),
        (#"fastest|faster|quickest|quicker|shortest|shorter|least time|gets (me |us )?there (the )?(fastest|quickest)"#, .duration, false), (#"longest|longer|most time"#, .duration, true),
        (#"(earliest|first) (arrival|to (arrive|land|get in|get there))|(arrives?|lands?|gets? (in|there)) (the )?(earliest|soonest|first|earlier)"#, .arrival, false), (#"(latest|last) (arrival|to (arrive|land))|(arrives?|lands?) (the )?(latest|last)"#, .arrival, true),
        (#"earliest|(leaves?|departs?|goes|takes off) (the )?(earliest|soonest|first|earlier)|first (flight|train|one|bus) (out|to leave|to depart|of the day)"#, .departure, false), (#"(leaves?|departs?|goes|takes off) (the )?(latest|last|later)|latest (flight|train|departure|bus)|last (flight|train|bus)"#, .departure, true),
        (#"(best|highest|top|better)[- ](rated|reviewed|rating|score|scoring|reviews?)|rated (the )?(highest|best|higher|better)|(highest|best) (guest |customer |user )?(rating|score|reviews?)"#, .rating, true), (#"(worst|lowest)[- ](rated|reviewed|rating|score|reviews?)|rated (the )?(lowest|worst)"#, .rating, false),
        (#"most (reviews|ratings|reviewed|rated)|most popular"#, .reviews, true), (#"most (views|viewed|watched|popular)"#, .views, true), (#"most (points|upvotes|upvoted|votes|voted|likes|liked)|most popular"#, .points, true),
        (#"most (comments|commented|discussed|talked about|replies)"#, .comments, true), (#"newest|most recent|latest|just (posted|uploaded|published)"#, .age, false), (#"oldest"#, .age, true),
        (#"closest|nearest|most central|closer|nearer"#, .distance, false), (#"farthest|furthest"#, .distance, true), (#"(fewest|least|fewer) (stops|layovers|connections|changes)"#, .stops, false), (#"best|better|nicest"#, .rating, true)]
    private static let details: [(says: String, m: Measure)] = [
        (#"how much(?= (is|are|was|for|does|do|did|will|would|to)\b|$)|price|cost|costs|fare|expensive"#, .price), (#"how long|duration|take|length"#, .duration), (#"(leave|leaves|leaving|depart|departs|departing|departure|take off|takes off)"#, .departure), (#"(arrive|arrives|arriving|arrival|land|lands|landing|get in|gets in|get there|gets there)"#, .arrival),
        (#"stops?|direct|non-?stop|layovers?"#, .stops), (#"how many (reviews|ratings)"#, .reviews), (#"rating|rated|score|stars"#, .rating), (#"views|viewed"#, .views), (#"points|upvotes|likes"#, .points), (#"comments"#, .comments), (#"how old|when was .* (posted|uploaded|published|added)"#, .age), (#"how far|distance"#, .distance)]
    /// Words for what is in a list, whatever it is.
    static let kinds: Set = ["flight", "flights", "hotel", "hotels", "option", "options", "one", "ones", "result", "results", "product", "products", "item", "items", "video", "videos", "ticket", "tickets", "place", "places", "property", "properties", "story", "stories", "article", "articles", "post", "posts", "thing", "things", "room", "rooms", "listing", "listings", "deal", "deals", "offer", "offers", "entry", "choice", "choices", "fare", "fares", "price", "prices", "model", "stay", "train", "trains", "link", "links", "airline", "airlines", "carrier"]
    private static let filler: Set = PageView.empty.union(["currently", "available", "all", "each", "every", "total", "overall", "also", "me", "my", "list", "shown", "see", "looking", "look", "than", "then", "less", "more", "under", "over", "below", "above", "before", "after", "between", "with", "without", "that", "leaves", "leave", "leaving", "depart", "departs", "departing", "arrives", "arrive", "arriving", "lands", "land", "takes", "take", "costs", "cost", "rated", "rating", "stars", "star", "least", "most", "out", "morning", "afternoon", "evening", "night", "tonight", "am", "pm", "stop", "stops", "nonstop", "non", "direct", "open", "select", "choose", "pick", "click", "book", "go", "rupees", "dollars", "dirhams", "euros", "pounds", "aed", "price", "up", "top", "three", "two", "five", "first", "second", "third", "fourth", "fifth", "next", "last", "gets", "get", "there", "in", "class", "round", "trip", "return", "way", "how", "money", "bucks", "ok", "okay", "please", "want", "need", "would", "like", "best", "one", "ones", "do", "you", "think", "which", "should", "i", "we", "now", "even", "still", "but", "instead", "say", "worst", "cheap", "fast", "time", "hours", "hour", "minutes", "no", "layover", "layovers", "tell", "far", "city", "centre", "center", "noon", "midnight", "anything", "something", "someone", "earlier", "later", "inch"])

    /// Part of the Mac or the day, not of the page.
    private static let elsewhere = #"\b(windows?|desktops?|tabs?|monitors?|display|volume|brightness|(my|laptop) battery|battery (level|left|percentage)|wi-?fi (password|network)|my (calendar|email|mail|inbox|messages?|notes|photos|files|downloads|day|schedule|meeting)|what (time|day|date) is it|today's date|remind)\b"#
    private static let explicit = #"\b((on|in|from|at) (this|the|that) (page|site|website|screen|list|article|story|table|post|listing|results?)|this (page|site|website|article|flight|hotel|product|video|listing|story|post|place|property|recipe|book|item|one|table|company|job|role|person|paper|thread|room|offer|deal|event|course|app|repo|repository|document|report)|(of|between|among) (these|them|those|the)|is there (one|any)|these|those|here|(the|that) (first|second|third|fourth|fifth|sixth|seventh|eighth|last|top|other) (one|flight|hotel|result|option|video|product|story|item|post|room|listing)|that one|the page|the article|the list|it|it's|its|this|i'm looking at|am i looking at|i am looking at|on (my|the) screen)\b"#
    private static let asks = #"(who|whose|who's|what|what's|whats|when|when's|where|where's|why|how|how's|which|is|are|was|were|does|do|did|has|have|can|will|tell me|give me|show me|find me|find|any idea|do you (see|know)|summari[sz]e|describe|explain|compare|name|list|read me|i want to know|i'd like to know|let me know)\b"#

    /// The words of a comparison, such as "cheapest", if it is one.
    static func comparison(_ s: String) -> String? { measures.first { VoiceCommand.matches("\\b(\($0.says))\\b", s) }?.says }
    static func yesOrNo(_ s: String) -> Bool { VoiceCommand.matches(lead + #"(is|are|was|were|does|do|did|has|have|can|will) "#, s) }
    static func tidy(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:\"“”"))).replacingOccurrences(of: "’", with: "'") }

    /// What you want to know, if it is something this page can tell. Nil: it is no such question.
    public static func parse(_ said: String, _ v: PageView, _ before: PageTalk? = nil) -> PageQuestion? {
        var s = tidy(said).latinDigits
        // "Not with IndiGo" must not become "with IndiGo".
        var without: [Limit] = []
        if let g = VoiceCommand.groups(#"((?:,? ?(?:but|and) )?\b(?:without|except(?: for)?|excluding|other than|besides|apart from|not (?:with|on|by|from|including)|that (?:isn't|is not|aren't|are not)|which (?:isn't|is not))(?: the| any| a)* )([\w-]+(?: [\w-]+)?)"#, s) {
            let named = Picker.words(g[1]).filter { !Picker.small.contains($0) && !kinds.contains($0) }
            if let w = named.first, v.entries.contains(where: { has($0, w) }) || Listing.airline(w.capitalized) != nil {
                without = [.without(w)]
                s = tidy(s.replacingOccurrences(of: g[0] + (g[1].lowercased().hasPrefix(w) && named.count < 2 ? String(g[1].prefix(w.count)) : g[1]), with: " ").replacingOccurrences(of: "  ", with: " "))
            }
        }
        guard !s.isEmpty, !v.pieces.isEmpty, s.count < 220, !VoiceCommand.matches(elsewhere, s), !VoiceCommand.matches(#"^(and |so |but )?(he|she|they|we|i) (said|told|asked|was|were|thought|think|had|went)\b"#, s) else { return nil }
        let opening = VoiceCommand.groups(lead + #"(?:can you |could you |would you |i want to |i'd like to |let's |i'll )?(open|open up|select|choose|pick|click on|click|take|take me to|go with|go for|go to|get me|book|play|watch) (.+)$"#, s)
        let isAsking = VoiceCommand.matches(lead + asks, s) || s.hasSuffix("?") || said.contains("?")
        // "And the fastest?", "under four hundred?": short, and not something to be done.
        let goesOn = VoiceCommand.matches(#"^((ok|okay|so|then|now|but),? )*(and|or|(what|how) about|what if)\b"#, s) || s.split(separator: " ").count <= 3 && !Form.isRequest(s)
        let more = before != nil && goesOn ? VoiceCommand.groups(#"^(?:(?:and|ok|okay|so|then|now|but|or),? )*(?:(?:what|how) about|what if (?:it's|it is|i want))? ?(.+)$"#, s)?.last : nil
        let here = VoiceCommand.matches(explicit, s)
        if !here, VoiceCommand.matches(#"\b(in the world|in history|of all time|ever (made|built|recorded))\b"#, s) { return nil }
        let limits = limits(s, v) + without

        // "Open it", "choose that one", after an answer.
        if let o = opening, before?.entry != nil, VoiceCommand.matches(#"^(it|this|that|this one|that one|the one|that flight|this flight|that hotel|that video|this video|that product|that story)( please| for me| then| up)*$"#, o[1]) { return PageQuestion(kind: .detail(nil, nth: nil), text: said, opens: true) }

        // Something lies over the page: the question still means the page.
        if v.covered, isAsking, here || measures.contains(where: { VoiceCommand.matches("\\b(\($0.says))\\b", s) }) { return PageQuestion(kind: .free, text: said) }

        // Tables: "who has the most points", "how many goals has Arsenal scored".
        if isAsking, let t = table(s, v) { return PageQuestion(kind: t, text: said) }

        // "What's the second cheapest nonstop flight?"
        if !v.entries.isEmpty, isAsking || opening != nil || measures.contains(where: { VoiceCommand.matches("^(the )?(\($0.says))\\b(?! first)", s) }) && s.split(separator: " ").count <= 7 || more != nil && s.split(separator: " ").count <= 8, let b = best(s, v) {
            let (words, unknown) = names(s, b.says, v)
            if unknown.isEmpty || here && opening == nil {
                // Several cheap ones are what the page's own "Cheapest" button is for.
                let plural = VoiceCommand.matches("(\(b.says)) (\\w+ )?(ones|flights|hotels|options|videos|products|results|items|tickets|fares)\\b", s)
                if b.count == 1, plural, !VoiceCommand.matches(lead + "(what|which|how|tell)", s) { return nil }
                let q = PageQuestion(kind: .best(b.m, high: b.high, rank: b.rank, count: b.count), limits: limits + (words + unknown).map(Limit.word), text: said)
                if let opening { return b.count == 1 && VoiceCommand.matches("\\b(\(b.says))\\b", opening[1]) ? { var q = q; q.opens = true; return q }() : nil }
                return q
            }
            if !here, !unknown.allSatisfy({ Listing.airline($0.capitalized) != nil }) { return nil } // something that is not in this list
            if !unknown.isEmpty { return PageQuestion(kind: .best(b.m, high: b.high, rank: b.rank, count: b.count), limits: limits + (words + unknown).map(Limit.word), text: said) }
        }
        // "What's the cheapest one?" names nothing else, so it means this page, even while its list is still loading.
        if isAsking || opening != nil, v.entries.isEmpty || v.isList && best(s, v) == nil, let x = measures.first(where: { VoiceCommand.matches("\\b(\($0.says))\\b", s) }), names(s, x.says, v).unknown.isEmpty, s.split(separator: " ").count > 2 {
            return PageQuestion(kind: .best(x.m, high: x.high, rank: 1, count: 1), limits: limits, text: said, opens: opening != nil)
        }
        guard opening == nil else { return nil }
        if VoiceCommand.matches(lead + #"what('s| is) (this|the) (\w+ )?about$"#, s) { return PageQuestion(kind: .about, text: said) }

        if isAsking, VoiceCommand.matches(#"\b(summari[sz]e|sum up|summary|gist|overview|rundown|key points|main points?|tl;?dr)\b"#, s), here || VoiceCommand.matches(#"^(please |can you |could you )*(summari[sz]e|sum up|give me (a |the )?(quick |short |brief )?(summary|gist|overview|rundown|key points|main points))( it| up| please| for me)*$"#, s) { return PageQuestion(kind: .about, text: said) }
        if VoiceCommand.matches(lead + #"(what('s| is| am i| are we)|tell me|do you know) (what )?(this|here|it|that|the|on|looking at|going on)? ?(page|site|website|article|story|post|video|document|paper|on this page|on (the|my) screen|here|this|it)?( is| i'm| i am)?( about| all about| looking at| on here| saying| for)?( here| this page)?$"#, s), VoiceCommand.matches(#"\b(about|looking at|on (this|the|my) (page|screen)|this (page|site|website|article|document)|saying)\b"#, s) { return PageQuestion(kind: .about, text: said) }

        // "How many nonstop flights are there?"
        if !v.entries.isEmpty, VoiceCommand.matches(lead + #"(how many|are there any|is there (a|an|any|anything|something|one)|any|anything|do (you|they|any)|show me any)\b"#, s) || !limits.isEmpty && VoiceCommand.matches(lead + #"(which|what) (ones?|flights?|hotels?|options?|products?|items?|videos?|results?|trains?)\b"#, s) {
            let (words, unknown) = names(s, "", v)
            let kind = !Set(Picker.words(s)).isDisjoint(with: kinds)
            if unknown.isEmpty, kind || !limits.isEmpty, before?.entry == nil || !VoiceCommand.matches(#"\b(it|that one|this one)\b"#, s) { return PageQuestion(kind: .count, limits: limits + words.map(Limit.word), text: said) }
        }

        // One of them: "what time does the second one land", "how much is it".
        if isAsking, !v.entries.isEmpty {
            let nth = position(s), m = details.first { VoiceCommand.matches("\\b(\($0.says))\\b", s) }?.m
            let that = before?.entry != nil && VoiceCommand.matches(#"\b(it|that|that one|this one|that flight|this flight|that hotel)\b"#, s)
            if m == nil, let nth, VoiceCommand.matches(lead + #"(what|which|who)('s| is) the [\w-]+( \w+)?( here| on (this|the) page| called)?$"#, s), v.entries.indices.contains(nth < 0 ? v.entries.count + nth : nth - 1) { return PageQuestion(kind: .detail(nil, nth: nth), limits: [], text: said) }
            if let nth, v.entries.indices.contains(nth < 0 ? v.entries.count + nth : nth - 1), here || !Set(Picker.words(s)).isDisjoint(with: kinds) { return PageQuestion(kind: .detail(m, nth: nth), text: said) }
            if that || m != nil && (2...3).contains(v.entries.count) && VoiceCommand.matches(#"\b(it|this|these|they)\b"#, s) { return PageQuestion(kind: .detail(m, nth: nil), text: said) }
            // "How much is the IndiGo flight?"
            let (words, unknown) = names(s, details.map(\.says).joined(separator: "|"), v)
            if let m, unknown.isEmpty, !words.isEmpty, v.entries.contains(where: { e in e.values[m] != nil && words.allSatisfy { has(e, $0) } }) { return PageQuestion(kind: .detail(m, nth: nil), limits: limits + words.map(Limit.word), text: said) }
        }

        // "What about nonstop ones?", "and with Emirates?", "under four hundred?"
        if let more, let last = before?.question, case .best = last.kind {
            let (words, unknown) = names(more, "", v)
            if unknown.isEmpty, !(limits.isEmpty && words.isEmpty), more.split(separator: " ").count <= 7, !VoiceCommand.matches("^(\(asks))", more) || more != s {
                var q = last; q.text = said; q.opens = false
                q.limits = limits + words.map(Limit.word)
                return q
            }
        }

        guard isAsking else { return nil }
        // Anything else: only if it is about this page, or everything you mention is on it.
        if VoiceCommand.matches(lead + #"(show me|find me|find|list|name|give me|let me know|can you|can i have|do you)\b"#, s), !here { return nil }
        let about = PageView.about(s)
        if here, !VoiceCommand.matches(#"^(how is it going|how's it going|what('s| is) it$|is it (ok|okay|raining|cold|hot|late)|how are|who is it|where is it going|what('s| is) (up|this|that)|is (that|this) (so|right|ok|okay|on|working)|are you)\b"#, s) { return PageQuestion(kind: .free, text: said) }
        if !here, !about.isEmpty, s.split(separator: " ").count >= 3, about.allSatisfy(v.has) {
            // "What are the ingredients?" has no meaning without the page, so it does not go online either.
            let bare = VoiceCommand.matches(#"\b(he|she|him|her|his|hers|they|their|them)\b"#, s) || about.count <= 2 && VoiceCommand.matches(#"\bthe \w"#, s) && !s.split(separator: " ").dropFirst().contains { $0.first?.isUppercase == true && $0.count > 1 }
            return PageQuestion(kind: .free, text: said, here: bare)
        }
        // "How long does the battery last?": half of it is here, so look; if the page has no answer, ask elsewhere.
        if !here, s.split(separator: " ").count >= 4, about.count <= 4, about.filter(v.has).count * 2 >= about.count, !about.isEmpty, VoiceCommand.matches(#"\bthe \w"#, s), !s.split(separator: " ").dropFirst().contains(where: { $0.first?.isUppercase == true && $0.count > 1 }) { return PageQuestion(kind: .free, text: said, here: false) }
        return nil
    }

    // MARK: parts of a question

    private static func best(_ s: String, _ v: PageView) -> (m: Measure, high: Bool, says: String, rank: Int, count: Int)? {
        for x in measures where VoiceCommand.matches("\\b(\(x.says))\\b", s) {
            // Most entries must say it, or the comparison means nothing.
            let n = v.entries.filter { $0.values[x.m] != nil }.count
            guard n >= 2, n * 2 >= v.entries.count else { continue }
            if (x.m == .departure || x.m == .arrival), !v.entries.contains(where: \.isFlight) { continue }
            var rank = 1, count = 1
            if let g = VoiceCommand.groups("\\b(second|third|fourth|2nd|3rd|4th|next)[- ](\(x.says))\\b", s) { rank = ["second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4, "next": 2][g[0].lowercased()] ?? 1 }
            if let g = VoiceCommand.groups("\\b(two|three|2|3) (\(x.says))\\b|\\b(\(x.says)) (two|three|2|3)\\b", s), let n = g.compactMap({ ["two": 2, "2": 2, "three": 3, "3": 3][$0.lowercased()] }).first { count = n }
            return (x.m, x.high, x.says, rank, count)
        }
        return nil
    }

    private static func position(_ s: String) -> Int? {
        let all = [("first|1st|top", 1), ("second|2nd", 2), ("third|3rd", 3), ("fourth|4th", 4), ("fifth|5th", 5), ("sixth|6th", 6), ("seventh|7th", 7), ("eighth|8th", 8), ("ninth|9th", 9), ("tenth|10th", 10), ("last|bottom", -1)]
        return all.first { VoiceCommand.matches("\\bthe (\($0.0))( \\w+)?( |$)", s) }?.1
    }

    /// Names in the question, and which of them are nowhere in the list.
    private static func names(_ s: String, _ says: String, _ v: PageView) -> (known: [String], unknown: [String]) {
        var bare = s
        if !says.isEmpty { bare = bare.replacingOccurrences(of: "\\b(\(says))\\b", with: " ", options: [.regularExpression, .caseInsensitive]) }
        bare = bare.replacingOccurrences(of: "(\(Listing.money))?\\d[\\d,.:]*( ?[ap]\\.?m\\b)?", with: " ", options: [.regularExpression, .caseInsensitive])
        bare = bare.replacingOccurrences(of: #"\b(what|which|who|how|where|when)'s\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
        let left = Picker.words(bare).filter { $0.count > 1 && !Picker.small.contains($0) && !filler.contains($0) && !kinds.contains($0) && Day.number($0) == nil }
        let sizes = VoiceCommand.matches(#"\b(under|below|over|above|than|before|after|by|least|most)\b"#, s) ? [] : Picker.words(s).filter { n in n.allSatisfy(\.isNumber) && v.entries.contains { has($0, n) } && !v.entries.allSatisfy { has($0, n) } }
        return (sizes + left.filter { w in v.entries.contains { has($0, w) } }, left.filter { w in !v.entries.contains { has($0, w) } })
    }
    static func has(_ e: Entry, _ word: String) -> Bool {
        let w = PageView.stem(word)
        // A flight run by one airline and also sold by Emirates is not an Emirates flight to you.
        if e.isFlight, Listing.airline(word.capitalized) != nil { return Picker.words(e.title).contains { PageView.stem($0) == w } }
        return Picker.words(e.title + " " + e.text).contains { PageView.stem($0) == w }
    }

    private static func amount(_ s: String) -> Double? {
        if let x = Listing.value(s.replacingOccurrences(of: " ", with: "")) { return x }
        // "five hundred", "forty thousand"
        let f = NumberFormatter(); f.numberStyle = .spellOut; f.locale = Locale(identifier: "en_US")
        var w = s.lowercased().replacingOccurrences(of: " and ", with: " ").trimmingCharacters(in: .whitespaces)
        if w.hasPrefix("a ") { w = "one " + w.dropFirst(2) }
        for a in [w, w.split(separator: " ").joined(separator: "-"), w.replacingOccurrences(of: #"\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety) (one|two|three|four|five|six|seven|eight|nine)\b"#, with: "$1-$2", options: .regularExpression)] { if let n = f.number(from: a) { return n.doubleValue } }
        return nil
    }

    private static func limits(_ s: String, _ v: PageView) -> [Limit] {
        var out: [Limit] = []
        let flights = v.entries.contains(where: \.isFlight)
        let sum = #"(?:"# + Listing.money + #")? ?(\d[\d,.]* ?k?|(?:(?:a|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|and)[ -]?)+)"#
        func time(_ g: [String]) -> Double? {
            guard var h = Double(g[0]) ?? Day.number(g[0]).map(Double.init), h < 24 else { return g[0].lowercased() == "noon" ? 720 : g[0].lowercased() == "midnight" ? 1440 : nil }
            if g[2].lowercased().hasPrefix("p"), h < 12 { h += 12 } else if g[2].lowercased().hasPrefix("a"), h == 12 { h = 0 }
            return h * 60 + (Double(g[1]) ?? 0)
        }
        if flights {
            let arrives = VoiceCommand.matches(#"\b(arriv\w*|lands?|landing|gets? (in|there)|there by)\b[^,]*\b(before|after|by|in the|until)\b"#, s)
            let m = arrives ? Measure.arrival : .departure
            if let g = VoiceCommand.groups(#"\b(?:before|by|until|earlier than) (\d{1,2}|noon|midnight|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?::(\d\d))? ?([ap]\.?m)?\b"#, s), let t = time(g) { out.append(.below(m, t)) }
            if let g = VoiceCommand.groups(#"\b(?:after|later than|from) (\d{1,2}|noon|midnight|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?::(\d\d))? ?([ap]\.?m)?\b"#, s), let t = time(g) { out.append(.above(m, t)) }
            for (w, a, b) in [("morning", 300.0, 720.0), ("afternoon", 720, 1020), ("evening", 1020, 1320), ("night", 1200, 1800)] where VoiceCommand.matches("\\b\(w)\\b", s) { out += [.above(m, a), .below(m, b)] }
        }
        if VoiceCommand.matches(#"\b(non-?stop|non stop|direct|without (a |any )?(stops?|layovers?|changes?)|no (stops?|layovers?|changes?))\b"#, s), v.entries.contains(where: { $0.values[.stops] != nil }) { out.append(.stops(0)) }
        else if VoiceCommand.matches(#"\b(one|1|a single)[- ]stop\b"#, s) { out.append(.stops(1)) }
        // Each with its own unit: "under 48000 and less than five hours".
        for (w, high) in [("under|below|less than|cheaper than|up to|at most|no more than|within|max(?:imum)?(?: of)?", false), ("over|above|more than|at least|longer than", true)] {
            guard let r = try? NSRegularExpression(pattern: "\\b(?:\(w)) " + sum + #" ?(hours?|hrs?|h|minutes?|mins?)?\b"#, options: .caseInsensitive) else { continue }
            for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let a = Range(m.range(at: 1), in: s), let x = amount(String(s[a])) else { continue }
                let unit = Range(m.range(at: 2), in: s).map { s[$0].lowercased() }
                if let unit { let t = unit.hasPrefix("h") ? x * 60 : x; out.append(high ? .above(.duration, t) : .below(.duration, t)) } else if !high { out.append(.below(.price, x)) }
            }
        }
        let score = #"\b(rated|rating|score|scored|stars?|reviews?)\b"#
        if let g = VoiceCommand.groups(#"\b(?:over|above|more than|at least|from|better than|higher than|minimum(?: of)?) "# + sum + #"(?! ?(?:hours?|hrs?|h|minutes?|mins?)\b)"#, s), let x = amount(g[0]) { out.append(.above(VoiceCommand.matches(score, s) && x <= 10 ? .rating : .price, x)) }
        return out.filter { l in if case .below(let m, _) = l { return v.entries.contains { $0.values[m] != nil } }; if case .above(let m, _) = l { return v.entries.contains { $0.values[m] != nil } }; return true }
    }

    private static func table(_ s: String, _ v: PageView) -> Kind? {
        let w = Set(Picker.words(s).map(PageView.stem))
        func column(_ t: Table) -> Int? {
            t.columns.indices.dropFirst().filter { !Picker.words(t.columns[$0]).filter { !Picker.small.contains($0) }.isEmpty }.filter { i in Picker.words(t.columns[i]).filter { !Picker.small.contains($0) }.allSatisfy { w.contains(PageView.stem($0)) } }.max { t.columns[$0].count < t.columns[$1].count }
        }
        for (n, t) in v.tables.enumerated() where t.rows.count >= 3 {
            guard let c = column(t) else { continue }
            // The row you name.
            let named = t.rows.indices.filter { r in guard t.rows[r] != t.columns else { return false }; let label = Picker.words(t.rows[r][0]).filter { !$0.allSatisfy(\.isNumber) }; return !label.isEmpty && label.allSatisfy { w.contains(PageView.stem($0)) } }
            if named.count == 1 { return .cell(row: named[0], column: c, table: n) }
            let high = VoiceCommand.matches(#"\b(most|highest|biggest|largest|greatest|best|top|longest)\b"#, s), low = VoiceCommand.matches(#"\b(fewest|least|lowest|smallest|worst|shortest)\b"#, s)
            if high != low, t.rows.filter({ PageView.number($0[c]) != nil }).count * 10 >= t.rows.count * 7 { return .column("\(n)\t\(c)", high: high) }
        }
        return nil
    }
}

public struct PageAnswer: Sendable, Equatable {
    public var text: String          // short and exact, as shown; Aloud makes the spoken words of it
    public var entry: Entry?
    public var found = true
    public init(text: String, entry: Entry? = nil, found: Bool = true) { self.text = text; self.entry = entry; self.found = found }
}

extension PageView {
    /// The answer, if comparing and counting can give it. Nil: the language model has to read.
    public func answer(_ q: PageQuestion, _ before: PageTalk? = nil) -> PageAnswer? {
        func fits(_ e: Entry, _ limits: [PageQuestion.Limit]) -> Bool {
            limits.allSatisfy { l in
                switch l {
                case .below(let m, let x): return e.values[m].map { (m == .arrival ? $0.truncatingRemainder(dividingBy: 1440) : $0) <= x } ?? false
                case .above(let m, let x): return e.values[m].map { (m == .arrival && x < 1440 ? $0.truncatingRemainder(dividingBy: 1440) : $0) >= x } ?? false
                case .stops(let n): return e.values[.stops] == Double(n)
                case .word(let w): return PageQuestion.has(e, w)
                case .without(let w): return !PageQuestion.has(e, w)
                }
            }
        }
        let some = entries.filter { fits($0, q.limits) }
        // Said once is enough.
        let partly = hasMore && { if case .best = before?.question?.kind { return false } else { return true } }()
        switch q.kind {
        case .best(let m, let high, let rank, let count):
            let known = entries.filter { $0.values[m] != nil }.count
            if known == 0 { return nil }
            // Shops leave the price out where they do not deliver. Say how few were compared.
            let few = known * 4 < entries.count * 3
            let all = some.filter { $0.values[m] != nil }
            if m == .price, Set(all.compactMap { $0.shown[.price].flatMap(Aloud.unit)?.one }).count > 1 { return PageAnswer(text: "The prices here are in different currencies, so I can't compare them.", found: false) }
            // The same price: the shorter, then the better rated.
            let order = all.enumerated().sorted { a, b in
                let (x, y) = (a.element.values[m]!, b.element.values[m]!)
                if x != y { return high ? x > y : x < y }
                let (p, r) = (a.element.values[m == .price ? .duration : .price] ?? .infinity, b.element.values[m == .price ? .duration : .price] ?? .infinity)
                return p != r ? p < r : a.offset < b.offset
            }.map(\.element)
            guard order.count >= rank else { return PageAnswer(text: "I don't see any\(Self.wording(q.limits)) among the \(entries.count) here.", found: false) }
            if count > 1, order.count > 1 {
                let few = order.prefix(count)
                return PageAnswer(text: few.map { "\($0.title), \(Self.value($0, m))" }.joined(separator: "; ") + ".", entry: few.first)
            }
            let e = order[rank - 1], same = all.filter { $0.values[m] == e.values[m] }.count - 1
            return PageAnswer(text: (few ? "Only \(known) of the \(entries.count) here say. Of those, " : partly ? "Of the \(entries.count) shown, " : "").appending(Self.sentence(e, m, high: high, rank: rank, limits: q.limits, same: rank == 1 ? same : 0, lower: few || partly)), entry: e)
        case .count:
            if q.limits.isEmpty { return PageAnswer(text: total.map { "The page says \($0)." } ?? "I can see \(entries.count).") }
            if some.isEmpty { return PageAnswer(text: "No, I don't see any\(Self.wording(q.limits)) among the \(entries.count) here.", found: false) }
            let low = some.filter { $0.values[.price] != nil }.min { $0.values[.price]! < $1.values[.price]! }
            let yes = VoiceCommand.matches(#"^\W*(\w+ )?(is|are|any|do)\b"#, q.text) ? "Yes, " : ""
            if some.count == 1 { return PageAnswer(text: "\(yes.isEmpty ? "One: " : "Yes, one: ")\(some[0].title)" + (low.map { ", \(Self.value($0, .price))." } ?? "."), entry: some[0]) }
            if some.count <= 3, some.count < entries.count { return PageAnswer(text: yes + some.map { $0.title + ($0.values[.price] != nil ? " at \(Self.value($0, .price))" : "") }.joined(separator: some.count == 2 ? " and " : ", ") + ".", entry: low ?? some.first) }
            return PageAnswer(text: "\(yes)\(some.count) of the \(entries.count) \(hasMore ? "shown" : "here")" + (low.map { ", from \(Self.value($0, .price))." } ?? "."), entry: low ?? some.first)
        case .detail(let m, let nth):
            let e = nth.flatMap { n in let i = n < 0 ? entries.count + n : n - 1; return entries.indices.contains(i) ? entries[i] : nil } ?? (q.limits.isEmpty ? before?.entry : some.filter { m == nil || $0.values[m!] != nil }.min { ($0.values[.price] ?? 0) < ($1.values[.price] ?? 0) })
            // "How much is this?" beside two sizes: both.
            if e == nil, let m, q.limits.isEmpty, (2...3).contains(entries.count), entries.allSatisfy({ $0.values[m] != nil }) { return PageAnswer(text: entries.map { "\($0.title): \(Self.value($0, m))" }.joined(separator: ", ") + ".") }
            guard let e else { return nil }
            if m == nil, nth != nil, VoiceCommand.matches(#"^\W*(\w+ )?(what|which|who)('s|’s| is) the [\w-]+( \w+)?( here| on (this|the) page| called)?\W*$"#, q.text) { return PageAnswer(text: "It's \(e.title)" + (e.values[.price] != nil ? ", \(Self.value(e, .price))." : "."), entry: e) }
            guard let m, e.values[m] != nil else { return nil }
            let more = nth == nil && some.count > 1 && !q.limits.isEmpty && m == .price
            return PageAnswer(text: more ? "\(e.title) starts at \(Self.value(e, .price))." : Self.detail(e, m), entry: e)
        case .column(let key, let high):
            let k = key.split(separator: "\t").compactMap { Int($0) }, t = tables[k[0]], c = k[1]
            let cells = t.rows.compactMap { r in Self.number(r[c]).map { ($0, r) } }, rows = cells.map { ($0.0.x, $0.1) }
            guard Set(cells.map(\.0.unit)).count == 1 else { return nil }
            guard let best = high ? rows.max(by: { $0.0 < $1.0 }) : rows.min(by: { $0.0 < $1.0 }) else { return nil }
            let ties = rows.filter { $0.0 == best.0 }.map { Self.label($0.1) }
            if ties.count > 3 { return PageAnswer(text: "\(ties.count) share it, with \(best.1[c]).") }
            return PageAnswer(text: "\(ties.joined(separator: " and ")), with \(best.1[c]).")
        case .cell(let r, let c, let n):
            let t = tables[n]
            return PageAnswer(text: "\(Self.label(t.rows[r])): \(t.rows[r][c]) \(t.columns[c].lowercased()).")
        case .about:
            // A list of offers is told best by its size and prices.
            let paid = entries.compactMap { $0.values[.price] }
            guard isList, entries.count >= 4, paid.count * 2 >= entries.count, let low = entries.filter({ $0.values[.price] != nil }).min(by: { $0.values[.price]! < $1.values[.price]! }), let high = entries.filter({ $0.values[.price] != nil }).max(by: { $0.values[.price]! < $1.values[.price]! }) else { return nil }
            let name = Listing.plain(title.replacingOccurrences(of: #" [|–-] .*$|^[\w.]+ ?: "#, with: "", options: .regularExpression))
            return PageAnswer(text: "\(name): \(entries.count) \(entries.contains(where: \.isFlight) ? "flights" : "options") shown, from \(Self.value(low, .price)) to \(Self.value(high, .price)).")
        case .free: return section(q.text).map { PageAnswer(text: $0) }
        }
    }
    /// The one thing the question is about, for the language model to read.
    public func entry(for q: PageQuestion, _ before: PageTalk?) -> Entry? {
        guard case .detail(_, let nth) = q.kind else { return nil }
        guard let n = nth else { return before?.entry }
        let i = n < 0 ? entries.count + n : n - 1
        return entries.indices.contains(i) ? entries[i] : nil
    }
    /// "8,849[1]", "$1.2bn", "−12".
    static func number(_ cell: String) -> (x: Double, unit: String)? {
        let s = cell.latinDigits.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression).replacingOccurrences(of: "[−–]", with: "-", options: .regularExpression)
        guard !VoiceCommand.matches(#"\d:\d|\d-\d"#, s), let g = VoiceCommand.groups("(-)? ?(\(Listing.money))? ?(-)? ?(\\d[\\d,.]*\\d|\\d) ?(thousand|million|billion|trillion|lakh|crore|mn|bn|tn|k|m|b)?\\b ?(%)?", s), let x = Listing.value(g[3]) else { return nil }
        // A lone "m" is metres unless there is money before it.
        let big = g[4].lowercased()
        let sizes: [String: Double] = ["thousand": 1e3, "million": 1e6, "billion": 1e9, "trillion": 1e12, "lakh": 1e5, "crore": 1e7, "mn": 1e6, "bn": 1e9, "tn": 1e12, "k": 1e3], money: [String: Double] = ["m": 1e6, "b": 1e9]
        let by: Double = sizes[big] ?? (g[1].isEmpty ? nil : money[big]) ?? 1
        return ((g[0] + g[2]).isEmpty ? x * by : -x * by, g[1] + g[5])
    }
    private static func label(_ row: [String]) -> String { row[0].replacingOccurrences(of: #"^\d+\.? "#, with: "", options: .regularExpression) }

    /// More than what is loaded now, so "the cheapest" is only the cheapest shown.
    var hasMore: Bool {
        items.contains { VoiceCommand.matches(#"^(show|view|load|see) (\d+ )?more( flights| results| hotels| options)?$|^\d+ more flights|^load more"#, $0.label) }
            || total.flatMap { VoiceCommand.groups(#"(\d[\d,]*) "#, $0)?.first.flatMap(Listing.value) }.map { $0 > Double(entries.count) * 1.2 } == true
    }
    /// "Over 30,000 results", if the page says so near its list.
    var total: String? {
        for p in pieces.prefix(80) where p.count < 160 { if let g = VoiceCommand.groups(#"((?:over |about )?\d[\d,]* (?:results?|properties|hotels|flights|products|items|stays|homes|jobs|videos)(?: found)?)\b"#, p), !VoiceCommand.matches("^[01] ", g[0]) { return g[0] } }
        return nil
    }

    // MARK: words

    static func wording(_ limits: [PageQuestion.Limit]) -> String {
        var before = "", after = ""
        for l in limits {
            switch l {
            case .stops(let n): before += n == 0 ? " nonstop" : " one stop"
            case .word(let w): after += " with \(w.capitalized)"
            case .without(let w): after += " without \(w.capitalized)"
            case .below(.price, let x): after += " under \(Int(sane: x).formatted(.number.locale(Locale(identifier: "en_US"))))"
            case .above(.price, let x): after += " over \(Int(sane: x).formatted(.number.locale(Locale(identifier: "en_US"))))"
            case .above(.rating, let x): after += " rated over \(x.formatted())"
            case .below, .above: if !after.contains("at that time") { after += " at that time" }
            }
        }
        return before + " ones" + after
    }

    public static func value(_ e: Entry, _ m: Measure) -> String {
        let shown = e.shown[m] ?? ""
        switch m {
        case .price:
            guard let x = e.values[.price], let u = Aloud.unit(shown) else { return shown }
            return (x < 100 && x != x.rounded() ? String(format: "%.2f", x) : Int(sane: x.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))) + " " + (x == 1 ? u.one : u.many)
        case .duration:
            let t = Int(sane: e.values[.duration] ?? 0), h = t / 60, r = t % 60
            return [h > 0 ? "\(h) hour\(h == 1 ? "" : "s")" : "", r > 0 ? "\(r) minute\(r == 1 ? "" : "s")" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        case .rating: return "\(shown) out of \((e.values[.rating] ?? 0) > 5 ? 10 : 5)"
        case .distance: return shown + " away"
        case .reviews, .views, .points, .comments: return "\(shown) \(m.rawValue)"
        default: return shown
        }
    }

    private static func sentence(_ e: Entry, _ m: Measure, high: Bool, rank: Int, limits: [PageQuestion.Limit], same: Int, lower: Bool) -> String {
        let nth = rank > 1 ? ["", "", "second ", "third ", "fourth "][min(rank, 4)] : ""
        let word: String = switch m {
        case .price: high ? "most expensive" : "cheapest"
        case .duration: high ? "longest" : e.isFlight ? "fastest" : "shortest"
        case .departure, .arrival: high ? "latest" : "earliest"
        case .rating: high ? "best rated" : "lowest rated"
        case .reviews: "most reviewed"
        case .views: "most watched"
        case .points: "one with the most points"
        case .comments: "most discussed"
        case .age: high ? "oldest" : "newest"
        case .distance: high ? "farthest" : "closest"
        case .stops: "one with the fewest stops"
        }
        let direct = limits.contains(.stops(0)) ? " nonstop" : ""
        var parts: [String] = []
        if m == .departure { parts = ["leaves at \(e.shown[.departure] ?? "")"] } else if m == .arrival { parts = ["lands at \(e.shown[.arrival] ?? "")"] }
        let start = "\(lower ? "the" : "The") \(nth)\(word)\(direct)"
        if !parts.isEmpty {
            return "\(start) \(parts[0]): \(e.title)" + (e.values[.price] != nil ? ", \(value(e, .price))" : "") + "."
        }
        var s = "\(start) is \(e.title)" + (m == .price ? " at " : m == .stops ? ", " : ", ") + value(e, m)
        // One or two things you would ask next.
        if e.isFlight {
            if direct.isEmpty, m != .stops, let t = e.shown[.stops] { s += ", \(t)" }
            s += ", leaving at \(e.shown[.departure] ?? "")"
            if m != .price, e.values[.price] != nil { s += ", for \(value(e, .price))" }
        } else if m != .price, e.values[.price] != nil { s += ", at \(value(e, .price))" }
        else if m == .price, e.values[.rating] != nil { s += ", rated \(e.shown[.rating] ?? "")" }
        return s + "." + (same == 0 ? "" : same == 1 ? " One more is the same." : " \(same) more are the same.")
    }

    private static func detail(_ e: Entry, _ m: Measure) -> String {
        switch m {
        case .price: return "\(e.title) is \(value(e, m))."
        case .duration: return "\(value(e, m).capitalizedFirst)."
        case .departure: return "It leaves at \(value(e, m))" + (e.shown[.arrival].map { " and lands at \($0)" } ?? "") + "."
        case .arrival: return "It lands at \(value(e, m))" + ((e.values[.arrival] ?? 0) >= 1440 ? " the next day." : ".")
        case .stops: return (e.values[.stops] == 0 ? "It's nonstop" : "It has \(value(e, m))") + "."
        case .rating: return "\(e.title) is rated \(value(e, m))" + (e.shown[.reviews].map { ", from \($0) reviews" } ?? "") + "."
        case .age: return "\(value(e, m).capitalizedFirst)."
        case .distance: return "It's \(value(e, m))."
        case .reviews, .views, .points, .comments: return "\(e.title) has \(value(e, m))."
        }
    }
}

extension PageView {
    /// Whether these words really stand there, whatever the spacing and commas.
    static func quoted(_ quote: String, in text: String) -> Bool {
        let q = Picker.words(quote).joined(separator: " ")
        let t = " " + Picker.words(text).joined(separator: " ") + " "
        // A long list may be copied with a slip further on; the answer itself is checked word by word.
        return !q.isEmpty && (t.contains(" \(q) ") || Picker.words(quote).count > 6 && t.contains(" " + Picker.words(quote).prefix(5).joined(separator: " ") + " "))
    }
    /// Every number in the answer, and every name, must stand on the page. Otherwise the model made it up.
    static func backed(_ answer: String, by text: String, names: Bool = true) -> Bool {
        guard answer.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        func numbers(_ s: String) -> [String] {
            let r = try! NSRegularExpression(pattern: #"\d[\d,]*(?:\.\d+)?"#)
            return r.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { s[$0].replacingOccurrences(of: ",", with: "") } }
        }
        let have = Set(numbers(text))
        guard numbers(answer).allSatisfy({ n in have.contains(n) || have.contains { Double($0) != nil && Double($0) == Double(n) } }) else { return false }
        guard names else { return true }
        let words = Set(Picker.words(text).map(stem))
        let own = Picker.words(answer).filter { !Picker.small.contains($0) && !empty.contains($0) && $0 != "yes" && $0 != "no" && !$0.contains(where: \.isNumber) }
        guard own.filter({ words.contains(stem($0)) }).count * 4 >= own.count * 3 else { return false }
        // The first word of a sentence is written large anyway.
        let named = answer.split(whereSeparator: { ".!?".contains($0) }).flatMap { $0.split(separator: " ").dropFirst().filter { $0.first?.isUppercase == true && $0.count > 2 } }
        return named.allSatisfy { n in Picker.words(String(n)).allSatisfy { words.contains(stem($0)) } }
    }
}
