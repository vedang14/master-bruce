import AlfredCore

/// What you say instead of using the mouse, and what it must come to: "action name on nth".
private let phrases: [(String, String)] = [
    ("turn off the screen", "screen_off"), ("Turn off my screen.", "screen_off"), ("can you switch off the display please", "screen_off"), ("turn the screen off", "screen_off"), ("turn off all the screens", "screen_off"), ("shut off the monitor", "screen_off"), ("screen off", "screen_off"), ("put the screen to sleep", "screen_off"), ("turn off the laptop screen", "screen_off"),
    ("lock my mac", "lock"), ("lock the screen", "lock"), ("lock", "lock"), ("lock it", "lock"), ("please lock my computer now", "lock"), ("lock this screen", "lock"),
    ("put the mac to sleep", "sleep"), ("take a screenshot", "screenshot"), ("screenshot this", "screenshot"), ("show the desktop", "show_desktop"), ("mission control", "all_windows"), ("show me all my open windows", "all_windows"), ("show all windows", "all_windows"),
    ("make the screen brighter", "brighter"), ("turn the brightness down", "darker"), ("dim the screen", "darker"), ("set the volume to 40", "volume 40"), ("volume to thirty percent", "volume 30"), ("turn the volume down to 20%", "volume 20"),
    ("show numbers", "numbers"), ("show me the numbers", "numbers"), ("what can I click here", "numbers"), ("number everything", "numbers"), ("hide the numbers", "hide_numbers"),
    ("right click on the report", "point the report right|point report right"), ("double click budget", "point budget double"), ("right click", "point right"), ("right click this", "point right"), ("hover over Products", "point products hover"), ("double-click on number 12", "point double 12"), ("right click the third file", "point third right|point right"),
    ("move this window to the left", "place left"), ("put this window on the right half", "place right"), ("move this to the laptop", "place laptop screen"), ("move this window to the other screen", "place other screen"), ("send this to the left screen", "place left screen"), ("put it in the top left corner", "place top left"), ("centre this window", "place centre"), ("put these windows side by side", "place side by side"), ("move it to the big monitor", "place main screen"),
    ("close this window", "close_window"), ("close the window", "close_window"), ("Close window.", "close_window"), ("shut this window", "close_window"), ("close this", "close_window either"), ("close it", "close_window either"), ("close this tab", "close_tab"), ("close the tab", "close_tab"),
    ("quit Slack", "quit slack"), ("close Slack", "close_app slack"), ("close the Notes app", "close_app notes"), ("quit this app", "quit"), ("close Chrome", "close_app google chrome"), ("close the Safari window", "close_app safari"), ("quit Google Chrome completely", "quit google chrome"),
    ("press enter", "key return"), ("hit escape", "key escape"), ("press tab twice", "key tab 2"), ("press the down arrow three times", "key down 3"), ("press command shift t", "key t command+shift"), ("press command S", "key s command"), ("press the space bar", "key space"),
    ("go to the third tab", "key 3 command"), ("tab two", "key 2 command"), ("next window", "key ` command"),
    ("copy", "menu copy"), ("copy this", "menu copy"), ("paste it here", "menu paste"), ("undo", "menu undo"), ("undo that", "menu undo"), ("select all", "menu select all"), ("save the document", "menu save"), ("refresh the page", "menu reload"), ("zoom in", "menu zoom in"), ("make the text bigger", "menu zoom in"), ("next tab", "menu next tab"), ("reopen the last tab", "menu reopen closed tab"), ("open a new window", "menu new window"), ("make it bold", "menu bold"),
    ("select all and copy it", "menu select all + menu copy"), ("type hello there and press enter", "change hello there + key return"), ("copy this and open Notes", "menu copy + open notes"), ("close this window and lock the screen", "close_window + lock"),
    // as before
    ("minimise this", "minimise"), ("full screen", "enlarge"), ("click Subscribe", "click subscribe"), ("press the log in button", "click log in button"), ("open Safari", "open safari"), ("undo that minimise", ""), ("search for locks on Amazon", "search locks amazon"), ("type hello in the email field", "change email hello"), ("play the second video", "play 2"), ("scroll down and press enter", "scroll_down + key return"),
]
/// Said in the room, or meant for something else.
private let talk = ["did you lock the door", "lock the door please", "I need to turn off the lights", "turn off the oven", "we should close the deal this week", "the screen was off all day", "can you save me a seat", "save the date", "copy that, thanks Rahul", "press on with the plan", "she turned off the screen", "I'll paste it in the doc later", "put it on the table", "move it to Thursday", "leave it on the left", "quit smoking", "close the door", "print is dead", "he pressed enter twice", "the volume is up 40 percent", "move this meeting to Friday", "hit me up later", "that's all from the left side", "I quit my job", "let's sleep on it", "put that on the list", "cut the budget", "shut up", "send this to Priya", "number of people", "show me the numbers for Q3", "zoom call at five", "find the page I liked"]

