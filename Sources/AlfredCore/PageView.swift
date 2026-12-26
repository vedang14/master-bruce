import Foundation

/// A page as you would look over it: its list, its tables, and its text in pieces that belong together.
public struct PageView: Sendable {
    public let title: String, items: [PageItem], entries: [Entry], tables: [Table], pieces: [String]
    private let known: Set<String>                // every word on it

    public init(title: String, items: [PageItem], tree: PageNode) {
        self.title = title
        self.items = items
        entries = Listing.entries(tree, items)
        tables = Listing.tables(tree)
        pieces = Self.pieces(tree)
        known = Set((pieces + [title]).flatMap(Picker.words).map(Self.stem))
    }

    public func has(_ word: String) -> Bool { known.contains(Self.stem(word)) || Self.alike[word]?.contains { known.contains(Self.stem($0)) } == true }

    /// A pop-up hides everything else.
    public var covered: Bool { items.count < 16 && entries.isEmpty && items.contains(where: Form.closes) }

    /// How much of the page is its list. An article that mentions a few prices is no list of offers.
    var isList: Bool { entries.reduce(0) { $0 + $1.text.count } * 4 > pieces.reduce(0) { $0 + $1.count } }

    static func speaks(_ text: String, of word: String) -> Bool {
        let have = Set(Picker.words(text).map(stem))
        return have.contains(stem(word)) || (alike[word] ?? []).contains { have.contains(stem($0)) }
    }
    static func stem(_ w: String) -> String {
        for e in ["ies", "ing", "ed", "es", "s", "e"] where w.count > e.count + 3 && w.hasSuffix(e) { return String(w.dropLast(e.count)) + (e == "ies" ? "y" : "") }
        return w
    }
    /// What people say, and what pages write.
    static let alike: [String: [String]] = [
        "cost": ["price", "total", "fee"], "costs": ["price", "total"], "price": ["cost", "total"], "much": ["price", "cost", "total"], "tall": ["height", "ft", "metres"], "high": ["height"], "old": ["born", "age", "founded", "built"],
        "wifi": ["wi", "internet"], "internet": ["wifi", "wi"], "parking": ["park"], "breakfast": ["meal"], "luggage": ["baggage", "bag", "bags"], "bags": ["baggage", "luggage"], "baggage": ["luggage", "bag", "bags"], "bag": ["baggage", "luggage"],
        "refund": ["refundable", "cancellation", "return", "returns"], "refundable": ["cancellation", "refund"], "cancel": ["cancellation"], "delivery": ["shipping", "arrives", "delivered"], "shipping": ["delivery"], "deliver": ["delivery", "shipping"], "arrive": ["delivery", "arrives", "arrival"],
        "phone": ["contact", "call", "tel"], "contact": ["email", "phone"], "address": ["location", "street", "road"], "where": ["location", "address"], "wrote": ["by", "author"], "written": ["by", "author"], "author": ["by"], "founder": ["founded"], "founded": ["established", "founder"],
        "open": ["hours", "opening"], "close": ["hours", "closing"], "closes": ["hours", "closing"], "opens": ["hours", "opening"], "die": ["died", "death"], "big": ["size", "area"], "weigh": ["weight"], "heavy": ["weight"], "long": ["length", "duration", "minutes", "hours"], "own": ["owner"], "owns": ["owner"], "owner": ["owned"], "serve": ["serves"], "vegetarian": ["vegan"], "freeze": ["freezable", "freezer"], "tallest": ["height"], "work": ["employer"], "died": ["death"], "built": ["construction", "completed", "opened"], "build": ["construction", "completed"], "designed": ["architect"], "warranty": ["guarantee"], "pool": ["swimming"], "gym": ["fitness"], "job": ["role", "position"], "salary": ["pay", "compensation"], "deadline": ["due"], "colour": ["color", "colors"], "color": ["colour"], "colors": ["colour", "color"], "colours": ["color"]]

