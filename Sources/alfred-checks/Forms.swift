import Foundation
import AlfredCore

/// Pages as real travel sites describe them (Google Flights, MakeMyTrip, Skyscanner, Booking), and what one says to them.
let flightsPage: [PageItem] = [
    PageItem(.link, "Explore", url: "https://x/1"), PageItem(.link, "Hotels", url: "https://x/2"),
    PageItem(.button, "Change ticket type. Round trip", value: "Round trip", opens: true), PageItem(.button, "1 passenger, change number of passengers.", opens: true),
    PageItem(.button, "Change seating class. Economy", value: "Economy", opens: true), PageItem(.field, "Where from?", value: "Hyderabad", opens: true),
    PageItem(.button, "Swap origin and destination.", enabled: false), PageItem(.field, "Where to? ", opens: true),
    PageItem(.field, "Departure", value: "Tue, Jan 5"), PageItem(.field, "Return", value: "Sat, Jan 9"), PageItem(.button, "Search"),
    PageItem(.toggle, "Nonstop only", on: false), PageItem(.toggle, "Cheapest", on: false), PageItem(.button, "Find flights from Hyderabad (HYD) to New Delhi (DEL) from ₹4,500")]
private let otherSite: [PageItem] = [
    PageItem(.button, "From Delhi DEL, Delhi Airport India ⇌ To Hyderabad HYD, Hyderabad International Airport India Departure Friday, 25 Dec 2026 Return Tap to add"),
    PageItem(.button, "From Delhi DEL, Delhi Airport India"), PageItem(.button, "To Hyderabad HYD, Hyderabad International Airport India"),
    PageItem(.button, "Departure Friday, 25 Dec 2026 26 Dec'26 Saturday"), PageItem(.button, "Return Tap to add a return date for bigger discounts"), PageItem(.button, "Travellers 1 1 Adult"), PageItem(.button, "SEARCH")]
private let article: [PageItem] = [PageItem(.link, "Home", url: "https://x"), PageItem(.field, "Search"), PageItem(.button, "Subscribe"), PageItem(.link, "Older posts", url: "https://x/o")]

private let today = Day(2026, 12, 25) // a Friday