func checkDesk(_ check: (Bool, String) -> Void) {
    let apps = ["Safari", "Google Chrome", "Slack", "Notes", "Mail", "Finder", "Calendar"]
    func written(_ plan: [VoiceCommand]?) -> String { (plan ?? []).map { c in ([c.action.rawValue, c.name.lowercased(), c.action == .menu ? "" : c.on, c.nth.map(String.init) ?? ""].filter { !$0.isEmpty }).joined(separator: " ") }.joined(separator: " + ") }
    let wrong = phrases.compactMap { said, want -> String? in
        let got = written(VoiceCommand.direct(said, apps: apps))
        return want.split(separator: "|", omittingEmptySubsequences: false).contains { $0 == got } ? nil : "“\(said)”: \(got.isEmpty ? "nothing" : got)"
    }
    check(wrong.isEmpty, "\(phrases.count - wrong.count) of \(phrases.count) things done without the mouse are understood \(wrong)")
    let taken = talk.filter { !(VoiceCommand.desk($0, apps: apps) ?? []).isEmpty }
    check(taken.isEmpty, "\(talk.count - taken.count) of \(talk.count) bits of talk about locks, screens and copies do nothing \(taken)")
    let numbers: [(String, Int?)] = [("14", 14), ("fourteen", 14), ("click 7", 7), ("number twenty three", 23), ("click on number 103", 103), ("a hundred and five", 105), ("two", 2), ("to", 2), ("for", 4), ("click for", 4), ("the 12", 12), ("okay, thirty", 30), ("scroll down", nil), ("open Safari", nil), ("twenty thirty", nil), ("I have two dogs", nil), ("no", nil)]
    let off = numbers.filter { VoiceCommand.marked($0.0)?.nth != $0.1 }.map(\.0)
    check(off.isEmpty && VoiceCommand.marked("right click 9") == VoiceCommand(.point, on: "right", nth: 9), "numbers on the screen are understood, other words are not \(off)")
    check(["yes", "yeah do it", "Yes please.", "go ahead", "sure"].allSatisfy(VoiceCommand.consents) && !["yes but not now", "yesterday", "I guess", "no", "sure thing I told him", "okay", ""].contains(where: VoiceCommand.consents), "only a clear yes is a yes")
    check(["no", "don't", "leave it", "no thanks", "never mind"].allSatisfy(VoiceCommand.refuses) && !["yes", "now", "open notes"].contains(where: VoiceCommand.refuses), "no means no")
    check(["Buy now", "Pay $20", "Place order", "Book flight", "Checkout"].allSatisfy(Picker.costs) && !["Send", "Delete", "Save"].contains(where: Picker.costs), "what costs money is never pressed, even after a yes")
    check(["Move to Trash", "Empty Bin…", "Force Quit…", "Delete", "Clear History…"].allSatisfy(Picker.loses) && !["Export as PDF…", "Copy", "New Window", "Bold"].contains(where: Picker.loses), "menu items that lose something ask first")
    check(VoiceCommand.menuWords("choose Export as PDF from the File menu, please") == ["export", "as", "pdf"] && VoiceCommand.menuWords("merge all windows") == ["merge", "all", "windows"], "menu items by name")
    let calls: [(String, String?)] = [("Alfred, lock the screen", "lock the screen"), ("Hey Alfred, scroll down", "scroll down"), ("Alfred", ""), ("Alfredo, open Safari", "open Safari"), ("so I said yes. Alfred, go left", "go left"), ("I met Alfred yesterday", nil), ("I had lunch with Alfred today", nil), ("Alfred's car is red", nil), ("we had fettuccine alfredo", nil), ("tell Alfred I said hi", nil), ("open Safari", nil)]
    let missed = calls.filter { VoiceCommand.afterWakeWord($0.0) != $0.1 }.map(\.0)
    check(missed.isEmpty, "it answers to Alfred, and not when you talk about one \(missed)")
}
