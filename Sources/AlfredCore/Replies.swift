import Foundation

/// Which recorded reply fits what happened. The recordings are made from Voice/lines.py.
public enum Replies {
    private static let results: [(starts: String, key: String)] = [
        ("Minimised", "minimised"), ("Brought back", "back"), ("Full screen", "full"), ("Already full screen", "already full"),
        ("Left full screen", "left full"), ("Enlarged", "larger"), ("Closed", "closed"),
        ("No window here", "no window"), ("This window can't be minimised", "won't minimise"), ("This window can't get larger", "won't grow"),
        ("It isn't in full screen", "not full"), ("It won't leave full screen", "won't leave"), ("No window to close", "nothing to close"),
        ("This window can't be closed", "won't close"), ("Nothing is minimised", "nothing back"), ("There is no such screen", "no screen"),
        ("No screen", "no screen"), ("Nothing to scroll", "no scroll"), ("This is the last desktop", "last"), ("This is the first desktop", "first"),
        ("There is only one desktop", "only"), ("Only one desktop", "only"), ("The desktop did not move", "didn't move"), ("I can't find", "not found"),
        ("Search for what", "search what"), ("Still busy", "busy"), ("Allow Master Bruce", "permission"), ("No answer", "no answer"), ("Answers are off", "answers off"), ("Which video", "which video"), ("Change it to what", "to what"), ("That day can't be chosen", "not that day"), ("There's no ", "not here"), ("I don't see", "not here"), ("Better typed by hand", "by hand"), ("Can't see that here", "not here"), ("No video found", "no video"), ("Better pressed by hand", "by hand"), ("Allow the browser", "failed"), ("I can't do that", "unknown"), ("Shall I press", "sure"), ("It's asking you", "asks"), ("The tab did not close", "won't close"), ("There's only one window", "failed"),
    ]

    /// Nil when there is nothing worth saying.
    public static func key(_ action: VoiceCommand.Action, _ result: String, worked: Bool, has: (String) -> Bool = { _ in true }) -> String? {
        let r = result.replacingOccurrences(of: "’", with: "'")
        let known = results.first { r.hasPrefix($0.starts) }?.key
        guard worked else { return known ?? "failed" }
        switch action {
        case .open:
            let name = "open " + (r.hasPrefix("Opened ") ? String(r.dropFirst(7)) : r).lowercased()
            return has(name) ? name : "opened"
        case .minimise, .restore, .enlarge, .shrink: return known
        case .closeWindow: return r.hasPrefix("Closed") ? "closed" : "tab closed"
        case .closeApp, .quit: return "closed"
        case .numbers: return "number"
        case .search: return result.hasSuffix("on YouTube") ? "videos" : "search"
        case .note: return "noted"
        case .screen: return r == "Laptop" ? "laptop" : "screen"
        case .newTab: return "new tab"
        case .closeTab: return "tab closed"
        // You can see or hear these happen, and you do them often.
        case .mute, .louder, .quieter, .playPause, .scrollDown, .scrollUp, .scrollTop, .scrollBottom, .back, .forward,
             .swipeLeft, .swipeRight, .nextDesktop, .previousDesktop, .again, .question, .play, .click, .change, .none,
             .lock, .screenOff, .sleep, .screenshot, .showDesktop, .allWindows, .brighter, .darker, .volume, .hideNumbers, .point, .place, .key, .menu, .leave: return nil
        }
    }

    /// One sentence for the whole request: what went wrong, else what was done.
    public static func whole(_ keys: [String], worked: Bool) -> String? {
        worked && keys.count > 1 ? "all" : keys.last
    }
}
