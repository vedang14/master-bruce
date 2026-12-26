import Foundation
import AlfredCore

func loadPage(_ file: String) -> PageCopy? { (try? Data(contentsOf: URL(fileURLWithPath: file))).flatMap { try? JSONDecoder().decode(PageCopy.self, from: $0) } }

/// `alfred-checks read PAGE.json`: what Alfred makes of a page saved with `--test page PID PAGE.json`.
func showPage(_ file: String) {
    guard let p = loadPage(file) else { return print("cannot read \(file)") }
    let t = Date(), v = p.view
    print("\(v.title): \(v.entries.count) entries, \(v.tables.count) tables, \(v.pieces.count) pieces, \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    for e in v.entries.prefix(6) { print("  *", e.title, "| press:", e.item.map { v.items[$0].label.prefix(40) } ?? "-", "|", e.shown.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: " ")) }
    for t in v.tables.prefix(3) { print("  #", t.columns, t.rows.first ?? []) }
}

/// `alfred-checks ask PAGE.json QUESTION...`: one after the other, as in a conversation.
@available(macOS 26, *)
func askPage(_ file: String, _ questions: [String]) async {
    guard let p = loadPage(file) else { return print("cannot read \(file)") }
    let v = p.view
    var talk: PageTalk?
    for said in questions {
        let t = Date()
        guard let q = PageQuestion.parse(said, v, talk) else { print("  \(said) -> not about this page"); continue }
        var how = "exact", a = v.answer(q, talk)
        if a == nil { how = "model"; do { a = try await (q.kind == .about ? VoiceBrain.sum(v) : VoiceBrain.read(said, v, entry: v.entry(for: q, talk))).map { PageAnswer(text: $0) } } catch { print("      error:", "\(error)".prefix(200)) } }
        print("  \(said) -> \(a?.text ?? (q.here ? "(not on the page)" : "(asks the web)")) [\(how)\(q.opens ? ", opens" : "")\(q.here ? "" : ", maybe"), \(Int(Date().timeIntervalSince(t) * 1000)) ms]")
        if let a { talk = talk ?? PageTalk(); talk!.said(q, a.entry, page: "", now: 0) }
    }
}

/// `alfred-checks pieces PAGE.json QUESTION`: what the language model gets to read.
func showPieces(_ file: String, _ question: String) {
    guard let v = loadPage(file)?.view else { return }
    for p in question.isEmpty ? v.pieces : v.passages(for: question) { print("-", p.prefix(260)) }
}

/// What one asks about a page, in order, and what the answer must contain. Null: that is no question about the page.
/// `free` is for the on-device model, "|" between answers that would all be right, "-" for what the page does not say.
struct Talks: Decodable {
    struct Talk: Decodable { let page: String, says: [[String?]] }
    var sizes: [String: Int], talks: [Talk], free: [Talk]?
}

/// The invented pages that come with the project; and, only on the Mac of whoever saved them, real ones. Those stay out of it:
/// they belong to others.
let checksFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Checks")
let ownChecks = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Alfred/Checks")
func talks(in folder: URL) -> Talks? { (try? Data(contentsOf: folder.appendingPathComponent("talks.json"))).flatMap { try? JSONDecoder().decode(Talks.self, from: $0) } }

func checkTalks(in folder: URL, _ kind: String) {
    guard let all = talks(in: folder) else { if folder == checksFolder { check(false, "Checks/talks.json can be read") }; return }
    var pages: [String: PageView] = [:]
    for name in Set(all.talks.map(\.page) + all.sizes.keys) { pages[name] = loadPage(folder.appendingPathComponent("pages/\(name).json").path)?.view ?? PageView(title: "", items: [], tree: PageNode()) }
    let odd = all.sizes.filter { pages[$0.key]!.entries.count != $0.value }
    check(odd.isEmpty, "the list on \(kind) page is found \(odd.keys.map { "\($0): \(pages[$0]!.entries.count)" })")
    var wrong: [String] = [], n = 0
    for t in all.talks {
        var talk: PageTalk?
        let v = pages[t.page]!
        for line in t.says {
            guard let said = line[0] else { continue }
            n += 1
            let want = line.count > 1 ? line[1] : nil, q = PageQuestion.parse(said, v, talk), a = q.flatMap { v.answer($0, talk) }
            if want == nil ? q != nil : a?.text.contains(want!) != true { wrong.append("\n     \(t.page): \(said) -> \(a?.text ?? (q == nil ? "not about the page" : "left to the model"))") }
            if let q, let a { talk = talk ?? PageTalk(); talk!.said(q, a.entry, page: "", now: 0) }
        }
    }
    check(wrong.isEmpty, "questions about \(kind) page are answered exactly (\(n)) \(wrong.joined())")
}

func checkReading() {
    checkTalks(in: checksFolder, "an invented")
    checkTalks(in: ownChecks, "a real")
    func page(_ n: String) -> PageView { loadPage(checksFolder.appendingPathComponent("pages/\(n).json").path)?.view ?? PageView(title: "", items: [], tree: PageNode()) }
    let f = page("flights")
    var after = PageTalk()
    if let q = PageQuestion.parse("which is cheapest", f), let a = f.answer(q) { after.said(q, a.entry, page: "", now: 0) }
    let opens = ["open the cheapest one", "select the fastest nonstop flight", "take the second cheapest", "open it", "choose that one"].filter { PageQuestion.parse($0, f, after)?.opens != true }
    check(opens.isEmpty, "\"open the cheapest one\" and \"open it\" are understood \(opens)")
    let other = ["who is the prime minister of India", "what's the cheapest way to get to Paris", "how tall is the Eiffel Tower", "what's the weather like in Paris", "what time is it", "what's on my calendar", "how do vaccines work", "what's the fastest car in the world", "scroll down", "open YouTube", "go back", "play the first video", "open the second result", "change the departure date to the tenth", "show me the cheapest ones", "make it business class", "I want nonstop flights", "search for flights to Goa", "pause", "the flight was cheap", "she said it was the cheapest", "I told him it leaves at nine", "yeah that makes sense", "close this tab", "write a note about the cheapest flight"]
        .filter { PageQuestion.parse($0, f, after) != nil }
    check(other.isEmpty, "other questions, commands and talk are left alone on such a page \(other)")
    let mine = ["which of these is best", "does this include baggage", "how did she die", "what are the bag fees", "is it refundable", "what does this page say about delays"].filter { PageQuestion.parse($0, f)?.here != true && $0 != "how did she die" }
    check(mine.isEmpty && PageQuestion.parse("how did she die", page("article"))?.here != false, "what only makes sense here never goes online \(mine)")

    let bare = PageView(title: "Flights", items: f.items, tree: PageNode("", [PageNode("Loading results"), PageNode("Dubai to Mumbai")]))
    check(PageQuestion.parse("what's the cheapest one now", bare)?.here == true && PageQuestion.parse("what's the fastest animal", bare) == nil, "a list that is still loading does not send the question online")

    let aloud: [(String, String)] = [("The cheapest is IndiGo at 36,288 rupees, 1 stop, leaving at 4:30 AM.", "The cheapest is IndiGo at about thirty six thousand three hundred rupees, one stop, leaving at four thirty a m."), ("$24.99", "twenty four dollars ninety nine"), ("€5", "five euros"), ("It opened in 2010.", "It opened in twenty ten."), ("Rated 8.7 out of 10", "Rated eight point seven out of ten"),
        ("AED 1,250", "one thousand two hundred fifty dirhams"), ("1 hr 15 min", "one hour fifteen"), ("828 m (2,717 ft)", "eight hundred twenty eight metres"), ("at 9:05 PM", "at nine oh five p m"), ("US$1.5 billion", "one point five billion dollars"), ("50% off", "fifty percent off"), ("the 21st", "the twenty first"), ("1867-11-07", "seven November eighteen sixty seven"), ("no numbers", "no numbers"), ("17:45", "five forty five p m"), ("140.7k stars", "one hundred forty point seven thousand stars"), ("1.2 km away", "one point two kilometres away")]
    let badly = aloud.filter { Aloud.say($0.0) != $0.1 }
    check(badly.isEmpty, "numbers are said as words \(badly.map { "\n     \($0.0) -> \(Aloud.say($0.0))" }.joined())")

    let apps = ["Safari", "Google Chrome", "Notes", "Slack"]
    let runs: [(String, [VoiceCommand.Action])] = [("scroll down minimise this", [.scrollDown, .minimise]), ("open Slack scroll down", [.open, .scrollDown]), ("go back scroll down a bit", [.back, .scrollDown]), ("scroll down. Open Notes.", [.open]), ("pause the video minimise this window", [.playPause, .minimise]), ("scroll down more", [.scrollDown]), ("scroll down a little bit", [.scrollDown]), ("open Notes", [.open]), ("open a new tab", [.newTab]), ("go to the next desktop", [.nextDesktop]), ("make it full screen", [.enlarge]), ("scroll up and open Slack", [.scrollUp, .open])]
    let lost = runs.filter { r in let got = VoiceCommand.direct(r.0, apps: apps)?.map(\.action); return r.0.contains(". ") ? got != [.scrollDown, .open] : got != r.1 }
    check(lost.isEmpty, "two requests in one breath are both done, and one stays one \(lost.map { "\($0.0) -> \(VoiceCommand.direct($0.0, apps: apps)?.map(\.action.rawValue) ?? [])" })")
}

/// Free wording, answered by the on-device model from the page. "-": the page does not say, so it must not answer.
/// Written before the answers were seen, and not used to change the instructions.
@available(macOS 26, *)
func checkFree() async {
    let sets = [checksFolder, ownChecks].flatMap { folder in (talks(in: folder)?.free ?? []).map { (folder, $0) } }
    var right = 0, wrong = 0, silent = 0, kept = 0, unanswerable = 0, answerable = 0, times: [Double] = []
    for (folder, talk) in sets {
        let name = talk.page
        guard let v = loadPage(folder.appendingPathComponent("pages/\(name).json").path)?.view else { print("no page \(name)"); continue }
        for line in talk.says {
            guard line.count == 2, let said = line[0], let want = line[1] else { continue }
            guard let q = PageQuestion.parse(said, v) else { answerable += 1; silent += 1; print("NOT ASKED \(name): \(said)"); continue }
            let t = Date()
            var a = v.answer(q)?.text
            if a == nil { a = try? await VoiceBrain.read(said, v, entry: v.entry(for: q, nil)) }
            times.append(Date().timeIntervalSince(t))
            if want == "-" { unanswerable += 1; if a == nil { kept += 1 } else { print("MADE UP \(name): \(said) -> \(a!)") }; continue }
            answerable += 1
            if let a { if want.split(separator: "|").contains(where: { a.localizedCaseInsensitiveContains($0) }) { right += 1 } else { wrong += 1; print("WRONG \(name): \(said) -> \(a)") } } else { silent += 1; print("NO ANSWER \(name): \(said)") }
        }
    }
    times.sort()
    print("free questions: \(right) of \(answerable) right, \(wrong) wrong, \(silent) without an answer; \(kept) of \(unanswerable) unanswerable ones not answered; median \(Int(times[times.count / 2] * 1000)) ms, slowest \(Int(times.last! * 1000)) ms")
}