func checkForms() {
    let days: [(String, Day?, Day)] = [
        ("the 5th of January", nil, Day(2027, 1, 5)), ("January 5th", nil, Day(2027, 1, 5)), ("fifth of January", nil, Day(2027, 1, 5)), ("5 Jan 2028", nil, Day(2028, 1, 5)), ("the twenty-third of march", nil, Day(2027, 3, 23)),
        ("tomorrow", nil, Day(2026, 12, 26)), ("the day after tomorrow", nil, Day(2026, 12, 27)), ("Monday", nil, Day(2026, 12, 28)), ("next Friday", nil, Day(2027, 1, 1)), ("in two weeks", nil, Day(2027, 1, 8)), ("in 3 days", nil, Day(2026, 12, 28)),
        ("the tenth", nil, Day(2027, 1, 10)), ("the 28th", nil, Day(2026, 12, 28)), ("the twelfth", Day(2027, 3, 4), Day(2027, 3, 12)), ("a day later", Day(2027, 1, 5), Day(2027, 1, 6)), ("two days earlier", Day(2027, 1, 5), Day(2027, 1, 3)), ("a week later", Day(2027, 1, 5), Day(2027, 1, 12)),
        ("December 24", nil, Day(2027, 12, 24)), ("31st", nil, Day(2026, 12, 31))]
    let wrong = days.filter { Day.mentions($0.0, today: today, near: $0.1).first?.day != $0.2 }
    check(wrong.isEmpty, "days are understood however they are said (\(days.count)) \(wrong.map { "\($0.0) -> \(Day.mentions($0.0, today: today, near: $0.1).map(\.day))" })")
    check(["I may go", "march on", "one of them", "version 2.5", "the first video is second to none in may"].allSatisfy { Day.mentions($0, today: today, near: nil).filter { $0.day.month != 1 }.isEmpty }, "words that only look like dates are left alone")
    let cells: [(String, String, Day?)] = [("Tuesday, January 5, 2027", "", Day(2027, 1, 5)), ("Fri Dec 25 2026", "", Day(2026, 12, 25)), ("5", "January 2027", Day(2027, 1, 5)), ("5 ₹4,500", "January 2027", Day(2027, 1, 5)), ("5", "", nil), ("31", "February 2027", nil), ("2027-01-05", "", Day(2027, 1, 5)), ("Next", "January 2027", nil), ("5 January 2027. Lowest price 90 dollars", "", Day(2027, 1, 5))]
    let off = cells.filter { Day.written($0.0, under: $0.1, today: today) != $0.2 }
    check(off.isEmpty, "calendar days are read however a site writes them \(off.map(\.0))")

    let f = flightsPage
    let found: [(Form.Field, Int, Int?)] = [(.departure, 8, 3), (.back, 9, 4), (.from, 5, 1), (.to, 7, 2), (.adults, 3, 5), (.cabin, 4, nil), (.trip, 2, nil)]
    let lost = found.filter { Form.find($0.0, in: f) != $0.1 || Form.find($0.0, in: otherSite) != $0.2 }
    check(lost.isEmpty, "the same field is found on differently worded sites \(lost.map { "\($0.0): \(String(describing: Form.find($0.0, in: f))), \(String(describing: Form.find($0.0, in: otherSite)))" })")
    check(Form.find(.back, in: [PageItem(.button, "Select trip type, Return selected"), PageItem(.button, "Please select your departure date"), PageItem(.button, "Add date. Or skip if you're travelling one way.")]) == 2, "\"Add date\" beside the departure is the return")
    check(Form.find(.to, in: [PageItem(.field, "Hyderabad (HYD)", opens: true, group: "origin"), PageItem(.field, "Country, city or airport", opens: true, group: "destination")]) == 1, "a field that does not say what it is goes by its box")
    check(Form.find(.departure, in: [PageItem(.button, "Do flights get cheaper closer to departure?"), PageItem(.button, "Travel dates Sat 23 Jan 2027 - Sat 30 Jan 2027")]) == 1, "a question that mentions a field is not that field")
    let stay = [PageItem(.field, "Check-in", value: "9 February 2027"), PageItem(.field, "Check-out")]
    check(Form.onPage("set the check out to the 12th", stay, today: today)?.first?.on == "12 February 2027" && Form.onPage("set the check out to the 3rd", stay, today: today)?.first?.on == "3 March 2027", "the way back is counted from the day you leave")
    check(!Form.isTravel(article) && Form.isTravel(f) && Form.isTravel(otherSite), "a travel page is told apart from an article")

    func c(_ n: String, _ v: String) -> VoiceCommand { VoiceCommand(.change, name: n, on: v) }
    let search = VoiceCommand(.click, name: "search", on: "form")
    let spoken: [(String, [VoiceCommand]?)] = [
        ("Change the departure date to the 10th of January", [c("departure date", "10 January 2027")]), ("can you change my departure date to January 10th please", [c("departure date", "10 January 2027")]),
        ("set the return date to the 15th", [c("return date", "15 January 2027")]), ("change the departure date from the 5th to the 10th of January", [c("departure date", "10 January 2027")]),
        ("change the departure date", [c("departure date", "")]), ("make the departure a day later", [c("departure date", "6 January 2027")]),
        ("I want to leave on the tenth instead", [c("departure date", "10 January 2027")]), ("departing tomorrow and returning next Friday", [c("departure date", "26 December 2026"), c("return date", "1 January 2027")]),
        ("fly from Dubai to Mumbai on the 5th of January", [c("from", "Dubai"), c("to", "Mumbai"), c("departure date", "5 January 2027")]),
        ("find me flights from Dubai to New York on January 5th returning on the 12th in business class for two adults", [c("from", "Dubai"), c("to", "New York"), c("departure date", "5 January 2027"), c("return date", "12 January 2027"), c("class", "business"), c("adults", "2"), search]),
        ("make it one way", [c("trip type", "one way")]), ("make it business class", [c("class", "business")]), ("two passengers", [c("adults", "2")]), ("add another passenger", [c("adults", "+1")]), ("remove a child", [c("children", "-1")]),
        ("change the destination to Goa", [c("to", "Goa")]), ("change the origin to Abu Dhabi", [c("from", "Abu Dhabi")]), ("change where I'm flying to to Paris", nil), ("type London in the destination box", [c("to", "London")]), ("set the cabin class to premium economy", [c("class", "premium economy")]),
        ("turn on nonstop only", [c("nonstop only", "on")]), ("show me the cheapest ones", [VoiceCommand(.click, name: "Cheapest")]), ("search for flights to Goa", [c("to", "Goa"), search]),
        // Not about the page, even here.
        ("scroll down to the bottom of the page", nil), ("go back to the top", nil), ("what time is it in Dubai", nil), ("he flies from Dubai to Mumbai", nil), ("minimise this window", nil), ("switch to the left screen", nil), ("go to YouTube", nil), ("turn the volume down", nil), ("close this tab", nil), ("play the first video", nil), ("open the second result", nil), ("go to the next desktop", nil)]
    let bad = spoken.filter { s in
        let got = Form.onPage(s.0, f, today: today) ?? Form.spoken(s.0).map { [$0] }
        return s.0.contains("where I'm") ? got?.first?.name != "to" || got?.first?.on != "Paris" : got.map { plan in plan.map { p in p.action == .change ? VoiceCommand(.change, name: p.name, on: p.on == "" ? "" : p.on) : p } } != s.1
    }
    check(bad.isEmpty, "requests about the page are understood (\(spoken.count)) \(bad.map { b in "\n     \(b.0) -> \((Form.onPage(b.0, f, today: today) ?? Form.spoken(b.0).map { [$0] })?.map { "\($0.action) \($0.name)=\($0.on)" } ?? [])" }.joined())")
    let plain = ["change the departure date to the 5th", "from Dubai to Mumbai", "make it business class", "leave on the tenth", "two passengers"].filter { Form.onPage($0, article, today: today) != nil }
    check(plain.isEmpty, "the same words mean nothing special on a page without such fields \(plain)")
    let still: [(String, VoiceCommand.Action)] = [("search for jazz", .search), ("open YouTube", .open), ("scroll down", .scrollDown), ("write a note about my trip from Dubai to Mumbai", .note), ("make this full screen", .enlarge), ("play Despacito", .play), ("switch to Chrome", .open), ("switch to the laptop screen", .screen), ("go to my laptop screen", .screen), ("next desktop", .nextDesktop), ("click on Explore", .click), ("who won the Dubai marathon in January", .question), ("volume down", .quieter)]
    let lostCommands = still.filter { VoiceCommand.direct($0.0, apps: ["Safari", "Google Chrome"], page: f)?.first?.action != $0.1 }
    check(lostCommands.isEmpty, "everything else still works while a form is open \(lostCommands.map { "\($0.0) -> \(VoiceCommand.direct($0.0, apps: ["Safari", "Google Chrome"], page: f)?.map(\.action.rawValue) ?? [])" })")

    func month(_ y: Int, _ m: Int, from: Int = 1) -> [PageItem] { (from...28).map { PageItem(.button, "\($0)", under: "\(["", "January", "February", "March"][m]) \(y)") } }
    let calendar = [PageItem(.button, "Previous month")] + month(2027, 1) + month(2027, 2) + [PageItem(.button, "Next month")]
    check(Form.toward(Day(2027, 2, 3), in: calendar, today: today) == .press(1 + 28 + 2) && Form.toward(Day(2027, 5, 3), in: calendar, today: today) == .later(calendar.count - 1) && Form.toward(Day(2026, 12, 30), in: calendar, today: today) == .earlier(0) && Form.toward(Day(2027, 5, 3), in: f, today: today) == .none, "a calendar is paged to the right month")
    let classes = ["Economy", "Premium economy", "Business", "First"].map { PageItem(.option, $0) }
    check(Form.option("economy", in: classes, among: [0, 1, 2, 3]) == 0 && Form.option("premium economy", in: classes, among: [0, 1, 2, 3]) == 1 && Form.option("business class", in: classes, among: [0, 1, 2, 3]) == 2 && Form.option("cargo", in: classes, among: [0, 1, 2, 3]) == nil, "the right choice in a list, and none if there is no such choice")
    let places = ["Genova City Airport (GOA)", "Goa, India", "Goa International Airport (GOI)", "Goalpara"].map { PageItem(.option, $0) }
    check(Form.suggestion("Goa", in: places, among: [0, 1, 2, 3]) == 1, "a place is chosen by its name before its airport code")
    let delhi = ["New Delhi, India", "Delhi, New York, USA"].map { PageItem(.option, $0) }
    check(Form.suggestion("Delhi", in: delhi, among: [0, 1]) == 0, "of two places with that name the page's first guess counts")
    check(Form.holds(f[8], "", day: Day(2027, 1, 5)) && !Form.holds(f[8], "", day: Day(2027, 1, 6)) && Form.holds(f[5], "hyderabad", day: nil), "a change is only reported when the field shows it")
}

