import Foundation

/// Filling in what is on the page: "change the departure date to the fifth", "make it one way", "from Dubai to Mumbai".
/// What you said is matched with the fields the page really has, so the same words work on any site.
public enum Form {
    /// Fields that sites name in many ways. Everything else is found by the words on it.
    public enum Field: String, CaseIterable, Sendable {
        case departure = "departure date", back = "return date", from, to, adults, children, infants, rooms, cabin = "class", trip = "trip type"
        public var isDate: Bool { self == .departure || self == .back }
        public var isCount: Bool { [.adults, .children, .infants, .rooms].contains(self) }
        public var isPlace: Bool { self == .from || self == .to }

        /// What people call it, as a whole phrase.
        fileprivate var says: String {
            switch self {
            case .departure: return #"(depart(ure|ing|s)?|outbound|outgoing|onward|leaving|travel|flight|journey|flying|check[ -]?in|start(ing)?|pick[ -]?up)( (date|day|flight date|flight))|departure|check[ -]?in|date|day|dates|outbound|departure time"#
            case .back: return #"(return(ing)?|inbound|coming back|check[ -]?out|end(ing)?|drop[ -]?off|homecoming|arrival back)( (date|day|flight date|flight))|return|check[ -]?out"#
            case .from: return #"from|origin|(departure|starting|leaving|departing|origin|from) (city|airport|location|place|point|field)|starting point|where i('m| am) (flying|leaving|coming|going) from"#
            case .to: return #"to|destination|(destination|arrival|arriving|to) (city|airport|location|place|field)|where i('m| am) (flying|going)( to)?"#
            case .adults: return #"(number of |amount of |count of )?(adults?|passengers?|travell?ers?|people|persons|guests?|seats|tickets)( number| count)?"#
            case .children: return #"(number of )?(child|children|kids?)"#
            case .infants: return #"(number of )?(infants?|bab(y|ies))"#
            case .rooms: return #"(number of )?rooms?"#
            case .cabin: return #"(cabin|seat|seating|travel|ticket|flight|booking)? ?class|cabin|seat type"#
            case .trip: return #"(trip|ticket|journey|flight|travel) type|type of (trip|ticket|flight)"#
            }
        }
        /// How pages name it, and what looks similar but is not it.
        fileprivate var labels: (yes: String, no: String) {
            // Questions further down the page are not fields: "Do flights get cheaper closer to departure?"
            let asked = isPlace ? "" : #"|\?$"#
            let never = #"\b(swap|switch|clear|reset|learn|nearby|toggle|cheap|price|alert|help|faq|how|when|what|why)\b|\?.{3}"# + asked
            switch self {
            case .departure: return (#"\b(depart\w*|outbound|onward|leaving on|leave on|check[ -]?in|start date|pick[ -]?up date|travel date|journey date)\b|^(add |select |choose )?(travel )?dates?\b"#, never + #"|\b(city|airport|from|where|time)\b"#)
            case .back: return (#"\b(return\w*|inbound|coming back|check[ -]?out|end date|drop[ -]?off date)\b"#, never + #"|\b(trip|type|round|ticket|airport|city|destinations?|time)\b"#)
            case .from: return (#"^(where from|from|origin|leaving from|flying from|fly from|departing from|departure (city|airport|location)|depart from|pick[ -]?up location|enter (origin|departure))\b"#, never)
            case .to: return (#"^(where to|to|destination|going to|flying to|fly to|arriving at|arrival (city|airport|location)|arrive at|where are you going|drop[ -]?off location|enter (your )?destination)\b"#, #"\b(swap|switch|clear|reset|learn|nearby|toggle|cheap)\b"#)
            case .adults, .children, .infants, .rooms: return (#"\b(passengers?|travell?ers?|guests?|adults?|people|occupancy|rooms?)\b"#, never + #"|\b(remove|add|increase|decrease|plus|minus|review|name|details)\b"#)
            case .cabin: return (#"\b(cabin|class)\b|^(premium economy|economy|business( class)?|first class)$"#, never)
            case .trip: return (#"\b(ticket|trip|journey) type\b|^(round|return)[ -]?trip$|^one[ -]?way$"#, never)
            }
        }
        /// The words on its plus and minus buttons and its number.
        public var counted: String {
            switch self {
            case .children: return #"child(ren)?|kids?"#
            case .infants: return "infants?|bab(y|ies)"
            case .rooms: return "rooms?"
            default: return "adults?|passengers?|travell?ers?|guests?"
            }
        }
    }

    public static func field(_ said: String) -> Field? {
        let s = said.lowercased().trimmingCharacters(in: .whitespaces)
        // "Date" alone is the departure; asked last, so that "return date" is not.
        return [Field.back, .from, .to, .children, .infants, .rooms, .cabin, .trip, .adults, .departure].first { VoiceCommand.matches("^(\($0.says))$", s) }
    }

    /// Where on the page it is. The plainest of several: a whole search box may be one big button too.
    public static func find(_ f: Field, in items: [PageItem]) -> Int? {
        let (yes, no) = f.labels
        let fits = items.indices.filter { items[$0].isControl && (VoiceCommand.matches(yes, items[$0].label) && !VoiceCommand.matches(no, items[$0].label) || items[$0].kind == .field && (VoiceCommand.matches(yes, items[$0].group) || f.isPlace && VoiceCommand.matches(f == .from ? "\\b(origin|departure) (input|field|city|airport)" : "\\b(destination|arrival) (input|field|city|airport)", items[$0].group))) }
        func score(_ i: Int) -> Double {
            let x = items[i]
            var s = Double(Picker.words(x.label).count) * 0.5
            if !x.enabled { s += 8 }
            if x.kind == .field || x.opens { s -= 3 }
            if x.kind == .toggle { s += f.isDate || f.isPlace ? 9 : 2 }
            return s
        }
        if let best = fits.min(by: { score($0) < score($1) }) { return best }
        // A button that only shows two days, "Mar 20 - Mar 28", is both.
        if f.isDate, let i = items.indices.first(where: { items[$0].kind == .button && items[$0].label.count < 60 && VoiceCommand.matches(#"\d.* ?([-–—]|to|until) ?.*\d"#, items[$0].label) && Day.mentions(items[$0].label).count >= 2 }) { return i }
        // "Add date" right after the departure is the return.
        if f == .back, let d = find(.departure, in: items) { return items.indices.first { $0 > d && $0 <= d + 2 && items[$0].isControl && VoiceCommand.matches(#"\b(add|select|choose)? ?date\b"#, items[$0].label) } ?? (VoiceCommand.matches("return|dates|check[ -]?out", items[d].label) ? d : nil) }
        return nil
    }

    /// From which day to count, and the day in the field now. The way back starts counting on the day you leave.
    public static func reckon(_ f: Field, _ items: [PageItem], today: Day = .today) -> (from: Day, near: Day?) {
        func now(_ f: Field) -> Day? {
            guard let i = find(f, in: items) else { return nil }
            let all = Day.mentions(items[i].value + " " + items[i].label, today: today).map(\.day)
            return f == .back && all.count > 1 && find(.departure, in: items) == i ? all[1] : all.first
        }
        guard f == .back else { return (today, now(f)) }
        let leaving = now(.departure).map { max($0, today) } ?? today
        return (leaving, now(.back).map { max($0, leaving) } ?? leaving)
    }

    /// Any field by the words on it: "email", "minimum price".
    public static func find(named name: String, in items: [PageItem]) -> Int? {
        if let f = field(name), let i = find(f, in: items) { return i }
        if let i = items.indices.first(where: { items[$0].kind == .field && items[$0].group.lowercased() == name.lowercased() }) { return i }
        let n = name.replacingOccurrences(of: #" (field|box|input|option|setting|menu|dropdown|filter|selector)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return Picker.find(n, in: items, among: items.indices.filter { items[$0].kind == .field || items[$0].opens }, atLeast: 0.75)
            ?? Picker.find(n, in: items, among: items.indices.filter { items[$0].kind == .toggle || items[$0].kind == .button }, atLeast: 0.8)
    }

    /// A page for finding flights, trains or places to stay.
    public static func isTravel(_ items: [PageItem]) -> Bool { find(.departure, in: items) != nil || (find(.from, in: items) != nil && find(.to, in: items) != nil) }

    // MARK: what you said

    private static let lead = #"^(?:(?:hey|ok|okay|so|and|also|um|uh|well|now|then|please|just|no|nope|actually|sorry|wait|instead|can you|could you|would you|will you|i want you to|i'd like you to|i need you to|i want to|i'd like to|i need to|let's|go ahead and|try to|kindly),? )*"#
    /// Parts of the Mac, not of a page.
    private static let mac = #"\b(windows?|screens?|desktops?|tabs?|volume|sound|brightness|monitors?|display|full ?screen|scroll\w*|laptop|app|apps|note|dock|wi-?fi|bluetooth)\b"#
    /// "Make it the tenth" changes what you changed last.
    public static let same = "it"

    private static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:\"“”"))).replacingOccurrences(of: "’", with: "'")
        for p in [#",? (please|for me|instead|now|thanks|thank you|on (this|the) (page|website|site|form)|here)$"#, #",? (please|for me|instead)$"#] { t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive]) }
        return t
    }
    /// One name for each field, so later steps need not guess again.
    private static func change(_ name: String, _ value: String) -> VoiceCommand {
        var n = name.replacingOccurrences(of: #"^(the|my|that|this|a|an|your|our) "#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
        if VoiceCommand.matches("^(it|that|this|them|those)$", n) { n = same }
        return VoiceCommand(.change, name: field(n)?.rawValue ?? n, on: tidy(value))
    }

    /// Understood from the words alone, whatever page it is.
    public static func spoken(_ said: String) -> VoiceCommand? {
        let s = tidy(said)
        guard !VoiceCommand.matches(mac, s), !VoiceCommand.isNegated(s) else { return nil }
        let the = #"(?:the |my |that |this )?"#, verb = #"(?:change|set|switch|update|edit|adjust|modify|move|shift|correct|reset|make|put|push|bring forward|reschedule|swap)"#
        // "Change the departure date from the fifth to the tenth."
        if let g = VoiceCommand.groups(lead + verb + " (\(the)[\\w' -]+?)(?:,? from .+?)?,? (?:to be|to|as|into|=|for|on) (?:to )?(.+)$", s) {
            let name = change(g[0], g[1])
            // "Make it to ..." and "put it on ..." are vague unless it is a field; "move to", "make time for" are not changes.
            let clear = VoiceCommand.matches(lead + "(change|set|update|edit|adjust|modify|correct|switch)\\b", s) || field(g[0].replacingOccurrences(of: "^\(the)", with: "", options: .regularExpression)) != nil
            if clear, name.name.split(separator: " ").count <= 5, name.name != same || !name.on.isEmpty { return name }
        }
        // "Change the departure date": to what?
        if let g = VoiceCommand.groups(lead + #"(?:change|update|edit|adjust|modify|correct|set|pick|choose|select|enter|fill in|reschedule) (?:the |my |that |this |a )?([\w' -]+)$"#, s), let f = field(g[0]) { return VoiceCommand(.change, name: f.rawValue) }
        // "Type Dubai in the destination box", "put my name in the first field".
        if let g = VoiceCommand.groups(lead + #"(?:type|enter|write|fill in|fill|put|key in|input|insert)(?: in)? (.+?) (?:in|into|as|for|under|inside)(?: the| my)? ([\w' -]+?)(?: field| box| input| bar)?$"#, s), !VoiceCommand.matches("^(it|this|that|me|a note|down)$", g[0]), g[1].split(separator: " ").count <= 4 { return change(g[1], g[0]) }
        if let g = VoiceCommand.groups(lead + #"(?:type|type in|type out|write out) (.+)$"#, s) { return VoiceCommand(.change, name: "", on: g[0]) }
        if let g = VoiceCommand.groups(lead + #"(?:choose|select|pick) (.+?) (?:for|as) (?:the |my )?([\w' -]+)$"#, s), g[1].split(separator: " ").count <= 4 { return change(g[1], g[0]) }
        return nil
    }

    /// Understood because of the page you are on: the same words mean nothing, or something else, elsewhere.
    public static func onPage(_ said: String, _ items: [PageItem], today: Day = .today, last: String? = nil) -> [VoiceCommand]? {
        guard !items.isEmpty, said.count <= 240 else { return nil }
        var s = tidy(said)
        if VoiceCommand.isNegated(s) { return nil }
        // "Change the departure date from the fifth to the tenth": the fifth is what it was.
        if let g = VoiceCommand.groups(lead + #"(?:change|move|switch|set|update|shift|push) (?:the |my )?([\w' -]+?)( from .+?) to .+$"#, s), field(g[0]) != nil { s = s.replacingOccurrences(of: g[1], with: "") }
        guard !VoiceCommand.matches(mac, s), !VoiceCommand.matches(#"^(who|what|when|where|why|how|which|is|are|does|did|was|were|he|she|they|we)\b"#, s) else { return nil }
        if VoiceCommand.matches(lead + #"(search|find|show|go|submit|search now)( (the|for|me|my|now|it))*( flights?| hotels?| trains?| results?| tickets?| now)?$"#, s), !VoiceCommand.matches(#"\bgo\b.+"#, s), isTravel(items), submit(items) != nil { return [VoiceCommand(.click, name: "search", on: "form")] }
        if isTravel(items), let trip = trip(s, items, today, last.flatMap(field)) { return trip }
        // "Tick free cancellation", "turn off direct flights only".
        if let g = VoiceCommand.groups(lead + #"(tick|check|turn on|switch on|enable|untick|uncheck|turn off|switch off|disable)(?: the| on| off)? (.+?)(?: box| checkbox| option| filter)?$"#, s),
           Picker.find(g[1], in: items, among: items.indices.filter { items[$0].kind == .toggle }, atLeast: 0.8) != nil { return [VoiceCommand(.change, name: g[1], on: VoiceCommand.matches("^(un|turn off|switch off|dis)", g[0]) ? "off" : "on")] }
        if let g = VoiceCommand.groups(lead + #"(?:clear|empty|erase)(?: the| my)? (.+?)(?: field| box)?$"#, s), let i = find(named: g[0], in: items), items[i].kind == .field { return [VoiceCommand(.change, name: field(g[0])?.rawValue ?? g[0], on: clear)] }
        // "Show me the cheapest ones", "sort by price": words that are on a button here.
        if isRequest(s), VoiceCommand.matches(lead + #"(show|only|sort|filter|go|give|use|with|by|order|limit|i('d| would)? (want|need|prefer|like)|make it|open|see|view|just)\b"#, s) {
            let heard = Set(Picker.words(s))
            let named = items.indices.filter { i in
                let x = items[i], w = Picker.words(x.label).filter { !Picker.small.contains($0) }
                return x.isControl && x.kind != .field && !x.heading && (1...4).contains(w.count) && w.joined().count > 3 && w.allSatisfy { w in heard.contains(w) || heard.contains(w + "s") || heard.contains(String(w.dropLast())) && w.last == "s" }
                    && !["home", "more", "menu", "open", "close", "show", "next", "search", "help", "google"].contains(w.joined(separator: " "))
            }
            if let i = named.max(by: { Picker.words(items[$0].label).count < Picker.words(items[$1].label).count }) { return [VoiceCommand(.click, name: items[i].label)] }
        }
        return wish(s, items).map { i in
            // Behind a menu "Stops" is the choice itself.
            let direct = items[i].kind == .button && VoiceCommand.matches("\\bstops\\b", items[i].label)
            return [direct ? VoiceCommand(.change, name: items[i].label, on: "nonstop") : VoiceCommand(.click, name: items[i].label)]
        }
    }

    /// What people want, and what sites call it.
    private static let wishes: [(says: String, labels: String)] = [
        (#"non-?stop|direct (ones?|flights?|only)|only direct|layovers?|stop-?overs?|connections?|(not|don't|without|no|avoid) (want to |have to )?chang(e|ing) (planes?|trains?)"#, #"^(non-?stop( only| flights?)?|direct( only| flights?)?)$|\bstops\b|\bdirect flights\b"#),
        (#"fastest|quickest|shortest|shorter|nothing longer|less time|not too long"#, #"^(fastest|quickest|shortest)|^duration|\bsort\b"#),
        (#"bags?|baggage|luggage|suitcases?|carry-?ons?"#, #"\b(bags?|baggage|luggage)\b"#),
        (#"(morning|afternoon|evening|night|early|late) (flights?|departures?|arrivals?|ones?)|departure (times?|hours?)|leav(e|ing) in the (morning|afternoon|evening)|time of day"#, #"^(departure )?times?\b|time of day|departure time"#),
        (#"airlines?|carriers?|(emirates|etihad|qatar( airways)?|indigo|air india|vistara|akasa|lufthansa|british airways|flydubai|air arabia|ryanair|easyjet|delta|united|klm|air france|turkish( airlines)?|singapore airlines)"#, #"^airlines?\b"#),
        (#"(how many|number of|more|fewer) (people|passengers|travell?ers|guests|of us)"#, #"\b(passengers?|travell?ers?|guests?)\b"#),
        (#"(log|sign)(ed|ged)? (me )?in|(into|to) my account"#, #"^(log|sign)[ -]?in\b|^my account"#),
        (#"(swap|switch|reverse|flip) (the )?(cities|places|airports|direction|origin|route|them)|other way (a)?round"#, #"\b(swap|switch|reverse)\b"#),
        (#"(track|watch|follow) (the |this )?(price|fare|cost)|(tell|notify|alert) me when|let me know (when|if) (it|the price|the fare|they)"#, #"\btrack\b|price alert|get alerts"#),
        (#"(prices?|fares?|cheaper)( on| for)? (other|different|nearby) (days?|dates?)|flexible (dates?|days?)"#, #"date grid|flexible dates|price (graph|calendar)"#),
        (#"cheap(er|est)?|lowest (price|fare|cost)s?|least expensive|low to high|affordable"#, #"^(cheapest|lowest price|price \(low(est)?.*|low to high)|\bsort\b|^price$"#),
        (#"free cancell?ation|refundable|cancel for free"#, #"free cancell?ation|refundable"#),
        (#"(seat|seating|cabin|travel) class|(better|higher|different) class|upgrade"#, #"\b(cabin|seating) class\b|^class"#),
    ]
    private static func wish(_ s: String, _ items: [PageItem]) -> Int? {
        guard isRequest(s), !VoiceCommand.matches(lead + #"(search|find|look|google|play|open (the )?(app|window|door))\b"#, s) else { return nil }
        for w in wishes where VoiceCommand.matches("\\b(\(w.says))\\b", s) {
            // A direct choice before a menu that contains it.
            let fits = items.indices.filter { (items[$0].isControl || items[$0].kind == .link) && items[$0].kind != .field && items[$0].enabled && items[$0].label.count < 60 && VoiceCommand.matches(w.labels, items[$0].label) }
            if let i = fits.min(by: { (items[$0].kind == .toggle ? 0 : 1, items[$0].label.count) < (items[$1].kind == .toggle ? 0 : 1, items[$1].label.count) }) { return i }
        }
        return nil
    }
    public static let clear = "\u{0}clear"

    /// Whether it asks for something to be done, and is not just talk.
    static func isRequest(_ said: String) -> Bool {
        let s = tidy(said)
        guard !VoiceCommand.matches(#"\b(he|she|they|we|him|her|yesterday|last (week|night|year)|went|told|said|thought|was|were|had|if you)\b"#, s) else { return false }
        return VoiceCommand.matches(lead + #"(nothing|let me know|tell|notify|alert|avoid|upgrade|track|watch|show|only|sort|filter|go|give|use|order|limit|make|open|see|view|change|set|switch|update|add|remove|include|exclude|hide|pick|choose|select|click|press|tap|put|enter|type|find|search|get|take|start|stop|turn|let me|without|no|expand|collapse|next|previous|more|less|clear|reset|apply|log|sign|download|save|share|book|continue|proceed|skip|try|swap|reverse|flip|increase|decrease|reduce|lower|raise|bring|check|tick|i('d| would)? (want|need|prefer|like|rather)|i'm looking for|i don't want|i do not want)\b"#, s)
            || VoiceCommand.matches(#"^(can|could|would|will) you\b"#, s)
    }

    /// Everything about a journey said in one breath.
    private static func trip(_ s: String, _ items: [PageItem], _ today: Day, _ last: Field?) -> [VoiceCommand]? {
        guard !VoiceCommand.matches(#"\b(page|top|bottom|youtube|google|video|song|play|email|message|call|remind|close|minimi[sz]e|link|result|he|she|they|told|said)\b"#, s) else { return nil }
        // "I don't want business class."
        guard !VoiceCommand.matches(#"\b(don't|do not|doesn't|not|never|instead of|rather than)\b"#, s) else { return nil }
        // Hotels on a page for flights is another search.
        if VoiceCommand.matches(#"\b(hotels?|restaurants?|weather|things to do|places to stay|airbnb)\b"#, s), find(.from, in: items) != nil { return nil }
        var out: [VoiceCommand] = []
        func add(_ f: Field, _ v: String) { if !out.contains(where: { $0.name == f.rawValue }) { out.append(VoiceCommand(.change, name: f.rawValue, on: v)) } }

        if VoiceCommand.matches(#"\bone[ -]?way\b"#, s) { add(.trip, "one way") }
        else if VoiceCommand.matches(#"\b(round|return)[ -]?trip\b|\breturn (flight|ticket)s?\b"#, s) { add(.trip, "round trip") }
        else if VoiceCommand.matches(#"\bmulti[ -]?(city|stop)\b"#, s) { add(.trip, "multi city") }

        // Days, each with the words just before it.
        let every = Day.mentions(s, today: today, near: reckon(.departure, items, today: today).near)
        // "The tenth, no the twelfth": what you said last.
        let first = every.enumerated().filter { i, m in
            i + 1 == every.count || !VoiceCommand.matches(#"^\W*(no|sorry|i mean|actually|wait|make that|make it|or rather|rather|i meant)\b[\w', ]{0,24}$"#, String(s[m.range.upperBound..<every[i + 1].range.lowerBound]))
        }.map(\.element)
        var bare = s, before = s.startIndex, leaving: Day?
        for (n, m) in first.enumerated() {
            let words = String(s[before..<m.range.lowerBound]).lowercased()
            let back = VoiceCommand.matches(#"\b(return\w*|back|until|till|check(ing)?[ -]?out|inbound|home|through)\b[^.]*$"#, words) || n > 0 && VoiceCommand.matches(#"\b(to|and|-) (the )?(on )?$"#, words)
                // "No, the twelfth": the date you changed a moment ago.
                || n == 0 && first.count == 1 && last == .back && !VoiceCommand.matches(#"\b(depart\w*|leav\w*|fly|outbound|check(ing)?[ -]?in|go)\b"#, words)
            var day = m.day
            if back { // the first such day after you leave
                let kept = reckon(.back, items, today: today)
                day = Day.mentions(s, today: leaving ?? kept.from, near: leaving ?? kept.near).first { $0.range.overlaps(m.range) }?.day ?? day
            } else { leaving = day }
            add(back ? .back : .departure, day.said(from: today) + (day.monthIndex - today.monthIndex > 11 ? "" : " \(day.year)"))
            before = m.range.upperBound
        }
        for m in every.reversed() { bare.replaceSubrange(m.range, with: ",") }

        // Places: what is left after "from" and "to".
        let end = #"(?= from | to |,| and | on | in (?:business|economy|premium|first)| for | with | leaving| depart| return| coming| round| one[ -]?way| via| next| as |$)"#
        func place(_ p: String) -> String? {
            guard let g = VoiceCommand.groups(p, bare) else { return nil }
            let w = g[0].replacingOccurrences(of: #"\b(on|the|in|at|for|this|leaving|and)\s*$|^(to |the |my )+"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
            let ok = w.count > 1 && w.split(separator: " ").count <= 4 && !VoiceCommand.matches(#"^(be|get|go|fly|travel|see|it|this|that|me|one|two|three|book|find|leave|return|depart|change|have|do|check|economy|business|first|premium|a|\d+)\b"#, w)
            return ok ? w : nil
        }
        let going = VoiceCommand.matches(#"\b(fly|flying|flights?|travel\w*|trip|tickets?|fares?|airfare|going|go|leaving|depart\w*|journey|hotels?|stay\w*|trains?|book|search|destination)\b"#, bare)
        let from = place(#"\bfrom (.+?)"# + end), to = place((from == nil ? #"\b(?:fly|flying|flights?|travell?ing|travel|trip|tickets?|fares?|airfare|go|going|journey|trains?|hotels?|stay)(?: \w+)?? (?:to|in) (.+?)"# : #"\bto (.+?)"#) + end)
        if from != nil && to != nil || going { if let from { add(.from, from) }; if let to { add(.to, to) } }

        if let g = VoiceCommand.groups(#"\b(premium economy|economy|business|first)(?: class)?\b"#, bare), VoiceCommand.matches(#"\b(premium economy|economy|business|first class)\b"#, bare) { add(.cabin, g[0].lowercased()) }
        for f in [Field.adults, .children, .infants, .rooms] {
            let one = f == .adults ? "adults?|passengers?|travell?ers?|people|persons?|guests?|tickets|seats" : f == .children ? "child|children|kids?" : f == .infants ? "infants?|babies|baby" : "rooms?"
            if let g = VoiceCommand.groups(#"\b(one|two|three|four|five|six|seven|eight|nine|\d|a|an|another|one more|add an?|remove an?|remove one|one less) (?:more )?("# + one + #")\b"#, bare) {
                let w = g[0].lowercased(), more = VoiceCommand.matches("\\b(add|another|more|extra)\\b", bare)
                if w.hasPrefix("remove") || w == "one less" || VoiceCommand.matches(lead + "remove", s) { add(f, "-1") }
                else if more { add(f, "+\(Day.number(w) ?? 1)") }
                else if let n = Day.number(w) { add(f, "\(n)") }
            }
        }
        guard !out.isEmpty else { return nil }
        // Coming back needs a round trip, if the page is set to one way.
        if out.contains(where: { $0.name == Field.back.rawValue }), find(.back, in: items) == nil { add(.trip, "round trip") }
        // The day alone is enough only if that is all you said, or it clearly is about travelling.
        let left = Picker.words(bare).filter { !Picker.small.contains($0) && !["change", "set", "make", "date", "dates", "day", "leave", "leaving", "depart", "departing", "departure", "return", "returning", "back", "fly", "flying", "go", "going", "i", "want", "would", "like", "need", "can", "you", "please", "no", "actually", "from", "until", "be", "d", "outbound", "inbound", "coming", "check", "out", "starting", "make", "choose", "select", "pick", "sorry", "class", "but"].contains($0) }
        if out.allSatisfy({ Field(rawValue: $0.name)?.isDate == true }), !left.isEmpty, !going { return nil }
        let order: [Field] = [.trip, .from, .to, .departure, .back, .cabin, .adults, .children, .infants, .rooms]
        out.sort { a, b in order.firstIndex { $0.rawValue == a.name }! < order.firstIndex { $0.rawValue == b.name }! }
        // "Find flights ..." also asks for the results.
        if VoiceCommand.matches(lead + #"(find|search|look|show|get|check|book)\b"#, s), out.contains(where: { $0.name == Field.to.rawValue || $0.name == Field.departure.rawValue }) { out.append(VoiceCommand(.click, name: "search", on: "form")) }
        return out
    }

    /// Sends a pop-up away without agreeing to anything.
    public static func closes(_ x: PageItem) -> Bool { x.kind == .button && x.enabled && VoiceCommand.matches(#"^(close( modal| dialog| pop-?up| this| window)?|dismiss|no,? thanks|not now|maybe later|×|✕|(dismiss|close) (the )?(sign|log)[ -]?in\b.{0,30})\.?$"#, x.label) }

    /// The button that starts the search.
    public static func submit(_ items: [PageItem]) -> Int? {
        for p in [#"^search( flights?| hotels?| trains?)?$"#, #"^(find|show|see|search)( \w+)? (flights?|results|hotels?|trains?)$"#, #"^(search|explore)\b|^go$"#] {
            if let i = items.indices.last(where: { items[$0].kind == .button && items[$0].enabled && items[$0].label.count < 30 && !Picker.risky(items[$0].label) && VoiceCommand.matches(p, items[$0].label) }) { return i }
        }
        return nil
    }

    // MARK: calendars and choices

    public enum CalendarStep: Equatable, Sendable { case press(Int), later(Int), earlier(Int), unavailable, none }

    /// What to press next to get to this day.
    public static func toward(_ day: Day, in items: [PageItem], today: Day = .today) -> CalendarStep {
        let cells = items.indices.compactMap { i -> (Int, Day)? in
            let x = items[i]
            guard x.isControl, x.kind != .field, !x.opens, x.label.count < 90, !VoiceCommand.matches("^(depart|return|check|done|selected|from|outbound|inbound|add|select a)", x.label), let d = Day.written(x.label, under: x.under, today: today) else { return nil }
            return (i, d)
        }
        guard cells.count >= 7 else { return .none }
        if let hit = cells.first(where: { $0.1 == day && items[$0.0].enabled }) { return .press(hit.0) }
        // Pages that leave out the year.
        if cells.contains(where: { $0.1 == day }) { return .unavailable }
        let shown = cells.map(\.1.monthIndex), lowest = shown.min()!, highest = shown.max()!
        func arrow(_ p: String) -> Int? { items.indices.first { items[$0].kind == .button && items[$0].enabled && items[$0].label.count < 60 && Day.written(items[$0].label) == nil && VoiceCommand.matches(p, items[$0].label) } }
        if day.monthIndex > lowest, day.monthIndex >= highest, let i = arrow(#"^(next( month)?|(move |go |navigate )?forward.*|(go to |show |move to |navigate to )?(the )?(next|following) month.*|›|>|»|→|chevron.?right|right arrow)$|^next month"#) { return .later(i) }
        if day.monthIndex <= lowest, let i = arrow(#"^(prev(ious)?( month)?|(move |go |navigate )?back(ward)?.*|(go to |show |move to |navigate to )?(the )?(prev(ious)?) month.*|‹|<|«|←|chevron.?left|left arrow)$|^previous month"#) { return .earlier(i) }
        return .unavailable
    }

    /// The button that closes an open box and keeps what was chosen. A bare "OK", "Confirm" or "Save" counts only if it came
    /// with the box, not if it was on the page `before`: there it may send a whole form.
    public static func done(_ items: [PageItem], before: Set<String>) -> Int? {
        items.indices.last { i in
            let l = items[i].label
            guard items[i].kind == .button, items[i].enabled, !Picker.costs(l) else { return false }
            if VoiceCommand.matches(#"^(done|apply|select dates)\b"#, l) { return !VoiceCommand.matches("filter|order|coupon|code", l) && !Picker.risky(l) }
            return !before.contains(l) && VoiceCommand.matches(#"^(ok|okay|confirm|save)( (dates|selection|guests|travell?ers|passengers))?$"#, l)
        }
    }

    /// The choice that says this, among the options of an open list.
    public static func option(_ value: String, in items: [PageItem], among: [Int]) -> Int? {
        let v = value.replacingOccurrences(of: #" (class|cabin|option)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        let same: [String: String] = ["round trip": "return", "return": "round trip", "one way": "one-way", "multi city": "multi-city"]
        // "Economy" is not "Premium economy": the one that says little else wins.
        return Picker.find(v, in: items, among: among, atLeast: 0.75) ?? same[v.lowercased()].flatMap { Picker.find($0, in: items, among: among, atLeast: 0.75) }
    }

    /// The suggestion that is this place: the page's own first guess, which knows that Delhi is New Delhi and not the one
    /// in New York. Only an airport code is no name: "Goa" is not Genova, whose code is GOA.
    public static func suggestion(_ value: String, in items: [PageItem], among: [Int]) -> Int? {
        among.first { i in
            let named = items[i].label.replacingOccurrences(of: #"\([A-Z]{3}\)|^[A-Z]{3}\b"#, with: "", options: .regularExpression)
            return Picker.likeness(value, PageItem(.option, named)) >= 0.8
        } ?? among.first
    }

    /// Whether the field now says what was wanted.
    public static func holds(_ x: PageItem, _ value: String, day: Day?) -> Bool {
        let shown = x.value.isEmpty ? x.label : x.value
        if let day { return Day.mentions(shown).contains { $0.day.month == day.month && $0.day.day == day.day } || Day.mentions(x.label).contains { $0.day.month == day.month && $0.day.day == day.day } }
        return Picker.likeness(value, PageItem(.field, shown)) >= 0.6
    }
}
