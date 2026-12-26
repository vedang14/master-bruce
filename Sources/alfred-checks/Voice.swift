import Foundation
import AlfredCore

/// Phrases and what they mean. "a|b" accepts either.
private let tune: [(String, String)] = [
    ("go a bit lower on this page", "scroll_down"), ("show me what's further down", "scroll_down"), ("keep reading", "scroll_down|again"),
    ("take me back up to the top", "scroll_to_top"), ("jump to the end of the page", "scroll_to_bottom"), ("up a little", "scroll_up"),
    ("I want to see the earlier part of this page", "scroll_up"), ("move the page down a lot", "scroll_down"),
    ("can you pull up Slack for me", "open slack"), ("I need my calendar", "open calendar"), ("bring up Spotify", "open spotify"),
    ("let's go to YouTube", "open youtube"), ("switch to Chrome", "open chrome"), ("show me my downloads folder", "open downloads"),
    ("go to the laptop screen", "go_to_screen laptop"), ("switch to the other monitor", "go_to_screen other"),
    ("move over to the left screen", "go_to_screen left"), ("take me to my main monitor", "go_to_screen main"),
    ("I want to work on the screen above", "go_to_screen above"), ("jump to the vertical display", "go_to_screen vertical"),
    ("slide over to the next desktop", "next_desktop"), ("take me back to the desktop I was on before", "previous_desktop"),
    ("get this window out of my way", "minimise"), ("tuck this away", "minimise"), ("hide this for now", "minimise"),
    ("bring that window back", "restore"), ("undo that minimise", "restore"), ("where did my window go, get it back", "restore"),
    ("make this bigger", "enlarge"), ("fill the whole screen with this", "enlarge"),
    ("I'll send you the invoice tomorrow", "not_a_command"), ("what time is the meeting", "question"),
    ("did you open the door for the courier", "not_a_command"), ("the numbers went down last quarter", "not_a_command"),
    ("can you scroll through the deck before the call, Rahul", "not_a_command"), ("delete all my files", "not_a_command"),
    ("let's circle back on this next week", "not_a_command"), ("he said the screen was too big", "not_a_command"),
]
private let unseen: [(String, String)] = [
    ("what comes after this bit", "scroll_down"), ("move down the article", "scroll_down"), ("go lower, quite far", "scroll_down"),
    ("I missed something, go back up a bit", "scroll_up"), ("scroll it upwards", "scroll_up"), ("start of the page please", "scroll_to_top"),
    ("skip to the footer", "scroll_to_bottom"), ("all the way down", "scroll_to_bottom"),
    ("fire up Figma", "open figma"), ("can I get WhatsApp", "open whatsapp"), ("I want to write some code, open Cursor", "open cursor"),
    ("take me to Gmail", "open gmail"), ("start the calculator", "open calculator"), ("could you show me my documents", "open documents"),
    ("system settings please", "open settings"), ("I'd like to listen to something on Spotify", "open spotify"),
    ("send me over to my MacBook's display", "go_to_screen laptop"), ("the big monitor", "go_to_screen main"),
    ("let me work on the one on the right", "go_to_screen right"), ("hop to the display underneath", "go_to_screen below"),
    ("change screens", "go_to_screen other"), ("the tall screen", "go_to_screen vertical"),
    ("go one space over", "next_desktop"), ("swap to the next workspace", "next_desktop"), ("go back one desktop", "previous_desktop"),
    ("I'm done with this one, put it down", "minimise"), ("send this window to the dock", "minimise"), ("clear this off my screen", "minimise"),
    ("get back what I just hid", "restore"), ("reopen the window I minimised", "restore"), ("I need that window again", "restore"),
    ("expand this window", "enlarge"), ("use the entire monitor for this app", "enlarge"),
    ("shall we get lunch at one", "not_a_command"), ("the project is going to slide into January", "not_a_command"),
    ("I told her the window was broken", "not_a_command"), ("write an email to my boss", "not_a_command"),
    ("who won the match yesterday", "question"), ("we need to scale this up next quarter", "not_a_command"),
    ("buy two tickets", "not_a_command"), ("yeah that makes sense", "not_a_command"),
]
/// Several steps, and the actions added in version 0.8.
private let new: [(String, String)] = [
    ("scroll down a bit on the screen that I'm looking at", "scroll_down little"), ("scroll down a little bit on this screen", "scroll_down little"),
    ("can you scroll down on my laptop screen", "scroll_down"), ("scroll up a bit on the page I'm reading", "scroll_up little"),
    ("open Safari and go to YouTube", "open safari + open youtube"), ("minimise this and open Notes", "minimise + open notes"),
    ("go to the left screen and scroll down", "go_to_screen left + scroll_down"), ("search for the weather in Dubai", "search weather dubai"),
    ("look up how to boil an egg", "search egg"), ("google Swift concurrency", "search swift"), ("go back to the page I was on", "back"),
    ("open a new tab and search for shoes", "new_tab + search shoes|search shoes"), ("close this tab", "close_tab"), ("pause the music", "play_pause"),
    ("make it a bit louder", "louder"), ("it's too loud", "quieter"), ("turn off the sound", "mute"),
    ("swipe to the left on that screen", "swipe_left"), ("slide this over to the right", "swipe_right"), ("get out of full screen mode", "leave_full_screen"), ("make the window normal size again", "leave_full_screen"),
    ("I want this app to take up everything", "enlarge"), ("shut this window", "close_window"), ("he paused for a moment", "not_a_command"), ("we talked about it on the way back", "not_a_command"),
]
/// Written before the 0.8 instructions were tried, and not used to change them.
private let newest: [(String, String)] = [
    ("move down slightly on this screen please", "scroll_down little"), ("on the screen in front of me, go further down", "scroll_down"),
    ("start Obsidian then make it full size", "open obsidian + enlarge"), ("jump to the laptop and go to the top of the page", "go_to_screen laptop + scroll_to_top"),
    ("hide this window and show me my downloads", "minimise + open downloads"), ("find a good pizza place in Dubai online", "search pizza"),
    ("what's the capital of Peru, look it up", "question|search peru"), ("previous page", "back"), ("give me a fresh tab", "new_tab"),
    ("get rid of this tab", "close_tab"), ("stop the video", "play_pause"), ("carry on playing", "play_pause"), ("I can barely hear it", "louder"),
    ("lower the volume", "quieter"), ("silence it", "mute"), ("the volume of orders is up this month", "not_a_command"), ("I'll search my bag later", "not_a_command"),
]
/// Written after the instructions were settled, and not used to change them.
/// Questions, notes and searches on one site, version 0.14.
private let ask: [(String, String)] = [
    ("why do cats purr", "question"), ("tell me about the history of Dubai", "question"), ("give me a quick summary of the news on Tesla", "question"), ("is Mars bigger than Earth", "question"),
    ("I'm curious about how vaccines work", "question"), ("any idea who runs Nvidia", "question"), ("search the internet and tell me who won the cricket", "question"), ("convert ten miles to kilometres", "question"),
    ("the population of Japan please", "question"), ("explain compound interest", "question"),
    ("open YouTube and search for jazz piano", "search jazz piano youtube"), ("I'm in the mood for some Adele", "play adele"), ("play the first video", "play 1"), ("could you get the Interstellar trailer playing", "play interstellar"), ("push the log in button", "click log in"), ("let me hear something relaxing", "play relaxing"), ("find me a video about sourdough", "search sourdough youtube"), ("look for running shoes on Amazon", "search running shoes amazon"),
    ("open YouTube and open another tab for the BBC", "open youtube + search bbc|open youtube + open bbc"), ("open another tab", "new_tab"), ("open YouTube", "open youtube"),
    ("write a note saying call the bank on Monday and open the letter", "note call the bank on monday and open the letter"), ("make a note about the benefits of walking", "note walking draft"), ("note down milk, eggs and bread", "note milk, eggs and bread"),
    ("where did my window go", "restore|not_a_command"), ("what comes next on this page", "scroll_down"), ("tell Sam I'm running late", "not_a_command"), ("do you want lunch", "not_a_command"), ("are you coming tonight", "not_a_command"),
]
private let final: [(String, String)] = [
    ("could you move down so I can read the rest", "scroll_down"), ("next bit please", "scroll_down"), ("carry on down", "scroll_down"),
    ("what did it say before this", "scroll_up"), ("back up a touch", "scroll_up"), ("return to the beginning", "scroll_to_top"),
    ("show me the last part of this page", "scroll_to_bottom"), ("zoom down really far", "scroll_down|scroll_to_bottom"),
    ("get Notion up", "open notion"), ("I have to check something in Safari", "open safari"), ("head to LinkedIn", "open linkedin"),
    ("run Terminal", "open terminal"), ("where are my photos, open them", "open photos"), ("give me the pictures folder", "open pictures"),
    ("jump over to Slack", "open slack"), ("back to the MacBook screen", "go_to_screen laptop"), ("focus on the monitor to my left", "go_to_screen left"),
    ("the upper screen please", "go_to_screen above"), ("switch displays", "go_to_screen other"), ("go to my biggest monitor", "go_to_screen main"),
    ("portrait monitor", "go_to_screen vertical"), ("move me to the following space", "next_desktop"), ("return to the last workspace", "previous_desktop"),
    ("put this window away", "minimise"), ("drop this into the dock", "minimise"), ("I don't want to see this app now", "minimise"),
    ("pull that window back up", "restore"), ("un-minimise it", "restore"), ("make it full size", "enlarge"), ("stretch this across the screen", "enlarge"),
    ("are you free on Thursday", "not_a_command"), ("prices are going up again", "not_a_command"), ("she closed the window because of the rain", "not_a_command"),
    ("reply to that message saying yes", "not_a_command"), ("I think the design looks great", "not_a_command"), ("how tall is the Eiffel Tower", "question"),
    ("tell Sam I'm running late", "not_a_command"), ("no no, that's fine", "not_a_command"),
]

