import Foundation

/// A calendar day, as people say it and as pages write it.
public struct Day: Equatable, Comparable, Hashable, Sendable {
    public var year: Int, month: Int, day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) { self.year = year; self.month = month; self.day = day }
    public init(_ d: Date) { let c = Self.calendar.dateComponents([.year, .month, .day], from: d); self.init(c.year!, c.month!, c.day!) }
    public static var today: Day { Day(Date()) }
    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    private static let calendar = Calendar(identifier: .gregorian)
    private var date: Date { Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
    public func plus(_ n: Int) -> Day { Day(Self.calendar.date(byAdding: .day, value: max(-40_000, min(n, 40_000)), to: date) ?? date) }
    private var weekday: Int { Self.calendar.component(.weekday, from: date) }   // 1 is Sunday
    private var real: Bool { (1...12).contains(month) && day >= 1 && day <= Self.calendar.range(of: .day, in: .month, for: Day(year, month, 1).date)!.count }
    public var monthIndex: Int { year * 12 + month }
    /// "5 January", with the year if it is not the coming one.
    public func said(from today: Day = .today) -> String { "\(day) \(Self.months[month - 1].capitalized)" + (monthIndex - today.monthIndex > 11 ? " \(year)" : "") }

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b\.?"#
    private static let units = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth",
                                "sixteenth", "seventeenth", "eighteenth", "nineteenth", "twentieth", "twenty first", "twenty second", "twenty third", "twenty fourth", "twenty fifth",
                                "twenty sixth", "twenty seventh", "twenty eighth", "twenty ninth", "thirtieth", "thirty first"]
    private static let ordinal = units.enumerated().reversed().map { $0.element.replacingOccurrences(of: " ", with: "[ -]") }.joined(separator: "|")
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    static let numbers = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
    /// "2", "two", "a".
    static func number(_ s: String) -> Int? { let w = s.lowercased(); return (w.count < 5 ? Int(w) : nil) ?? numbers.firstIndex(of: w) ?? (["a", "an", "one more", "another"].contains(w) ? 1 : nil) }

    /// "Two", "2 people".
    public static func count(_ s: String) -> Int? { s.split(separator: " ").compactMap { number(String($0)) }.first }

    private static func month(_ s: String) -> Int? { let t = s.lowercased().prefix(3); return months.firstIndex { $0.hasPrefix(t) }.map { $0 + 1 } }
    private static func dayNumber(_ s: String) -> Int? {
        let w = s.lowercased().replacingOccurrences(of: "-", with: " ")
        return units.firstIndex(of: w).map { $0 + 1 } ?? Int(w.prefix { $0.isNumber }.prefix(3))
    }

    public struct Mention: Sendable { public let day: Day, range: Range<String.Index> }

    /// The days named in what you said, in order. `near` is the day now in that field: "the tenth" stays in its month,
    /// and "a day later" counts from it.
    public static func mentions(_ s: String, today: Day = .today, near: Day? = nil) -> [Mention] {
        var found: [Mention] = [], bare: [Range<String.Index>] = [], full: [Range<String.Index>] = [], weekly: [Range<String.Index>] = []
        func each(_ pattern: String, _ make: ([String]) -> Day?) {
            guard let r = try? NSRegularExpression(pattern: #"\b(?:"# + pattern + ")", options: .caseInsensitive) else { return }
            for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let whole = Range(m.range, in: s), !found.contains(where: { $0.range.overlaps(whole) }) else { continue }
                let g = (1..<max(1, m.numberOfRanges)).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
                if let d = make(g), d.real { found.append(Mention(day: d, range: whole)) }
            }
        }
        /// Without a year: the next one to come.
        func next(_ m: Int, _ d: Int, _ year: String) -> Day {
            if let y = Int(year.filter(\.isNumber)) { return Day(y < 100 ? 2000 + y : y, m, d) }
            let here = Day(today.year, m, d)
            return here < today ? Day(today.year + 1, m, d) : here
        }
        let year = #"(?:,? ?('\d\d|20\d\d)\b)?"#, number = "(\(ordinal)|\\d{1,2}(?:st|nd|rd|th)?)"
        each("(20\\d\\d)-(\\d\\d)-(\\d\\d)\\b") { Day(Int($0[0]) ?? 0, Int($0[1]) ?? 0, Int($0[2]) ?? 0) }
        // "The tenth of next month."
        each("(?:the )?\(number)(?: day)?(?: of)? (?:the )?(next|following|this|coming) month\\b") { g in
            guard let d = dayNumber(g[0]) else { return nil }
            let on = g[1].lowercased() == "this" ? 0 : 1
            return Day(today.year + (today.month - 1 + on) / 12, (today.month - 1 + on) % 12 + 1, d)
        }
        each("(?:the )?\(number)(?: day)?(?: of)?,? \(month)\(year)") { g in month(g[1]).flatMap { m in dayNumber(g[0]).map { next(m, $0, g[2]) } } }
        each("\(month) (?:the )?\(number)\\b\(year)") { g in month(g[0]).flatMap { m in dayNumber(g[1]).map { next(m, $0, g[2]) } } }
        full = found.map(\.range)
        // "10 to 12 January."
        each("(\\d{1,2})(?= ?(?:to|until|till|through|-|–) (?:the )?\\d{1,2}(?:st|nd|rd|th)?(?: of)? \(month))") { g in dayNumber(g[0]).map { Day(today.year, 1, $0) } }
        bare = found.map(\.range).filter { !full.contains($0) }
        each(#"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#) { g in
            let first = Int(g[0]) ?? 0, second = Int(g[1]) ?? 0, dayFirst = !(DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current) ?? "d/M").hasPrefix("M")
            return dayFirst || first > 12 ? next(second, first, g[2]) : next(first, second, g[2])
        }
        each("day after tomorrow") { _ in today.plus(2) }
        each("tomorrow") { _ in today.plus(1) }
        each("today|tonight") { _ in today }
        each("in (\\w+) (day|week)s?(?:'? time)?\\b") { g in Day.number(g[0]).map { today.plus($0 * (g[1].lowercased() == "week" ? 7 : 1)) } }
        each("(a|one|two|three|four|five|six|\\d+) (day|week)s? (later|after|earlier|before|sooner)(?: than that)?\\b") { g in
            Day.number(g[0]).map { (near ?? today).plus($0 * (g[1].lowercased() == "week" ? 7 : 1) * (["later", "after"].contains(g[2].lowercased()) ? 1 : -1)) }
        }
        each("(next day|day after)\\b") { _ in near?.plus(1) }
        let sofar = found.count
        each("(?:on )?(next |this |the coming |coming |the following )?(\(weekdays.joined(separator: "|")))\\b( next week)?") { g in
            let want = weekdays.firstIndex(of: g[1].lowercased())! + 1
            var gap = (want - today.weekday + 7) % 7
            if gap == 0 { gap = 7 }
            // "Next Friday" said on a Monday means the one in the week after, for most people.
            let monday = { (d: Day) in (d.weekday + 5) % 7 }
            if (g[0].lowercased().hasPrefix("next") || !g[2].isEmpty), monday(today) + gap < 7 { gap += 7 }
            return today.plus(gap)
        }
        weekly = found[sofar...].map(\.range)
        let known = found.count
        // Only a day: this month's or the month in the field.
        each("the (\(ordinal)|\\d{1,2}(?:st|nd|rd|th)?)\\b|(\\d{1,2}(?:st|nd|rd|th))\\b") { g in
            guard let d = dayNumber(g[0].isEmpty ? g[1] : g[0]) else { return nil }
            var m = near.map { max($0, today) } ?? today
            m.day = d
            guard (1...31).contains(d) else { return nil }
            // On 31 January "the 30th" is in March.
            while m < today || !m.real { m = m.month == 12 ? Day(m.year + 1, 1, d) : Day(m.year, m.month + 1, d) }
            return m
        }
        bare += found[known...].map(\.range)
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        for i in found.indices.dropLast().reversed() {
            let between = String(s[found[i].range.upperBound..<found[i + 1].range.lowerBound])
            // "From the 10th to the 12th of January": the month is said once.
            if bare.contains(found[i].range), full.contains(found[i + 1].range), VoiceCommand.matches(#"^ ?(to|until|till|through|and|-|–)( (the|back|return(ing)?|coming back|on))* ?$"#, between) {
                let end = found[i + 1].day, d = found[i].day.day
                let day = d <= end.day ? Day(end.year, end.month, d) : end.month == 1 ? Day(end.year - 1, 12, d) : Day(end.year, end.month - 1, d)
                if day.real { found[i] = Mention(day: day, range: found[i].range) }
            }
        }
        // "Friday the 8th of January" is one day, and the date is what counts.
        return found.indices.filter { i in
            guard weekly.contains(found[i].range) else { return true }
            let after = i + 1 < found.count && !weekly.contains(found[i + 1].range) && VoiceCommand.matches("^,? ?(the |on |on the )?$", String(s[found[i].range.upperBound..<found[i + 1].range.lowerBound]))
            let before = i > 0 && full.contains(found[i - 1].range) && VoiceCommand.matches("^,? ?$", String(s[found[i - 1].range.upperBound..<found[i].range.lowerBound]))
            return !after && !before
        }.map { found[$0] }
    }

    /// The day a page's button or field stands for: "Tuesday, January 5, 2027", "Fri Dec 25 2026", "5" below "January 2027".
    public static func written(_ label: String, under heading: String = "", today: Day = .today) -> Day? {
        let s = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(s.prefix { $0.isNumber }), s.count <= 2 || VoiceCommand.matches(#"^\d{1,2}(?![\d:.,]*\d)\D"#, s) && mentions(s, today: today).isEmpty, let m = monthYear(heading) {
            let d = Day(m.year, m.month, n)
            return d.real ? d : nil
        }
        return mentions(s, today: today).first { m in VoiceCommand.matches(#"\d"#, String(s[m.range])) && VoiceCommand.matches(#"[a-z]{3}|\d-\d"#, String(s[m.range])) }?.day
    }

    /// "January 2027" above a calendar.
    public static func monthYear(_ s: String) -> Day? {
        guard s.count < 24, let g = VoiceCommand.groups("^\\s*\(month),? *(20\\d\\d)\\s*$", s), let m = month(g[0]) else { return nil }
        return Int(g[1]).map { Day($0, m, 1) }
    }
}
