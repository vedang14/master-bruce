import AlfredCore
import Foundation

/// What once went wrong or could have: each line here is a mistake that must not come back.
func checkDoubts() {
    func bad<T>(_ all: [T], _ ok: (T) -> Bool) -> [T] { all.filter { !ok($0) } }
    let apps = ["Safari", "Slack", "Mail", "Notes", "Google Chrome"]
    func first(_ s: String) -> VoiceCommand.Action? { VoiceCommand.direct(s, apps: apps)?.first?.action }

    // MARK: said, but not asked for
    let no = ["don't close it", "please don't quit Slack", "do not close this tab", "close this window, no wait", "don't minimise it", "should I close this window", "did you close the window", "I'll close the window later", "close this window in five minutes", "close this window if it is empty", "never close this", "don't click on Stops"]
    var got = bad(no) { VoiceCommand.isHedged($0) && VoiceCommand.direct($0, apps: apps) == nil }
    check(got.isEmpty, "\"don't close it\", \"should I\" and \"later\" do nothing \(got)")
    got = bad(["close this window", "can you minimise this please", "open Safari", "scroll down a bit", "close it please", "can you close this tab for me", "I want to minimise this window", "show me the desktop", "could you open notes"]) { !VoiceCommand.isHedged($0) }
    check(got.isEmpty, "plain requests are not held back \(got)")
    check(VoiceCommand.mayMean(.open, "where are my photos, open them") && VoiceCommand.mayMean(.scrollDown, "what comes after this bit") && !VoiceCommand.mayMean(.closeWindow, "can I close this window") && !VoiceCommand.mayMean(.open, "did you open Safari") && !VoiceCommand.mayMean(.open, "I have to not open Safari"), "a roundabout wish may open or scroll, never close")
    got = bad(["try to minimise costs", "minimise the risk", "scroll down and delete it", "close the email", "we need to maximise profits and minimise losses"]) { s in !(VoiceCommand.direct(s, apps: apps) ?? []).contains { [.minimise, .scrollDown, .closeApp].contains($0.action) } }
    check(got.isEmpty, "talk that contains a command is left alone \(got)")
    got = bad(["minimise", "minimise this window", "please minimise the screen", "I want you to minimise this", "minimise Chrome"]) { first($0) == .minimise }
    check(got.isEmpty, "minimise still works however it is said \(got)")
    check(first("turn down the screen") == .darker && first("turn the screen down") == .darker && first("turn off the screen") == .screenOff && first("shut down the screen") == .screenOff, "turning the screen down dims it; only off is off")
    check(first("turn the volume up 10") == .louder && first("turn the volume down by 20 percent") == .quieter && VoiceCommand.direct("turn the volume up to 50")?.first?.nth == 50, "volume up 10 is louder, not 10")

    let again: [VoiceCommand] = [.init(.closeTab), .init(.quit), .init(.closeWindow), .init(.change, on: "x"), .init(.key, name: "return"), .init(.menu, name: "Move to Trash"), .init(.lock)]
    check(!again.contains(where: \.isRepeatable) && VoiceCommand(.scrollDown).isRepeatable && VoiceCommand(.key, name: "tab").isRepeatable && !VoiceCommand(.click, name: "Next").goesOn && VoiceCommand(.louder).goesOn, "\"again\" never closes, quits, types or deletes once more")
    let room: [VoiceCommand.Action] = [.open, .search, .play, .click, .change, .key, .quit, .closeWindow, .closeTab, .lock, .menu, .note, .question, .point, .screenOff]
    check(!room.contains { VoiceCommand($0).isHarmless } && [.scrollDown, .mute, .minimise].allSatisfy { VoiceCommand($0).isHarmless }, "a voice from a video can scroll while it dozes, and nothing more")

    // MARK: its name
    let calls: [(String, String?)] = [("Alfred is coming to dinner tonight", nil), ("Alfred was a great king", nil), ("What did Alfred Hitchcock direct", nil), ("Alfred, write a note saying Alfred is great", "write a note saying Alfred is great"), ("Alfred, um. Alfred, open Safari", "open Safari"), ("Alfred open Safari", "open Safari"), ("Alfred, close this", "close this"), ("Alfred Open Safari", "Open Safari"), ("ok Alfred what time is it", "what time is it")]
    let missed = calls.filter { VoiceCommand.afterWakeWord($0.0) != $0.1 }.map { "\($0.0) -> \(VoiceCommand.afterWakeWord($0.0) ?? "nil")" }
    check(missed.isEmpty, "people named Alfred may be talked about \(missed)")

    // MARK: before pressing
    func care(_ l: String, _ k: PageItem.Kind = .button) -> Picker.Care { Picker.care(PageItem(k, l)) }
    got = bad(["Buy now", "Pay $20", "Place your order", "Proceed to checkout", "Continue to payment", "Start subscription", "Buy now with 1-Click", "Confirm transfer", "Send money", "Jetzt kaufen", "Acheter", "Comprar", "购买", "購入する", "Bezahlen", "Donate", "Upgrade now"]) { care($0) == .never }
    check(got.isEmpty, "what costs money is never pressed, in many languages \(got)")
    got = bad(["Send", "Delete", "Löschen", "Envoyer", "Remove", "Merge pull request", "Authorize app", "Publish", "Move to Trash", "Discard draft", "Clear all", "Reset", "Order", "Reply all", "Accept invitation", "Leave group", "Confirm and send", "Cancel subscription", "发送"]) { care($0) == .ask }
    check(got.isEmpty, "what sends, deletes or agrees asks first \(got)")
    got = bad(["Play", "Next", "Skip ad", "Search", "Subscribe", "Show more", "Remove one adult", "Add child", "Close", "Settings", "Sort by price", "Filters", "Back", "Learn more"]) { care($0) == .free }
    got += bad(["How to pay off your mortgage early and still save for the holidays you want"]) { care($0, .link) == .free }
    check(got.isEmpty, "everything else is simply pressed \(got)")
    got = bad(["Password", "Passwort", "Passphrase", "Recovery phrase", "Name on card", "Expiry date", "IBAN", "CVV", "One-time code", "PIN", "MM/YY", "Contraseña", "Card number"]) { Picker.secret($0) }
    got += bad(["Email", "Search", "Where to?", "Departure", "Spinning class", "Promo code", "Name"]) { !Picker.secret($0) }
    check(got.isEmpty, "passwords, codes and cards are known by many names \(got)")
    check(Picker.runsCommands(app: "com.apple.Terminal", field: "") && Picker.runsCommands(app: "x", field: "Terminal 1, zsh") && !Picker.runsCommands(app: "com.apple.Notes", field: "Note") && Picker.sends(app: "com.tinyspeck.slackmacgap", field: "") && !Picker.sends(app: "com.apple.Safari", field: "Search messages"), "Return asks first where it runs or sends something")
    let form = [PageItem(.button, "Confirm"), PageItem(.button, "Confirm transfer"), PageItem(.button, "OK")]
    check(Form.done(form, before: ["Confirm", "OK", "Confirm transfer"]) == nil && Form.done(form, before: ["Confirm transfer"]) == 2 && Form.done([PageItem(.button, "Confirm and pay")], before: []) == nil && Form.done([PageItem(.button, "Done. Search for one-way flights")], before: []) == 0 && Form.submit([PageItem(.button, "Go to payment")]) == nil, "a form is not sent by closing a box in it")

    // MARK: nothing on a page may crash it
    let hostile = ["in 9223372036854775807 weeks", "9999999999999999999999 days later", "٥/١", "15/٠١", "٥ min read", "٥ hours", "$99999999999999999999999999.99", "99999999999999999999th", "99999999999999999999999 mins", "99999999999999999999 hrs 5 min", "0/0", "0000-00-00", "2004-00-00", "\u{0}", "1:99:99 5 views", "$٥", "[" + String(repeating: "9", count: 300) + "]"]
    for s in hostile {
        _ = Day.mentions(s); _ = Day.written(s, under: "January 2027"); _ = Aloud.say(s)
        let v = PageView(title: s, items: [PageItem(.link, s)], tree: PageNode("", (0..<4).map { _ in PageNode("", [PageNode(s, item: 0), PageNode("$" + s), PageNode(s)]) }))
        for q in ["which is the cheapest", "how long is the second one", "how many are under 99999999999999999999999"] { if let p = PageQuestion.parse(q, v) { _ = v.answer(p) } }
    }
    check(true, "absurd numbers, dates and digits from other scripts are survived (\(hostile.count))")
    check(Day.mentions("5 January".replacingOccurrences(of: "5", with: "٥").latinDigits).first?.day.day == 5 && "१२".latinDigits == "12", "digits from other scripts count")
    var t = Date()
    _ = PageView(title: "", items: [], tree: PageNode(String(repeating: "x", count: 20_000)))
    _ = VoiceCommand.direct("play the first video " + String(repeating: "on the page here now ", count: 60), apps: apps)
    _ = VoiceCommand.desk(String(repeating: "please ", count: 200) + "x")
    let slow = Date().timeIntervalSince(t)
    check(slow < 1, "very long text does not hold it up\(slow < 1 ? "" : ": \(slow) s")"); t = Date()

    // MARK: days
    let days: [(String, Day, [Day])] = [
        ("from the 10th to the 12th of January", Day(2026, 12, 5), [Day(2027, 1, 10), Day(2027, 1, 12)]), ("fly 10 to 12 January", Day(2026, 12, 5), [Day(2027, 1, 10), Day(2027, 1, 12)]), ("from the 30th to the 2nd of January", Day(2026, 12, 5), [Day(2026, 12, 30), Day(2027, 1, 2)]),
        ("the tenth of next month", Day(2026, 12, 5), [Day(2027, 1, 10)]), ("on Friday the 8th of January", Day(2026, 12, 5), [Day(2027, 1, 8)]), ("8 January, Friday", Day(2026, 12, 5), [Day(2027, 1, 8)]), ("leave on the 30th", Day(2027, 1, 31), [Day(2027, 3, 30)]), ("the 31st", Day(2027, 2, 1), [Day(2027, 3, 31)]), ("Friday to Sunday", Day(2026, 12, 5), [Day(2026, 12, 11), Day(2026, 12, 6)])]
    let off = days.filter { Day.mentions($0.0, today: $0.1).map(\.day) != $0.2 }
    check(off.isEmpty, "dates are what one would mean, on any day of the year \(off.map { "\($0.0) -> \(Day.mentions($0.0, today: $0.1).map(\.day))" })")
    let trips: [(String, String?)] = [("don't change the departure date to the tenth", nil), ("I don't want business class", nil), ("make it the tenth, no the twelfth", "12 January 2027"), ("change the departure date to the tenth, sorry, the eleventh", "11 January 2027")]
    let astray = trips.filter { Form.onPage($0.0, flightsPage, today: Day(2026, 12, 5))?.first?.on != $0.1 }
    check(astray.isEmpty, "a form is not changed by a no, and the last word counts \(astray.map { "\($0.0) -> \(Form.onPage($0.0, flightsPage, today: Day(2026, 12, 5))?.map(\.on) ?? [])" })")

    // MARK: comparing
    func list(_ rows: [[String]]) -> PageView {
        var items: [PageItem] = []
        let all = rows.map { r -> PageNode in items.append(PageItem(.link, r[0], url: "https://x/\(items.count)")); return PageNode("", [PageNode(r[0], item: items.count - 1)] + r.dropFirst().map { PageNode($0) }) }
        return PageView(title: "Results", items: items, tree: PageNode("", [PageNode("", all)]))
    }
    func ask(_ q: String, _ v: PageView) -> String { PageQuestion.parse(q, v).flatMap { v.answer($0)?.text } ?? "nothing" }
    let goods = [(["Regular price $80.00", "Sale price $30.00"], "$50.00"), (["$80.00", "$30.00"], "$50.00"), (["Shipping $4.99", "$90.00"], "$50.00")]
    let shops = goods.enumerated().map { n, g in ask("which is the cheapest", list([["Walnut desk organiser tray"] + g.0 + ["4.5 out of 5"], ["Copper wall lamp with shade", g.1, "4.1 out of 5"], ["Linen storage basket large", "$70.00", "4.0 out of 5"]])) }
    check(shops[0].contains("Walnut") && shops[0].contains("30") && shops[1].contains("Walnut") && shops[2].contains("Copper"), "the price now counts, not the one before or for delivery \(shops)")
    let mixed = ask("which is the cheapest", list([["Walnut desk organiser tray", "$50", "4.5 out of 5"], ["Copper wall lamp with shade", "€45", "4.1 out of 5"], ["Linen storage basket large", "₹2,000", "4.0 out of 5"]]))
    check(mixed.contains("different currencies"), "different currencies are not compared (\(mixed))")
    let homes = ask("which is the cheapest", list([["Cottage by the old mill pond", "$1.2M", "4.5 out of 5"], ["Flat above the corner bakery", "$450K", "4.1 out of 5"], ["House with the blue front door", "$700K", "4.0 out of 5"]]))
    check(homes.contains("Flat") && homes.contains("450,000"), "$450K is less than $1.2M (\(homes))")
    let money: [(String, String)] = [("1 299,00 €", "1,299 euros"), ("CHF 1'299.00", "1,299 francs"), ("₹85 Lakh", "8,500,000 rupees"), ("₹1.2 Cr", "12,000,000 rupees")]
    let paid = money.filter { m in !ask("which is the cheapest", list([["Walnut desk organiser tray", m.0, "4.5 out of 5"], ["Copper wall lamp with shade", m.0, "4.1 out of 5"], ["Linen storage basket large", m.0, "4.0 out of 5"]])).contains(m.1) }
    check(paid.isEmpty, "prices as other countries write them \(paid.map(\.0))")
    let flights = list([["Northwind", "10:00 PM – 11:30 PM+1", "1 d 4 h", "Nonstop", "$455"], ["Kitefly", "9:00 AM – 2:00 PM", "5 hr 0 min", "1 stop", "$431"], ["Paper Plane", "1:00 AM – 5:30 AM", "4 hr 30 min", "Nonstop", "$520"]])
    let air = [("what's the fastest", "Paper Plane"), ("when does the first one land", "the next day"), ("what's the cheapest without Kitefly", "Northwind"), ("which flights are under 500 and take less than 6 hours", "Kitefly")].filter { !ask($0.0, flights).contains($0.1) }
    check(air.isEmpty, "days, \"+1\", \"without\" and two limits at once \(air.map { "\($0.0) -> \(ask($0.0, flights))" })")
    func table(_ column: String, _ cells: [String]) -> PageView { PageView(title: "T", items: [], tree: PageNode("", [PageNode("", [PageNode("Name"), PageNode("Rank"), PageNode(column)])] + zip(["Alpha", "Beta", "Gamma"], cells).enumerated().map { PageNode("", [PageNode($0.element.0), PageNode("\($0.offset + 1)"), PageNode($0.element.1)]) })) }
    let tops = [("revenue", ["$900m", "$1.2bn", "$40m"], "Beta"), ("height", ["8,611[12]", "8,849[1]", "8,586[3]"], "Beta"), ("difference", ["−12", "+7", "+3"], "Beta")].filter { !ask("who has the highest \($0.0)", table($0.0, $0.1)).contains($0.2) }
    check(tops.isEmpty, "footnotes, minus signs and billions in tables \(tops.map { "\($0.0): \(ask("who has the highest \($0.0)", table($0.0, $0.1)))" })")

    // MARK: other keyboards. Positions on an American one: A 0, Z 6, Q 12, W 13, Y 16, [ 33, Return 36.
    let french = Keyboard.named("com.apple.keylayout.French"), german = Keyboard.named("com.apple.keylayout.German"), us = Keyboard.named("com.apple.keylayout.US")
    if let french, let german, let us {
        check(Keyboard.code(0, layout: french) == 12 && Keyboard.code(6, layout: french) == 13 && Keyboard.code(6, layout: german) == 16 && Keyboard.code(33, layout: german) == nil
            && (0..<128).allSatisfy { Keyboard.code($0, layout: us) == $0 } && Keyboard.code(36, layout: french) == 36, "on a French keyboard \"select all\" does not quit the app")
    } else { print("info  no other keyboard layouts on this Mac to check") }
}
