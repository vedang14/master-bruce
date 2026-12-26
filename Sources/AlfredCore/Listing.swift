import Foundation

/// What things in a list can be compared by.
public enum Measure: String, CaseIterable, Sendable {
    case price, duration, departure, arrival, stops, rating, reviews, views, points, comments, age, distance
}

/// One flight, hotel, product, video or story in a list on the page.
public struct Entry: Sendable, Equatable {
    public let title: String, text: String
    public let item: Int?                     // what to press to open it
    public let values: [Measure: Double]      // minutes for times and lengths
    public let shown: [Measure: String]       // as the page writes it
    public var isFlight: Bool { values[.departure] != nil && values[.arrival] != nil && (values[.duration] != nil || values[.stops] != nil) }
}

/// Rows and columns: league tables, comparisons, reports.
public struct Table: Sendable, Equatable { public let columns: [String], rows: [[String]] }

/// Finds the main list on a page: neighbours that are built alike and each have a price, a rating, a length and so on.
public struct Listing {
    private struct Part { var measures: Set<Measure> = [], presses = false, size = 0 }
    private typealias Group = [[PageNode]]

    public static func entries(_ tree: PageNode, _ items: [PageItem]) -> [Entry] {
        var groups: [(main: Measure, size: Int, all: Group)] = []
        _ = visit(tree, &groups)
        guard let best = groups.max(by: { score($0) < score($1) }) else { return [] }
        // Footnotes with a year or a sum in them are no list: real ones say the same few things each time.
        let sample = best.all.compactMap { entry($0, items) }
        guard sample.count >= 2, sample.count >= 3 || best.main == .price, sample.filter({ $0.values.count >= 2 }).count * 2 >= sample.count || best.main == .price && best.size / best.all.count > 60 && sample.filter({ $0.title.count > 6 }).count * 3 >= sample.count * 2
            // One product in two sizes, with little said about each.
            || best.main == .price && sample.count <= 6 && sample.allSatisfy({ e in e.item.map { VoiceCommand.matches("^(select|choose|add)\\b", items[$0].label) } ?? false }) else { return [] }
        // "Best flights" and "Other flights" are one list to you.
        let each = best.size / best.all.count
        // Hotels advertised below the flights are another list.
        let usual = Measure.allCases.filter { m in sample.filter { $0.values[m] != nil }.count * 10 >= sample.count * 6 }
        var seen: Set<String> = []
        return groups.filter { $0.main == best.main && ($0.size / $0.all.count) * 5 > each * 2 && ($0.size / $0.all.count) * 2 < each * 5 }.flatMap(\.all).compactMap { entry($0, items) }
            .filter { e in let n = usual.filter { e.values[$0] != nil }.count; return n * 2 > usual.count || best.main == .price && e.values[.price] == nil && e.values[.rating] != nil && n * 2 >= usual.count }
            .filter { seen.insert($0.title + ($0.shown[.price] ?? "") + ($0.shown[.departure] ?? "") + ($0.shown[.arrival] ?? "")).inserted }
    }

    private static func score(_ g: (main: Measure, size: Int, all: Group)) -> Int { min(g.size / g.all.count, 300) * min(g.all.count, 40) }
    /// The one that every entry of a kind has.
    private static func main(_ m: Set<Measure>) -> Measure? { [.price, .rating, .points, .views, .duration, .departure, .age].first(where: m.contains) }

