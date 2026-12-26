import Foundation

/// Turns numbers, prices, times and units into the words one would say. The voice stumbles over digits.
public enum Aloud {
    private static let spell: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .spellOut; f.locale = Locale(identifier: "en_US"); return f }()
    static func words(_ n: Int) -> String { (spell.string(from: NSNumber(value: n)) ?? "\(n)").replacingOccurrences(of: "-", with: " ") }

    /// "36,288" is "about thirty six thousand three hundred": nobody can keep more in mind by ear, and the screen shows it exactly.
    static func amount(_ x: Double) -> String {
        if x >= 10_000 { let r = (x / 100).rounded() * 100; return (r == x ? "" : "about ") + (r >= 1e6 ? decimal(String(format: "%.1f", r / 1e6)) + " million" : words(Int(r))) }
        return words(Int(sane: x))
    }
    static func decimal(_ s: String) -> String {
        let p = s.split(separator: ".")
        guard p.count == 2, let a = Int(p[0]) else { return Int(s.replacingOccurrences(of: ",", with: "")).map(words) ?? s }
        if p[1].allSatisfy({ $0 == "0" }) { return words(a) }
        return words(a) + " point " + p[1].compactMap { Int(String($0)).map(words) }.joined(separator: " ")
    }
    static func year(_ y: Int) -> String {
        if (2000...2009).contains(y) { return y == 2000 ? "two thousand" : "two thousand " + words(y - 2000) }
        let low = y % 100
        return words(y / 100) + " " + (low == 0 ? "hundred" : low < 10 ? "oh " + words(low) : words(low))
    }

    static let units: [(says: String, one: String, many: String, small: String)] = [
        ("₹|INR|Rs\\.?|Indian rupees|rupees", "rupee", "rupees", "paise"), ("US\\$|\\$|USD|US dollars|dollars", "dollar", "dollars", "cents"), ("€|EUR|euros", "euro", "euros", "cents"), ("£|GBP|British pounds|pounds", "pound", "pounds", "pence"),
        ("AED|Dhs?\\.?|UAE dirhams|United Arab Emirates dirhams|dirhams", "dirham", "dirhams", "fils"), ("SAR|Saudi riyals", "riyal", "riyals", "halalas"), ("QAR|Qatari riyals|riyals", "riyal", "riyals", "dirhams"), ("¥|JPY", "yen", "yen", ""),
        ("SGD|S\\$", "Singapore dollar", "Singapore dollars", "cents"), ("AUD|A\\$", "Australian dollar", "Australian dollars", "cents"), ("CAD|C\\$", "Canadian dollar", "Canadian dollars", "cents"), ("CHF", "franc", "francs", "")]
    static func unit(_ shown: String) -> (one: String, many: String, small: String)? {
        units.first { VoiceCommand.matches("(^|[\\d ])(\($0.says))($|[\\d ])", shown) }.map { ($0.one, $0.many, $0.small) }
    }
    static func money(_ x: Double, _ u: (one: String, many: String, small: String)) -> String {
        let cents = Int(((x - x.rounded(.down)) * 100).rounded())
        // Cents matter for a coffee, not for a flight.
        if x < 100, cents > 0, !u.small.isEmpty { return x < 1 ? "\(words(cents)) \(u.small)" : "\(words(Int(sane: x))) \(Int(sane: x) == 1 ? u.one : u.many) \(words(cents))" }
        return amount(x < 100 ? x : x.rounded()) + " " + (x == 1 ? u.one : u.many)
    }
    static func clock(_ h: Int, _ m: Int, _ half: String?) -> String {
        let hour = half != nil || h <= 12 ? (h == 0 ? 12 : h) : h - 12, part = half.map { $0.lowercased() == "a" ? " a m" : " p m" } ?? (h >= 13 ? " p m" : h == 0 ? " a m" : "")
        return words(hour) + (m == 0 ? (part.isEmpty ? " o'clock" : "") : m < 10 ? " oh " + words(m) : " " + words(m)) + part
    }

    private static func replace(_ p: String, _ s: String, _ f: ([String?]) -> String?) -> String {
        guard let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return s }
        var out = s
        for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            let g = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
            if let t = f(g), let range = Range(m.range, in: s), let to = Range(NSRange(range, in: s), in: out) { out.replaceSubrange(to, with: t) }
        }
        return out
    }

    /// "2004-01-12" is 12 January 2004.
    static func dates(_ s: String) -> String {
        replace(#"\b((?:1\d|20)\d\d)-(0\d|1[0-2])-([0-3]\d)\b"#, s) { g in Int(g[3]!).flatMap { d in d > 0 && d < 32 && Int(g[2]!)! > 0 ? "\(d) \(["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][Int(g[2]!)! - 1]) \(g[1]!)" : nil } }
    }

    public static func say(_ text: String) -> String {
        var s = text.latinDigits
        guard s.contains(where: \.isNumber) else { return s }
        s = dates(s)
        // "828 m (2,717 ft)": the same thing twice.
        s = s.replacingOccurrences(of: #"(\d ?(?:m|km|kg|cm|mm|ft|in|mi|lb|miles|°C|°F|metres|meters|feet)) ?\([\d.,]+ ?(?:m|km|kg|cm|mm|ft|in|mi|lb|miles|°C|°F|metres|meters|feet)\)"#, with: "$1", options: .regularExpression)
        s = replace("(?<![A-Za-z])(\(Listing.money)) ?(\\d[\\d,]*(?:\\.\\d+)?)( ?(?:k|m|bn|b|million|billion|trillion)\\b)?", s) { g in
            guard let u = unit(g[1]!), let x = Listing.value(g[2]!) else { return nil }
            if let big = g[3]?.trimmingCharacters(in: .whitespaces).lowercased() { return decimal(g[2]!) + " " + (["k": "thousand", "m": "million", "bn": "billion", "b": "billion"][big] ?? big) + " " + u.many }
            return money(x, u)
        }
        s = replace("\\b(\\d[\\d,]*(?:\\.\\d+)?) ?(Indian rupees|rupees|US dollars|dollars|euros|British pounds|pounds|UAE dirhams|dirhams|riyals|AED|INR|USD|EUR|GBP|SAR|QAR)\\b", s) { g in unit(g[2]!).flatMap { u in Listing.value(g[1]!).map { money($0, u) } } }
        s = replace(#"\b([01]?\d|2[0-3]):([0-5]\d)(?: ?([ap])(?:\.m\.(?= [a-z])|\.?m\b))?"#, s) { clock(Int($0[1]!)!, Int($0[2]!)!, $0[3]) }
        s = replace(#"\b(1[0-2]|[1-9]) ?([ap])(?:\.m\.(?= [a-z])|\.?m\b)"#, s) { clock(Int($0[1]!)!, 0, $0[2]) }
        s = replace(#"\b0?(\d+) ?(?:h|hrs?)\b\.?(?: ?(\d+) ?(?:m|mins?)\b\.?)?"#, s) { g in Int(g[1]!).map(words).map { "\($0) hour\(g[1] == "1" ? "" : "s")" + (g[2].flatMap { Int($0) }.map { $0 == 0 ? "" : " \(words($0))" } ?? "") } }
        s = replace(#"\b(\d+) mins?\b\.?"#, s) { g in Int(g[1]!).map { "\(words($0)) minute\($0 == 1 ? "" : "s")" } }
        s = replace(#"(\d) ?%"#, s) { $0[1]! + " percent" }
        s = replace(#"(\d) (m|ft)(?![A-Za-z/])"#, s) { $0[1]! + ($0[2] == "m" ? " metres" : " feet") }
        s = replace(#"(\d) ?(km/h|kph|mph|km|kg|cm|mm|sq ?m|m²|°C|°F|°)(?![A-Za-z])"#, s) { g in g[1]! + " " + (["km/h": "kilometres an hour", "kph": "kilometres an hour", "mph": "miles an hour", "km": "kilometres", "kg": "kilos", "cm": "centimetres", "mm": "millimetres", "m²": "square metres", "°c": "degrees", "°f": "degrees", "°": "degrees"][g[2]!.lowercased()] ?? "square metres") }
        s = replace(#"\b(\d+)(st|nd|rd|th)\b"#, s) { g in Int(g[1]!).map(ordinal) }
        s = replace(#"(?<![\d.,])(1[1-9]\d\d|20\d\d)(?![\d,]|\.\d| ?(?:rupees|dollars|euros|pounds|dirhams|people|metres|meters|feet|reviews|points|kilometres|miles|square))"#, s) { year(Int($0[1]!)!) }
        s = replace(#"\b(\d+\.\d+) ?(k|m|b)\b"#, s) { decimal($0[1]!) + " " + ["k": "thousand", "m": "million", "b": "billion"][$0[2]!.lowercased()]! }
        s = replace(#"(?<![\d.,])\d{1,3}(?:,\d{3})+(?!\.?\d)"#, s) { Double($0[0]!.replacingOccurrences(of: ",", with: "")).map(amount) }
        s = replace(#"\b\d+\.\d{1,3}\b(?!\.\d)"#, s) { decimal($0[0]!) }
        s = replace(#"(?<![\d.\w])\d{1,7}(?![\d\w]|\.\d)"#, s) { Int($0[0]!).map { $0 >= 10_000 ? amount(Double($0)) : words($0) } }
        return s
    }
    static func ordinal(_ n: Int) -> String {
        let w = words(n), last = w.split(separator: " ").last.map(String.init) ?? w
        let odd = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]
        return w.dropLast(last.count) + (odd[last] ?? (last.hasSuffix("y") ? last.dropLast() + "ieth" : last + "th"))
    }
}
extension String { public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
