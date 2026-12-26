import Foundation

/// Sentences that name an action and do not ask for it. The language model hears "close" and closes; these rules do not.
extension VoiceCommand {
    private static let start = #"^(?:(?:hey|ok|okay|so|and|also|but|um|uh|well|now|please|oh|no|actually|alfred),? )*"#
    private static let verbs = "close|quit|shut|minimi[sz]e|maximi[sz]e|hide|open|click|press|tap|select|choose|pick|delete|send|scroll|swipe|go|play|pause|stop|mute|lock|type|change|set|make|put|move|switch|update|use|search|turn|enlarge|restore|take|touch|add|remove|book"

    /// "Don't close it", "close this window, no wait".
    public static func isNegated(_ said: String) -> Bool {
        let s = said.replacingOccurrences(of: "’", with: "'")
        return matches(start + #"(don't|do not|dont|never|not|you shouldn't|there's no need|no need)\b"#, s)
            || matches("\\b(don't|do not|dont|never|not|didn't|shouldn't|won't|wouldn't|can't|cannot|haven't) (\\w+ ){0,1}(\(verbs))\\b", s)
            || matches(#"\b(no,? wait|wait,? no|never ?mind|scratch that|forget it|forget that|on second thoughts?|or maybe not|actually,? no|cancel that)\b"#, s)
    }
    /// "Should I close this window", "I'll close it later", "close it if it is empty": not now, or not yours to do.
    public static func isHedged(_ said: String) -> Bool {
        let s = said.replacingOccurrences(of: "’", with: "'")
        return isNegated(s)
            || matches(start + #"(should|shall|did|do|does|have|has|had|was|were|is|are|am|would it|will it|can i|could i|may i|when|why|how|what|who|where|which|i'll|i will|i'm going to|i might|i should|i have to|i had|i was|i already|i just|we|he|she|they|it|if|after|before|once)\b"#, s)
            || matches(#"\b(later|tomorrow|tonight|yesterday|eventually|someday|afterwards|once|unless|until|whenever|in (a|an|one|two|three|four|five|ten|fifteen|twenty|thirty|half|\d+)( \w+)? ?(seconds?|minutes?|mins?|hours?|days?|while|bit)|after (that|this|lunch|dinner|the|my|i|you|we)|when (i|you|it|we|the)|if (it|i|the|there|they|he|she|this|that|nothing|we)|by (monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|tonight|the end))\b"#, s)
    }
    /// "Where are my photos", "I have to check something in Safari": roundabout, and opening or scrolling loses nothing.
    public static func mayMean(_ action: Action, _ said: String) -> Bool {
        if !isHedged(said) { return true }
        return [.open, .scrollDown, .scrollUp].contains(action) && !isNegated(said)
            && matches(start + #"(what|where|can i|could i|may i|i have to|i should)\b"#, said.replacingOccurrences(of: "’", with: "'"))
    }
    /// Plainly this window or tab, and nothing after it.
    static func closesThis(_ said: String) -> Bool {
        matches(start + #"((can|could|would|will) you |i want (you )?to |i'd like (you )?to )?(please )?(close|shut|quit|get rid of|remove)( down)?( this| that| the| my| current| whole| entire| active| front)*( (window|tab|page|app|one|thing|it))?( here| for me| please| now| right now)*\W*$"#, said)
    }
    /// Saying "again" may do it once more. Never what closes, loses, types or was agreed to.
    public var isRepeatable: Bool {
        guard !sure else { return false }
        switch action {
        case .closeWindow, .closeTab, .closeApp, .quit, .lock, .screenOff, .sleep, .change, .note, .leave, .again, .none, .question: return false
        case .key: return !["return", "delete", "space"].contains(name) && !["q", "w"].contains(name)
        case .menu: return !Picker.loses(name) && !Picker.words(name).contains("close")
        default: return true
        }
    }
    /// "More" and "keep going" go on with something; they mean nothing after a press.
    public var goesOn: Bool { [.scrollDown, .scrollUp, .louder, .quieter, .brighter, .darker].contains(action) || action == .menu && name.lowercased().contains("zoom") }
}

extension String {
    /// ٥ and ५ are digits too, but not to `Int`.
    public var latinDigits: String {
        guard unicodeScalars.contains(where: { $0.value > 0x7F && $0.properties.numericType == .decimal }) else { return self }
        return String(map { c in c.unicodeScalars.count == 1 && !c.isASCII && c.unicodeScalars.first!.properties.numericType == .decimal ? c.wholeNumberValue.map { Character(String($0)) } ?? c : c })
    }
}