    private static func visit(_ n: PageNode, _ groups: inout [(main: Measure, size: Int, all: Group)]) -> Part {
        var own = Part(measures: n.text.count < 1500 ? hints(n.text) : [], presses: n.item != nil, size: n.text.count)
        var parts: [Part] = [], likely: [Int] = [], inner = 0
        for (i, c) in n.children.enumerated() {
            let from = groups.count, p = visit(c, &groups)
            parts.append(p)
            own.measures.formUnion(p.measures); own.presses = own.presses || p.presses; inner += p.size
            guard let m = main(p.measures), p.presses || p.size < 160, p.size > 14, p.size < 4000 else { continue }
            // A box around a list is not an entry itself.
            if groups[from...].contains(where: { $0.main == m && $0.size * 2 > p.size }) { continue }
            likely.append(i)
        }
        own.size = max(own.size, inner)
        // Safari leaves out the boxes: a title, then what belongs to it, then the next title, all side by side.
        let titles = n.children.indices.filter { n.children[$0].heading && parts[$0].presses && parts[$0].size < 600 }
        if titles.count >= 3 {
            let runs = titles.enumerated().map { k, i in i..<min(i + 16, k + 1 < titles.count ? titles[k + 1] : n.children.count) }
            let all = runs.map { r in (measures: r.reduce(into: Set<Measure>()) { $0.formUnion(parts[$1].measures) }, size: r.reduce(0) { $0 + parts[$1].size }, nodes: r.map { n.children[$0] }) }
            let most = Dictionary(grouping: all.compactMap { main($0.measures) }, by: { $0 }).max { $0.value.count < $1.value.count }
            if let most, most.value.count >= 3, most.value.count * 5 >= titles.count {
                let some = all.filter { main($0.measures) == most.key }
                groups.append((most.key, some.reduce(0) { $0 + $1.size }, some.map(\.nodes)))
            }
        }
        for m in Set(likely.compactMap { main(parts[$0].measures) }) {
            var alike = likely.filter { main(parts[$0].measures) == m }
            // A few without a price, between others that have one, are sold out: they belong to the list, and the answer says so.
            if m == .price, alike.count >= 3 { let some = likely.filter { !alike.contains($0) && parts[$0].presses && parts[$0].measures.isSubset(of: [.rating, .reviews]) && parts[$0].size * 3 > parts[alike[0]].size }; if some.count * 2 < alike.count { alike = (alike + some).sorted() } }
            guard alike.count >= 2 else { continue }
            // Some sites put the title in a row of its own, above the row with the numbers.
            let above = alike.filter { $0 > 0 && !alike.contains($0 - 1) && parts[$0 - 1].presses && parts[$0].size < 160 }
            let paired = above.count * 10 >= alike.count * 7
            let all = alike.filter { paired && $0 > 0 && !alike.contains($0 - 1) || parts[$0].presses }.map { i in paired && i > 0 && !alike.contains(i - 1) ? [n.children[i - 1], n.children[i]] : [n.children[i]] }
            guard all.count >= 2 else { continue }
            let size = alike.reduce(0) { $0 + parts[$1].size + (paired && $1 > 0 ? parts[$1 - 1].size : 0) }
            // Entries take the place of whatever smaller lists were inside them.
            groups.append((m, size, all))
        }
        return own
    }

    /// A quick look at one piece of text; the numbers themselves are read later, and only for the list chosen.
    private static func hints(_ s: String) -> Set<Measure> {
        guard s.contains(where: \.isNumber) else { return [] }
        return Set(read(s).values.keys)
    }

    // MARK: one entry