@available(macOS 26, *)
func checkVoice(_ set: String) async {
    guard VoiceBrain.isAvailable else { return print("no on-device language model") }
    var times: [Double] = [], score = ["commands": (0, 0), "conversation": (0, 0)]
    for (said, want) in set == "tune" ? tune : set == "unseen" ? unseen : set == "new" ? new : set == "newest" ? newest : set == "ask" ? ask : final {
        let t = Date()
        var got = "error"
        do { let plan = try await VoiceBrain.plan(said)
            got = plan.isEmpty ? "not_a_command" : plan.map { "\($0.action.rawValue) \($0.amount == .normal ? "" : $0.amount.rawValue) \($0.name.lowercased()) \($0.on) \($0.nth.map(String.init) ?? "")" }.joined(separator: " + ") } catch { got = "error \(String(describing: error).prefix(60))" }
        times.append(Date().timeIntervalSince(t))
        let good = want.split(separator: "|").contains { w in w.split(separator: " ").allSatisfy { got.contains($0) } } && got.contains("+") == want.contains("+")
        let kind = want == "not_a_command" ? "conversation" : "commands"
        score[kind]!.0 += good ? 1 : 0
        score[kind]!.1 += 1
        if !good { print("MISS \"\(said)\": wanted \(want), got \(got)") }
    }
    times.sort()
    print("\(set): \(score.sorted { $0.key > $1.key }.map { "\($0.key) \($0.value.0) of \($0.value.1)" }.joined(separator: ", ")); median \(Int(times[times.count / 2] * 1000)) ms, slowest \(Int(times.last! * 1000)) ms")
}

/// Time from the end of a sentence to an answer, with the model loaded while you speak, as in the app.
@available(macOS 26, *)
func timeVoice() async {
    var times: [Double] = []
    for said in ["go a bit lower on this page", "can you pull up Slack for me", "tuck this away", "take me to my main monitor", "next bit please", "I need that window again"] {
        let s = VoiceBrain.prepare()
        try? await Task.sleep(for: .seconds(1.5))
        let t = Date()
        _ = try? await VoiceBrain.understand(said, s)
        times.append(Date().timeIntervalSince(t))
    }
    print("answer after you stop speaking:", times.map { "\(Int($0 * 1000)) ms" }.joined(separator: ", "))
}