    /// Paragraphs, rows and short sections, each with the heading it stands under.
    static func pieces(_ tree: PageNode) -> [String] {
        var out: [String] = [], heading = ""
        func measure(_ n: PageNode) -> Int { max(n.text.count, n.children.reduce(0) { $0 + measure($1) + 1 }) }
        func words(_ n: PageNode) -> String {
            var t: [String] = [], last = ""
            func walk(_ n: PageNode) {
                let s = n.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                if !s.isEmpty, !last.contains(s) || s.count < 3 && last.count < 8 { t.append(s); last = s }
                n.children.forEach(walk)
            }
            walk(n)
            return t.joined(separator: " ")
        }
        func isHeading(_ n: PageNode) -> Bool { n.heading && measure(n) < 160 }
        func add(_ s: String) {
            // Without footnote numbers and picture addresses.
            let s = s.replacingOccurrences(of: #"\[ ?\w{1,3} ?\]|\S{200,}|(?<!\S)\S{0,199}?(\.(jpe?g|png|svg|webp)|utm_)\S*|Jump up \^"#, with: "", options: .regularExpression).replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            guard s.contains(where: { $0.isLetter || $0.isNumber }), s.count > 1 else { return }
            out.append(heading.isEmpty || s.hasPrefix(heading) ? s : heading + ": " + s)
        }
        func visit(_ n: PageNode) {
            if isHeading(n) { heading = String(words(n).prefix(80)); return add(heading) }
            if measure(n) < 420, !n.children.contains(where: \.heading) || measure(n) < 160 { return add(words(n)) }
            if n.children.isEmpty { return n.text.count > 420 ? split(n.text).forEach(add) : add(n.text) }
            // Short neighbours, such as the bits of a paragraph with links in it, are read as one.
            var run = ""
            func flush() { if !run.isEmpty { split(run).forEach(add); run = "" } }
            for c in n.children {
                if !isHeading(c), measure(c) < 420, c.children.count < 4, !c.children.contains(where: \.heading) { run += (run.isEmpty ? "" : " ") + words(c); if run.count > 1200 { flush() } } else { flush(); visit(c) }
            }
            flush()
        }
        visit(tree)
        var seen: Set<String> = []
        return out.filter { seen.insert($0).inserted }
    }

    private static func split(_ s: String) -> [String] {
        guard s.count > 450 else { return [s] }
        var out: [String] = [], now = ""
        s.enumerateSubstrings(in: s.startIndex..., options: .bySentences) { t, _, _, _ in
            guard let t else { return }
            if now.count + t.count > 420, !now.isEmpty { out.append(now); now = "" }
            now += t
        }
        return out + (now.isEmpty ? [] : [now])
    }

    // MARK: finding what a question is about

    static let empty: Set = ["what", "whats", "which", "who", "whos", "when", "where", "why", "how", "does", "do", "did", "is", "are", "was", "were", "tell", "about", "there", "any", "here", "page", "site", "these", "those", "them", "they", "can", "could", "you", "say", "says", "said", "many", "much", "have", "has", "had", "i", "if", "be", "at", "from", "or", "not", "get", "know", "want", "please", "find", "out", "its", "current", "currently", "article", "text", "mention", "mentions", "mentioned", "according", "will", "would", "should", "their", "his", "her", "him", "he", "she", "so", "just", "screen", "give", "show", "explain", "read", "check", "us", "we"]
    static func about(_ question: String) -> [String] { Picker.words(question).filter { !Picker.small.contains($0) && !empty.contains($0) } }

    /// The parts of the page most likely to hold the answer, in the order they stand on it.
    public func passages(for question: String, limit: Int = 4200) -> [String] {
        var asked: [String: Double] = [:]
        for w in Picker.words(question) {
            if !Picker.small.contains(w), !Self.empty.contains(w) { asked[Self.stem(w)] = 1 }
            for a in Self.alike[w] ?? [] where asked[Self.stem(a)] == nil { asked[Self.stem(a)] = 0.9 }
        }
        let rows = tables.flatMap { t in t.rows.map { r in zip(t.columns, r).map { "\($0): \($1)" }.joined(separator: ", ") } }
        let listed = entries.map { String($0.text.prefix(500)) }
        let all = pieces + rows + listed
        let bags = all.map { Set(Picker.words($0).map(Self.stem)) }
        var rare: [String: Double] = [:]
        for w in asked.keys { let n = bags.lazy.filter { $0.contains(w) }.count; rare[w] = n == 0 ? 0 : log(1 + Double(all.count) / Double(n)) }
        // "When", "how many", "who": a piece with a year, a number or a name is likelier.
        let number = VoiceCommand.matches(#"\b(how (many|much|tall|old|long|big|high|far|heavy)|when|what (time|year|date)|price|cost)\b"#, question)
        let scored = all.indices.map { i -> (Int, Double) in
            var s = asked.reduce(0.0) { $0 + (bags[i].contains($1.key) ? $1.value * (rare[$1.key] ?? 0) : 0) }
            if s > 0 { s += number && all[i].contains(where: \.isNumber) ? 0.8 : 0; s -= all[i].count < 25 ? 0.7 : 0; s += 0.5 * (1 - Double(i) / Double(all.count)) }
            return (i, s)
        }
        // What follows a heading you name belongs to it.
        var near = [Double](repeating: 0, count: all.count)
        for i in pieces.indices where all[i].count < 40 && !asked.isEmpty && bags[i].count <= 3 && !bags[i].isDisjoint(with: asked.filter { $0.value == 1 }.keys) { for k in 1...8 where i + k < pieces.count { near[i + k] = max(near[i + k], 3 - Double(k) * 0.2) } }
        let ranked = scored.map { ($0.0, $0.1 + near[$0.0]) }.filter { $0.1 > 0 }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }
        var used = 0, take: Set<Int> = []
        for (i, _) in ranked.prefix(24) where used + all[i].count < limit { take.insert(i); used += all[i].count }
        // What the page starts with says what "it" is.
        var out = take.sorted().map { all[$0] }
        if let first = pieces.first(where: { $0.count > 90 && $0.contains(".") }), !out.contains(first) { out.insert(String(first.prefix(400)), at: 0) }
        return out
    }

    /// "What are the ingredients?": what stands under that heading, as it is written.
    func section(_ question: String) -> String? {
        guard let g = VoiceCommand.groups(#"^\W*(?:\w+ )?(?:what are|what's in|list|read(?: me)?|tell me) (?:the|its|all the) ([\w' -]+?)(?: here| on this page| for this| please)?\W*$"#, question) else { return nil }
        let want = Set(Picker.words(g[0]).map(Self.stem))
        guard let start = pieces.first(where: { p in p.contains(": ") && Set(Picker.words(String(p.prefix(while: { $0 != ":" }))).map(Self.stem)) == want })?.prefix(while: { $0 != ":" }) else { return nil }
        let under = pieces.filter { $0.hasPrefix(start + ": ") }.map { String($0.dropFirst(start.count + 2)) }
        guard under.count >= 3 else { return nil }
        var out = "", n = 0
        for u in under { guard out.count + u.count < 190 else { break }; out += (n == 0 ? "" : ", ") + u; n += 1 }
        return n == 0 ? nil : out + (n < under.count ? ", and \(under.count - n) more." : ".")
    }

    /// The running text, for a summary: sentences, not menus.
    public func opening(limit: Int = 5000) -> String {
        let prose = pieces.filter { $0.count > 70 && $0.contains(where: { ".!?".contains($0) }) }
        let from = prose.count >= 2 ? prose : pieces.filter { $0.count > 20 }
        var out = ""
        for p in from { guard out.count + p.count < limit else { break }; out += p + "\n" }
        return out
    }
}