    private static func entry(_ parts: [PageNode], _ items: [PageItem]) -> Entry? {
        var lines: [String] = [], headings: [String] = [], presses: [Int] = []
        func walk(_ n: PageNode) {
            if let i = n.item { presses.append(i) }
            let t = n.text.replacingOccurrences(of: #"<[^>]{1,20}>|\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !lines.contains(where: { $0.contains(t) }) { lines.append(t); if n.heading { headings.append(t) } }
            n.children.forEach(walk)
        }
        parts.forEach(walk)
        let text = lines.joined(separator: " · ")
        let (values, shown) = read(text)
        guard !values.isEmpty else { return nil }
        let flight = values[.departure] != nil && values[.arrival] != nil && (values[.duration] != nil || values[.stops] != nil)
        let known = presses.filter(items.indices.contains)
        func press(_ p: String) -> Int? { known.first { VoiceCommand.matches(p, items[$0].label) && !Picker.risky(items[$0].label) } }
        // "Select flight" is how flights are opened; others by their title.
        let item = press(#"\bselect (this )?(flight|option|train|room)\b"#) ?? known.first { items[$0].heading && !Picker.risky(items[$0].label) } ?? press(#"^(select|view details)$"#)
            ?? known.filter { items[$0].kind == .link && !Picker.risky(items[$0].label) }.max { items[$0].label.count < items[$1].label.count } ?? known.first { !Picker.risky(items[$0].label) }
        var title = ""
        if flight { title = airline(text) ?? lines.first { $0.count < 40 && !$0.contains(where: \.isNumber) } ?? "" }
        else {
            title = item.flatMap { (items[$0].kind == .link || items[$0].heading) && items[$0].label.count > 3 ? items[$0].title : nil } ?? headings.first { $0.contains(where: \.isLetter) && !VoiceCommand.matches("^(action menu|more( actions| options)?|options|menu|save|share)$", $0) } ?? known.first { items[$0].kind == .link && items[$0].label.count > 3 }.map { items[$0].title } ?? lines.first { $0.count > 3 && $0.contains(where: \.isLetter) } ?? ""
        }
        title = plain(title)
        return title.isEmpty || title.hasPrefix("[") ? nil : Entry(title: title, text: text, item: item, values: values, shown: shown)
    }

    static func airline(_ s: String) -> String? {
        if let g = VoiceCommand.groups(#"flight with ([^.,]+?)(?: operated|[.,]| and |$)"#, s) { return g[0] }
        if let g = VoiceCommand.groups(#"(?:^|· )([A-Z][A-Za-z ]{2,28}?),? \(?[A-Z0-9]{2}[- ]?\d{2,4}\b"#, s) { return g[0] }
        return VoiceCommand.groups(#"\b(Emirates|Etihad|Qatar Airways|IndiGo|Air India Express|Air India|SpiceJet|Akasa Air|Vistara|Oman Air|Gulf Air|Saudia|flydubai|Air Arabia|Lufthansa|British Airways|Virgin Atlantic|Turkish Airlines|Singapore Airlines|KLM|Air France|Delta|United|American|Ryanair|easyJet|Wizz Air|Jet2|Swiss|Cathay Pacific|Kuwait Airways)\b"#, s)?.first
    }

    /// Only the name: no advert mark, no length, no list of features after it.
    static func plain(_ s: String) -> String {
        var t = PageItem(.link, s).title
        for p in [#"^sponsored( ad)?\s*[-:·]?\s*"#, #",? opens in (a )?new (window|tab)\.?$"#, #"^(photo|image|picture) of "#, #",? property$"#] { t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive]) }
        if t.count > 48, let cut = t.range(of: #" [-–|•·] |, | \(|: | with "#, options: .regularExpression, range: t.index(t.startIndex, offsetBy: 10)..<t.endIndex) { t = String(t[..<cut.lowerBound]) }
        t = t.replacingOccurrences(of: #"(?<=\w{3}) (Footnote\b|Buy from|From \W?\d).*$"#, with: "", options: .regularExpression)
        if t.count > 80 {
            var w = t.split(separator: " ").prefix(12).map(String.init)
            while w.count > 4, Picker.small.contains(w.last!.lowercased()) || ["at", "from", "as", "or"].contains(w.last!.lowercased()) { w.removeLast() }
            t = w.joined(separator: " ")
        }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " .,-·|\""))
    }

    // MARK: numbers

    static let money = #"US\$|A\$|C\$|S\$|₹|\$|€|£|¥|Rs\.?|INR|AED|USD|EUR|GBP|SAR|QAR|OMR|KWD|BHD|SGD|AUD|CAD|CHF|JPY|Dhs?\.?"#
    private static let gap = "[\u{A0}\u{2009}\u{202F}'’]"
    private static let number = "\\d{1,3}(?:\(gap)\\d{3})+(?:[.,]\\d{1,2})?|\\d[\\d,.]*\\d|\\d"
    private static let spaced = "\\d{1,3}(?: \\d{3})+(?:,\\d{1,2})?"   // "1 299,00 €"
    private static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: .caseInsensitive) }
    private static let prices = regex("(?:(?<![A-Za-z])(\(money)) ?(\(number))((?:k|m|b)\\b| ?(?:lakhs?|lacs?|crores?|cr)\\b)?)|(?:(\(spaced)|\(number)) ?(Indian rupees|rupees|US dollars|dollars|euros|British pounds|pounds|UAE dirhams|United Arab Emirates dirhams|dirhams|riyals|Saudi riyals|Qatari riyals|AED|INR|USD|EUR|GBP|€|£)(?![A-Za-z]))")
    private static let notThePrice = regex(#"((original|regular|old|usual|normal) price|(original|regular|old|usual|normal) price[ :]*·|shipping|delivery|postage|list( price)?|was|before|typical( price)?|rrp|m\.?r\.?p\.?|save|saving|flat|get|up ?to|lock this price|extra|price@|worth|\+|over|under|above|below|plus|deposit|fee|fees)[ :.@]*$"#)
    private static let notAfter = regex(#"^[ ·]*(off\b|cash|tax|discount|coupon|credit|/ ?(ounce|oz|count|100|kg|g|ml|l|fl|unit|month|mo)\b|per (month|ounce|count|kg|100|unit)|a month|or (less|more)|(bn|billion|million|trillion)\b|\(\s*(\$|₹|INR|USD|AED))"#)
    private static let lengths = regex(#"(?<![\d:.])(\d{1,3}) ?(?:h|hrs?|hours?)\b(?:,? ?(?:and )?(\d{1,2}) ?(?:m|mins?|minutes?)\b)?|(?<![\d:.])(\d{1,3}) ?(?:mins?|minutes?)\b"#)
    private static let times = regex(#"(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?!\d|:\d)(?: ?([ap])\.?m\b)?"#)
    private static let ratings = regex(#"\bscored (\d{1,2}(?:\.\d)?)|\b(\d(?:\.\d+)?) out of (?:5|10)\b|\b(\d\.\d) ?(?:/ ?(?:5|10)|stars?|★)|\brated (\d(?:\.\d)?)"#)
    private static let ages = regex(#"\b(\d+|an?|one) ?(seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|wks?|months?|mos?|years?|yrs?) ago\b"#)
    private static let away = regex(#"\b(\d[\d.,]*) ?(km|m|metres?|meters?|miles?|mi) (?:from|away)\b"#)
    private static let counted: [(Measure, NSRegularExpression)] = [
        (.reviews, regex(#"\b(\d[\d.,]*[kmb]?)\+? (?:verified |guest |customer |global )?(?:reviews?|ratings?)\b"#)), (.views, regex(#"\b(\d[\d.,]*(?:[kmb]| ?lakh| ?crore)?) views\b|\b(\d[\d.,]*(?:[kmb]| ?lakh| ?crore)?)\b(?=(?: ?[•·])+ ?\d+ \w+ ago)"#)),
        (.points, regex(#"\b(\d[\d.,]*[kmb]?) (?:points?|upvotes?|votes|likes)\b"#)), (.comments, regex(#"\b(\d[\d.,]*[kmb]?) (?:comments?|replies|answers)\b"#))]
    private static let stop = regex(#"\bnon[- ]?stop\b|\bdirect\b|\b(\d) ?\+? ?stops?\b"#)

    /// "36,288", "1.299,00", "7.3m".
    static func value(_ s: String) -> Double? {
        var t = s.latinDigits.lowercased().replacingOccurrences(of: gap + "| (?=\\d{3}\\b)", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces), by = 1.0
        for (w, f) in [("lakhs", 1e5), ("lakh", 1e5), ("lacs", 1e5), ("lac", 1e5), ("crores", 1e7), ("crore", 1e7), ("cr", 1e7)] where by == 1 && t.hasSuffix(w) { by = f; t = String(t.dropLast(w.count)).trimmingCharacters(in: .whitespaces) }
        if let l = t.last, let f = ["k": 1e3, "m": 1e6, "b": 1e9][l] { by = f; t.removeLast() }
        if VoiceCommand.matches(#"^\d{1,3}(\.\d{3})+(,\d{1,2})?$"#, t), by == 1 { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        else if VoiceCommand.matches(#"^\d+,\d{2}$"#, t) { t = t.replacingOccurrences(of: ",", with: ".") }
        return Double(t.replacingOccurrences(of: ",", with: "")).map { $0 * by }.flatMap { $0 < 1e13 ? $0 : nil }
    }

    static func read(_ s: String) -> (values: [Measure: Double], shown: [Measure: String]) {
        var v: [Measure: Double] = [:], shown: [Measure: String] = [:]
        let s = s.latinDigits, n = s as NSString, all = NSRange(location: 0, length: n.length)
        func part(_ m: NSTextCheckingResult, _ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : n.substring(with: m.range(at: i)) }
        func set(_ m: Measure, _ x: Double, _ t: String) { if v[m] == nil { v[m] = x; shown[m] = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,·")) } }

        var priceEnd: Int?
        for m in prices.matches(in: s, range: all) {
            let start = max(0, m.range.location - 24), end = m.range.upperBound
            let before = n.substring(with: NSRange(location: start, length: m.range.location - start)), after = n.substring(with: NSRange(location: end, length: min(20, n.length - end)))
            func fits(_ r: NSRegularExpression, _ t: String) -> Bool { r.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil }
            let current = VoiceCommand.matches(#"(current|sale|deal|total) (price|cost)[ :]*$"#, before)
            guard current || !fits(notThePrice, before) && !fits(notAfter, after), !VoiceCommand.matches(#"^ (shipping|delivery|postage)\b"#, after), let x = (part(m, 2).map { $0 + (part(m, 3) ?? "") } ?? part(m, 4)).flatMap(value) else { continue }
            // "$80 $30", one of them crossed out, which nothing says: the lower one right after it is what it costs now.
            if let old = v[.price] {
                if old > x, x > old * 0.1, let end = priceEnd, VoiceCommand.matches(#"^[ ·]*$"#, n.substring(with: NSRange(location: end, length: m.range.location - end))) { v[.price] = x; shown[.price] = n.substring(with: m.range) }
                break
            }
            set(.price, x, n.substring(with: m.range)); priceEnd = m.range.upperBound
        }
        for m in ratings.matches(in: s, range: all).prefix(1) { let t = (1...4).compactMap { part(m, $0) }[0]; if let x = Double(t) { set(.rating, x, t) } }
        // A hotel's own stars come first in the text, but what guests say counts.
        if let g = VoiceCommand.groups(#"\bscored (\d{1,2}(?:\.\d)?)"#, s), let x = Double(g[0]) { v[.rating] = x; shown[.rating] = g[0] }
        for (k, r) in counted { if let m = r.firstMatch(in: s, range: all), let t = part(m, 1) ?? (m.numberOfRanges > 2 ? part(m, 2) : nil), let x = value(t) { set(k, x, t) } }
        for m in ages.matches(in: s, range: all).prefix(1) {
            let u = part(m, 2)!.lowercased(), c = Double(part(m, 1)!) ?? 1
            let by: Double = u.hasPrefix("s") ? 1.0 / 60 : u.hasPrefix("mo") ? 43200 : u.hasPrefix("m") ? 1 : u.hasPrefix("h") ? 60 : u.hasPrefix("d") ? 1440 : u.hasPrefix("w") ? 10080 : 525600
            set(.age, c * by, n.substring(with: m.range))
        }
        for m in away.matches(in: s, range: all).prefix(1) {
            let u = part(m, 2)!.lowercased(), x = value(part(m, 1)!) ?? 0
            set(.distance, x * (u.hasPrefix("mi") ? 1609 : u == "km" ? 1000 : 1), "\(part(m, 1)!) \(part(m, 2)!)")
        }
        // Clock times: when it leaves and when it arrives.
        let clock = times.matches(in: s, range: all).map { m -> (Double, String) in
            var h = Double(part(m, 1)!) ?? 0
            if let half = part(m, 3)?.lowercased() { h = h.truncatingRemainder(dividingBy: 12) + (half == "p" ? 12 : 0) }
            return (h * 60 + (Double(part(m, 2)!) ?? 0), n.substring(with: m.range))
        }
        // "12:09" or "1:00:40" beside views or an age is how long a video lasts.
        if clock.count < 2, v[.views] != nil || v[.age] != nil, let g = VoiceCommand.groups(#"(?<![\d:])(?:(\d{1,2}):)?([0-5]?\d):([0-5]\d)(?![\d:]| ?[ap]\.?m)"#, s), g.count == 3, let m = Double(g[1]), let sec = Double(g[2]) {
            set(.duration, (Double(g[0]) ?? 0) * 60 + m + sec / 60, (g[0].isEmpty ? "" : g[0] + ":") + g[1] + ":" + g[2])
        } else if let a = clock.first { set(.departure, a.0, a.1); if let b = clock.dropFirst().first(where: { $0.0 != a.0 }) { // "11:30 PM+1": the next day.
            let next = VoiceCommand.groups(NSRegularExpression.escapedPattern(for: b.1) + #" ?\+ ?([1-3])\b"#, s).flatMap { Double($0[0]) } ?? 0
            set(.arrival, b.0 + 1440 * max(next, b.0 < a.0 ? 1 : 0), b.1) } }
        if let m = stop.firstMatch(in: s, range: all) { let c = Double(part(m, 1) ?? "0") ?? 0; set(.stops, c, c == 0 ? "nonstop" : c == 1 ? "1 stop" : "\(Int(c)) stops") }
        let long = lengths.matches(in: s, range: all).filter { m in
            let end = m.range.upperBound, after = n.substring(with: NSRange(location: end, length: min(10, n.length - end)))
            return !VoiceCommand.matches(#"^ (ago|layover|stop|left|before|check)"#, after)
        }
        // "1d 4h", which would otherwise be four hours.
        if let g = VoiceCommand.groups(#"(?<![\d:.])(\d{1,2}) ?(?:d|days?)\b,? ?(?:and )?(\d{1,2}) ?(?:h|hrs?|hours?)\b(?:,? ?(?:and )?(\d{1,2}) ?(?:m|mins?|minutes?)\b)?(?! ago)"#, s), let d = Double(g[0]), let h = Double(g[1]) {
            set(.duration, d * 1440 + h * 60 + (Double(g[2]) ?? 0), "\(g[0]) d \(g[1]) h")
        }
        let total = n.range(of: "total duration", options: .caseInsensitive)
        if let m = long.first(where: { total.location != NSNotFound && $0.range.location >= total.location }) ?? long.first {
            let h = Double(part(m, 1) ?? "0") ?? 0, min = Double(part(m, 2) ?? part(m, 3) ?? "0") ?? 0
            set(.duration, h * 60 + min, n.substring(with: m.range))
        }
        return (v, shown)
    }

    // MARK: tables

    public static func tables(_ tree: PageNode) -> [Table] {
        var out: [Table] = []
        func words(_ n: PageNode) -> String {
            var t: [String] = []
            func walk(_ n: PageNode) { if !n.text.isEmpty, !t.contains(where: { $0.contains(n.text) }) { t.append(n.text) }; n.children.forEach(walk) }
            walk(n)
            return t.joined(separator: " ")
        }
        func visit(_ n: PageNode) {
            if n.children.count >= 3, let head = n.children.first, head.children.count >= 3 {
                let columns = head.children.map(words)
                let rows = n.children.dropFirst().filter { $0.children.count == columns.count }.map { $0.children.map(words) }
                if columns.allSatisfy({ !$0.isEmpty && $0.count < 60 && Double($0) == nil }), rows.count >= 2, rows.count * 10 >= (n.children.count - 1) * 6 { out.append(Table(columns: columns, rows: rows)); return }
            }
            n.children.forEach(visit)
        }
        visit(tree)
        return out
    }
}