/// What the on-device model makes of requests that no rule covers, with the page's controls to choose from.
@available(macOS 26, *)
func checkPage() async {
    let filters = flightsPage + [PageItem(.button, "Stops", opens: true), PageItem(.button, "Airlines", opens: true), PageItem(.button, "Bags", opens: true), PageItem(.button, "Price", opens: true), PageItem(.button, "Times", opens: true), PageItem(.button, "Duration", opens: true),
        PageItem(.toggle, "Track prices", on: false), PageItem(.button, "Date grid"), PageItem(.button, "Price graph"), PageItem(.toggle, "Best", on: true), PageItem(.link, "Sign in", url: "https://x/s"), PageItem(.button, "Main menu"), PageItem(.button, "Book now")]
    let want: [(String, String)] = [
        ("I'd rather not change planes", "nonstop|stops"), ("sort by the lowest fare", "cheapest|price"), ("only show me Emirates", "airlines"), ("let me know when it gets cheaper", "track prices|none"), ("show me prices on other days", "date grid|price graph"), ("open the baggage options", "bags"),
        ("add a carry-on bag", "bags"), ("show me the graph of prices", "price graph"), ("log me in", "sign in"), ("limit it to morning departures", "times"), ("I don't want a layover", "nonstop|stops"), ("swap the cities around", "none|swap"), ("make the trip shorter", "duration|none"), ("change how many people are travelling", "passenger"), ("I want to sit in a better class", "class"),
        ("I told him the meeting went well yesterday", "none"), ("make sure you call mum", "none"), ("can you believe this weather", "none"), ("give me a second", "none"), ("I need a coffee", "none"), ("let me think about it", "none"), ("I'd like some lunch", "none"), ("book it now", "none"), ("take care of yourself", "none"), ("I'd like to see my sister soon", "none")]
    // Written after the instructions were settled.
    let fresh: [(String, String)] = [("only direct ones please", "nonstop|stops"), ("show the cheap ones first", "cheapest|price"), ("I want to fly with Lufthansa", "airlines"), ("watch the fare for me", "track"), ("open the calendar of prices", "date grid|price"), ("get me signed in", "sign in"), ("pick the departure hours", "times|departure"), ("change my seat class", "class"), ("nothing longer than ten hours", "duration"), ("I want to bring a suitcase", "bags"),
        ("I need to call the office", "none"), ("let me finish this email", "none"), ("I'd like to go home", "none"), ("open the window, it's hot", "none"), ("make me laugh", "none"), ("I want pizza tonight", "none"), ("take the dog out", "none"), ("show Sam the report", "none"), ("I'd prefer tea", "none"), ("reserve it", "none")]
    // Written after the rules for common wishes.
    let last: [(String, String)] = [("filter out anything with a stopover", "nonstop|stops"), ("order them by price", "price|cheapest"), ("I'd like evening flights", "times"), ("put me in a nicer cabin", "class"), ("tell me when the price drops", "track"), ("just IndiGo please", "airlines"), ("I have a big suitcase to take, set that up", "bags"), ("go for the quickest one", "duration"), ("open the price graph", "price graph"), ("I want four tickets", "adults"),
        ("I want a quick lunch", "none"), ("open the fridge", "none"), ("tell me a joke", "none"), ("only if you have time", "none"), ("stop doing that", "none"), ("I'd like a new job", "none"), ("remove your shoes", "none"), ("turn left here", "none"), ("save me a seat", "none"), ("I need more sleep", "none")]
    for (name, want) in [("tuned", want), ("unseen", fresh), ("unseen after rules", last)] { await score(name, want, filters) }
}

@available(macOS 26, *)
private func score(_ set: String, _ want: [(String, String)], _ filters: [PageItem]) async {
    var good = 0, talk = 0, times: [Double] = []
    for (said, ok) in want {
        let t = Date(), rule = Form.onPage(said, filters, today: today)?.first
        var got = rule
        if got == nil { got = try? await VoiceBrain.onPage(said, filters, title: "Flights from Hyderabad to Mumbai") }
        times.append(Date().timeIntervalSince(t))
        let name = got.map { "\($0.name)=\($0.on)".lowercased() } ?? "none", fits = ok.split(separator: "|").contains { name.contains($0) }
        if fits { good += 1; if ok == "none" { talk += 1 } } else { print("MISS \"\(said)\": wanted \(ok), got \(name)") }
    }
    let none = want.filter { $0.1 == "none" }.count
    print("page, \(set): requests \(good - talk) of \(want.count - none), talk ignored \(talk) of \(none); median \(Int(times.sorted()[times.count / 2] * 1000)) ms, slowest \(Int(times.max()! * 1000)) ms")
}
