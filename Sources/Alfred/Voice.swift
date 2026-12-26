import AppKit
import AVFoundation
import AlfredCore

/// Voice commands: hold ⌃⌥V and speak, or tap it and stop speaking when done. ⌃⌥L keeps listening until you press it
/// again, one request after another. Optionally, start with "Alfred".
/// It never acts on speech you did not address to it: even a good language model mistakes ordinary talk for commands.
///
/// Made to feel immediate: the listener is ready before you call, and Alfred works out what you mean while you are
/// still speaking, so that a short pause is all it waits for.
@available(macOS 26, *)
@MainActor
final class Voice {
    /// Carries out one step. Returns what to show, and whether it worked.
    var perform: ((VoiceCommand, Display?) async -> (text: String, worked: Bool))?
    var display: (() -> Display?)?
    var log: ((String) -> Void)?

    /// Replaced in tests, which play recordings instead.
    var open: (Listener) async throws -> Void = { try await $0.openMicrophone() }

    private enum Mode { case off, waitingForName, called }
    private var mode = Mode.off
    private var byName = false                  // called by saying "Alfred", not with the shortcut
    private var held = false                    // the shortcut is still down
    private var pressedAt = 0.0, releasedAt = 0.0, changedAt = 0.0
    private var text = ""                       // the request so far
    private var place: Display?                 // the screen you were looking at when you called
    private var understood: (text: String, plan: [VoiceCommand])?
    private var thinking: Task<Void, Never>?
    private var acting = false
    private var expects: VoiceCommand?          // what the next words answer: "Which video?", "Change it to what?"

    /// Staying open: for a moment after you called it by name, or until you say so.
    private enum Stay { case no, brief, kept }
    private var stay = Stay.no { didSet { pill.stays = stay != .no; pill.model.kept = stay == .kept } }
    /// Kept open but not spoken to for a while: only clear commands count now, or its name. Talk in the room must not
    /// set anything off, and never goes online.
    private var dozing = false { didSet { pill.doze(dozing) } }
    private var idle: Task<Void, Never>?
    private var missed: String?                 // said while the last request was carried out
    /// What is on the page in front, so that "change the departure date" is understood.
    struct Here { var items: [PageItem] = [], last: String?, title = "", view: PageView?, talk: PageTalk?, numbered = false }
    var page: ((Display?) async -> Here)?
    /// The menu item of the app in front with exactly these words.
    var menu: ((String, Display?) async -> String?)?
    /// Answers from the page itself, on this Mac.
    typealias Told = (question: PageQuestion, answer: PageAnswer?)
    var tell: ((String, Display?) async -> Told?)?
    var told: ((PageQuestion, PageAnswer, Display?) async -> Void)?
    private var early: (said: String, answer: Task<Told?, Never>)?   // worked out while you pause
    var onKept: ((Bool) -> Void)?
    var onDenied: (() -> Void)?                 // the microphone may not be used
    private var openedAt = -Double.infinity

    /// Say what was done.
    var speaks = true { didSet { if !speaks { speaker.stop() } } }
    let speaker = Speaker()

    /// Answer questions, with a web search if needed.
    var answersOn = true { didSet { if !answersOn { answering?.cancel(); answers.stop() } } }
    private let answers = Answers()
    /// Told every question, so "play a video about it" is understood.
    var asked: ((String) -> Void)?
    var called: ((Display) -> Void)?
    private var answering: Task<Void, Never>?

    private let pill = Pill()
    private var active: Listener?               // microphone open
    private var warm: Task<Listener, Error>?    // ready, microphone closed
    private var opening = false
    private var brain: VoiceSession?
    private var last: [VoiceCommand] = [], lastAt = -Double.infinity
    private var retryAfter = 1.0

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Listen all the time for "Alfred, …".
    var alwaysOn = false {
        didSet {
            guard alwaysOn != oldValue, mode != .called else { return }
            if alwaysOn { mode = .waitingForName; openMicrophone() } else { rest() }
        }
    }

    func prepare() {
        pill.prepare()
        if speaks { speaker.prepare() }
        prepareBrain()
        warmUp()
        // Makes the voice ready for this Mac (and downloads it the first time), so the first answer is not late.
        if speaks, #available(macOS 15, *) {
            Task.detached(priority: .utility) { [log] in
                do { _ = try await LiveVoice.shared.make("Ready."); await MainActor.run { log?("voice: ready to speak answers") } }
                catch { await MainActor.run { log?("voice: cannot speak answers: \(error.localizedDescription)") } }
            }
        }
    }

    // MARK: keeping it open

    var kept: Bool { stay == .kept }

    /// Listens until you turn it off again. Every request is carried out as you pause.
    func keep(_ on: Bool, quietly: Bool = false) {
        guard on != kept else { return }
        onKept?(on)
        guard on else { return end() }
        if mode != .called { call(byName: false) }
        stay = .kept
        if let active { if text.isEmpty { active.clear() } } else { openMicrophone() }
        if quietly { dozing = true } else { pill.say("Listening until you press ⌃⌥L"); restart() }
    }

    /// Stops everything: what it is doing, saying and hearing.
    func stop() {
        guard mode == .called || acting || answering != nil || speaker.talking else { return }
        let was = kept
        answering?.cancel(); answering = nil
        answers.stop()
        speaker.stop()
        if was { onKept?(false) }
        log?("voice: stopped by you")
        end()
    }

    private func end() {
        thinking?.cancel()
        idle?.cancel()
        dozing = false
        stay = .no
        pill.close()
        settleDown()
    }

    /// Counts the silence since the last request.
    private func restart() {
        idle?.cancel()
        guard stay != .no else { return }
        idle = Task {
            try? await Task.sleep(for: .seconds(stay == .kept ? 30 : 9))
            while !Task.isCancelled, acting || answering != nil || speaker.talking || !text.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            if stay == .kept { expects = nil; dozing = true } else { end() }
        }
    }

    /// You start another request while it stays open.
    private func begin() {
        speaker.stop()
        answering?.cancel(); answering = nil
        answers.stop()
        place = display?()
        if let place { called?(place) }
        pressedAt = now; releasedAt = now
        guard !dozing else { return }
        idle?.cancel()
        pill.open(on: place)
        prepareBrain()
    }

    // MARK: calling

    func press() {
        if stay != .no, !acting { // it is open already: wake it, or go ahead with what you said
            if speaker.talking || answering != nil { speaker.stop(); answering?.cancel(); answering = nil; answers.stop() }
            if dozing { dozing = false; begin(); restart() }
            // With words said: go ahead with them. Otherwise hold it to speak at length.
            if text.isEmpty { pressedAt = now; held = true } else { held = false; pressedAt = now - 1; releasedAt = now; think() }
            return
        }
        if mode == .called { // tapped again: go ahead, or never mind
            guard !acting else { return }
            if text.isEmpty { dismiss() } else { held = false; releasedAt = now; think() }
            return
        }
        pressedAt = now
        held = true
        call(byName: false)
        if let active { active.clear() } else { openMicrophone() }
        think()
    }

    func release() {
        guard held, mode == .called else { return }
        held = false
        releasedAt = now
        think()
    }

    private func call(byName: Bool) {
        idle?.cancel()
        dozing = false
        missed = nil
        speaker.stop() // you are talking now
        answering?.cancel()
        answering = nil
        answers.stop()
        self.byName = byName
        mode = .called
        text = ""
        expects = nil
        understood = nil
        changedAt = now
        place = display?()
        if let place { called?(place) }
        pill.open(on: place)
        prepareBrain() // it goes cold after a while: wake it while you speak
    }

    private func dismiss() {
        thinking?.cancel()
        pill.close()
        settleDown()
    }

    /// Back to waiting for the name, or microphone off.
    private func settleDown() {
        text = ""
        understood = nil
        held = false
        if stay != .no { // the microphone stays open for the next one
            mode = .called
            byName = false
            restart()
            return
        }
        if alwaysOn { mode = .waitingForName; active?.clear(); if active == nil { openMicrophone() } } else { rest() }
    }

    private func rest() {
        mode = .off
        active?.close()
        active = nil
        warmUp()
    }

    // MARK: listening

    private func warmUp() {
        guard warm == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let names = Apps.names + ["Alfred"]
        let task = Task { try await Listener.make(names: names) }
        warm = task
        // One that failed, for example without a connection, must not spoil the next try.
        Task { if case .failure = await task.result, warm == task { warm = nil } }
    }

    private func openMicrophone() {
        guard active == nil, !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Denied() }
                warmUp()
                guard let task = warm else { throw Denied() }
                // The very first time, macOS downloads its speech recognition.
                let slow = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled, mode == .called { pill.wait("Getting speech recognition ready…") } }
                defer { slow.cancel() }
                let l = try await task.value
                warm = nil
                let late = !slow.isCancelled && pill.isWaiting
                slow.cancel()
                l.onText = { [weak self] in self?.heard($0) }
                l.onLevel = { [weak self] in if self?.mode == .called { self?.pill.level($0) } }
                l.onLost = { [weak self] in self?.lost() }
                speaker.onSound = { [weak l] in l?.deaf(until: $0) } // its own voice is not you
                try await open(l)
                guard mode != .off else { l.close(); warmUp(); return } // changed your mind meanwhile
                active = l
                retryAfter = 1
                openedAt = now
                if late, mode == .called { pill.open(on: place) }
            } catch {
                warm = nil
                log?("voice: could not listen: \(error.localizedDescription)")
                if mode == .called {
                    thinking?.cancel()
                    pill.fail(error is Denied ? "Allow the microphone in System Settings → Privacy & Security" : error.localizedDescription)
                    if !kept { mode = alwaysOn ? .waitingForName : .off }
                }
                if error is Denied { onDenied?(); if kept { onKept?(false); stay = .no } }
                if alwaysOn || kept, !(error is Denied) { retry() }
            }
        }
    }

    private struct Denied: LocalizedError { var errorDescription: String? { "microphone not allowed" } }

    /// Headphones connected, microphone unplugged, and so on.
    private func lost() {
        active?.close()
        active = nil
        // Bluetooth headsets change their sound as soon as they are listened to. Once more, then.
        if mode == .called, now - openedAt < 2 { openedAt = -Double.infinity; return openMicrophone() }
        if stay == .kept { text = ""; retry() } else if mode == .called { stay = .no; dismiss() } else if alwaysOn { retry() }
    }

    private func retry() {
        let wait = retryAfter
        retryAfter = min(retryAfter * 2, 60)
        Task {
            try? await Task.sleep(for: .seconds(wait))
            if alwaysOn || kept, active == nil { openMicrophone() }
        }
    }

    private func heard(_ words: String) {
        let all = words.latinDigits
        guard !acting else { missed = all; return } // for when this is done
        let named = VoiceCommand.afterWakeWord(all)
        switch mode {
        case .off: return
        case .waitingForName:
            guard named != nil, !speaker.talking else { active?.forget(); return }
            call(byName: true)
            stay = .brief // you can go on without its name for a moment
        case .called:
            if stay != .no, text.isEmpty, !all.isEmpty { begin() }
            if dozing, named != nil { dozing = false; begin() }
        }
        let said = named ?? (byName ? text : all)
        // Only a comma or a capital changed: no reason to start over.
        let same = Self.plain(said) == Self.plain(text)
        if (!same || text.isEmpty) && !dozing { pill.hear(said) }
        guard !same || said.isEmpty else { return }
        // It begins like a question: get the voice ready while you finish it.
        if speaks, !dozing, text.isEmpty || said.count < 30, VoiceCommand.matches(#"^\W*(and |so |ok(ay)? )?(what|which|who|when|where|why|how|is|are|does|do|summari|tell)\b"#, said), #available(macOS 15, *) { Task.detached { _ = try? await LiveVoice.shared.load() } }
        text = said
        changedAt = now
        think()
    }

    /// The answer to what it asked, unless it is a request of its own.
    private static func reply(to question: VoiceCommand, _ said: String, _ items: [PageItem], _ last: String?) -> VoiceCommand? {
        if VoiceCommand.refuses(said) { return VoiceCommand(.leave) } // "no" is not the title of a video
        if question.sure {
            // Only a clear yes counts, and anything else is a request of its own.
            return VoiceCommand.consents(said) ? question : nil
        }
        if question.action == .numbers { return VoiceCommand.marked(said) }
        let plan = VoiceCommand.direct(said, apps: Apps.names, page: items, last: last)
        if question.action == .change {
            if let plan, plan.contains(where: { $0.action != .click && $0.action != .search }) { return nil }
            let value = said.replacingOccurrences(of: #"^((um|uh|ok|okay|to|make it|change it to|it should be|let's say|say|maybe|please|the date is),? )+"#, with: "", options: [.regularExpression, .caseInsensitive])
            return VoiceCommand(.change, name: question.name, on: value)
        }
        if let plan { return plan.count == 1 && plan[0].action == .click ? VoiceCommand(.play, name: plan[0].name, nth: plan[0].nth) : nil }
        return VoiceCommand(.play, name: said)
    }

    private static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    // MARK: understanding

    private func prepareBrain() { brain = VoiceBrain.isAvailable ? VoiceBrain.prepare() : nil }

    private func think() {
        thinking?.cancel()
        let said = text
        thinking = Task {
            guard !said.isEmpty else {
                // Called, but nothing said.
                while held || opening { try? await Task.sleep(for: .seconds(0.1)); if Task.isCancelled { return } }
                guard stay == .no else { return }
                // Held and let go: the last words may still be on their way.
                try? await Task.sleep(for: .seconds(releasedAt - pressedAt > 0.4 && !byName ? 1.2 : 10))
                if !Task.isCancelled { dismiss() }
                return
            }
            // Still talking? An answer to half a sentence would only hold up the one that counts.
            while active?.complete == false, now - changedAt < 0.6 {
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            if understood?.text != said {
                let plan = await understand(said)
                guard !Task.isCancelled else { return }
                understood = (said, plan)
            }
            guard !held else { return } // `release` comes back here
            let plan = understood!.plan
            let letGo = !byName && releasedAt - pressedAt > 0.4
            let pause = letGo ? 0.3 : VoiceCommand.patience(plan, said)
            // Counts from your last sound. Music or a loud room must not hold it up for long.
            while now < min(max(active?.lastSound ?? 0, letGo ? releasedAt : 0) + pause, changedAt + pause + 1.2) {
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            if dozing {
                // Not for Alfred: forget it.
                guard !plan.isEmpty else { active?.clear(); text = ""; understood = nil; return }
                return await carryOut(plan, said) // and it dozes on
            }
            if said.range(of: #"^\W*(\w+ ){0,1}(never ?mind|cancel( that)?|forget (it|that))\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                active?.clear()
                _ = await perform?(VoiceCommand(.leave), place)
                if stay == .no { dismiss() } else { expects = nil; pill.close(); settleDown() }
                return
            }
            if VoiceCommand.endsListening(said) { if kept { keep(false) } else { end() }; return }
            if VoiceCommand.startsListening(said) { active?.clear(); text = ""; understood = nil; keep(true); return }
            await carryOut(plan, said)
        }
    }

    /// Not spoken to for a while, and without its name, only what can do no harm counts: it may be a video talking.
    private func understand(_ said: String) async -> [VoiceCommand] {
        let plan = await meaning(said)
        guard dozing else { return plan }
        if plan.count == 1, plan[0].isHarmless { return plan }
        if !plan.isEmpty, plan[0].action != .question { pill.hint("Say “Alfred” first") }
        return []
    }

    /// The words first, then what is on the page, then the language model on this Mac.
    private func meaning(_ said: String) async -> [VoiceCommand] {
        var here = Here()
        if let page { here = await page(place) }
        if let expects, let answer = Self.reply(to: expects, said, here.items, here.last) { return [answer] }
        if here.numbered, let n = VoiceCommand.marked(said) { return [n] }
        if let done = VoiceCommand.desk(said, apps: Apps.names) { return done }
        if let v = here.view, let q = PageQuestion.parse(said, v, here.talk) {
            if q.opens { return [VoiceCommand(.click, name: said, on: "best")] }
            guard !dozing else { return [] }
            lookUp(said)
            return [VoiceCommand(.question, name: said, on: q.here ? "page" : "maybe")]
        }
        if let plan = VoiceCommand.direct(said, apps: Apps.names, page: here.items, last: here.last) {
            return dozing && plan.contains { $0.action == .question || $0.action == .note } ? [] : plan
        }
        if !dozing, let menu, let title = await menu(said, place) { return [VoiceCommand(.menu, name: title)] }
        guard VoiceBrain.isAvailable, !dozing else { return [] }
        let session = brain
        brain = nil
        var plan = (try? await VoiceBrain.plan(said, session)) ?? []
        if Task.isCancelled { return [] }
        // Something on this page, said in a way no rule covers.
        let unsure = plan.isEmpty || plan.contains { $0.action == .click || ($0.action == .open && Openable.find($0.name, apps: Apps.names) == nil) }
        if unsure, !here.items.isEmpty,
           let onPage = try? await VoiceBrain.onPage(said, here.items, title: here.title) { plan = [onPage] }
        if brain == nil { prepareBrain() } // for next time; before the answer it would slow the answer down
        return plan
    }

    /// Nothing leaves the Mac for this, so it can start before you have finished pausing.
    private func lookUp(_ said: String) {
        guard early?.said != said, let tell else { return }
        early?.answer.cancel()
        let place = place, talks = speaks
        early = (said, Task {
            let a = await tell(said, place)
            if talks, !Task.isCancelled, let text = a?.answer?.text { speaker.getReady(address(Aloud.say(text))) }
            return a
        })
    }

    private func carryOut(_ planned: [VoiceCommand], _ said: String) async {
        acting = true
        if stay != .no { active?.clear() } // what you say from here on is the next request
        expects = nil
        defer { acting = false; if let more = missed, stay != .no { missed = nil; heard(more) } }
        let again = planned.first?.action == .again
        // Once more, but only what can be done again without harm, and only while you still know what it was.
        let plan = !again ? planned : now - lastAt < 60 && last.allSatisfy { planned[0].name == "more" ? $0.goesOn : $0.isRepeatable } ? last : []
        guard !plan.isEmpty else {
            // Never the words themselves: they may be private.
            log?("voice: not understood as a command")
            pill.fail("I can’t do “\(said)” yet")
            // While it stays open, this may have been meant for someone in the room.
            if speaks, stay == .no { speaker.say("unknown") }
            settleDown()
            return
        }
        if plan.count == 1, plan[0].action == .question {
            last = plan; lastAt = now
            return plan[0].on.isEmpty ? answer(plan[0].name) : answerHere(plan[0])
        }
        let waited = Int((now - max(active?.lastSound ?? 0, held ? 0 : releasedAt)) * 1000)
        pill.plan(plan.map(\.title))
        if plan.contains(where: { $0.action == .question }) { // one of several steps
            pill.fail("One thing at a time with questions, please")
            settleDown()
            return
        }
        var worked = true, missed = 0, stopped: VoiceCommand?
        var replies: [String] = [] // keys of recorded replies
        var place = place
        for (i, command) in plan.enumerated() {
            guard !Task.isCancelled else { return }
            pill.step(i, .working)
            let result: (text: String, worked: Bool) = await perform?(command, place) ?? ("Not ready", false)
            guard !Task.isCancelled else { return }
            pill.step(i, result.worked ? .done : .failed, result.text)
            log?("voice \(command.action.rawValue) \(command.amount.rawValue) on \(place?.name ?? "?"): \(result.worked ? "" : "failed, ")\([.open, .search, .note, .play, .click, .change, .point, .menu, .quit, .closeApp].contains(command.action) || result.worked && command.action == .closeWindow ? "" : result.text), \(waited) ms after your last word")
            worked = result.worked
            if let r = Replies.key(command.action, result.text, worked: worked, has: speaker.has) { replies.append(r) }
            // One field that does not take it is no reason to leave out the others; but then do not search yet.
            if !worked, command.action == .change, i + 1 < plan.count, plan[i + 1].action == .change { missed += 1; continue }
            if worked, missed > 0, i + 1 == plan.count || plan[i + 1].action == .click { worked = false }
            guard worked else { stopped = command; break }
            // The next step often needs what this one brings up.
            guard i + 1 < plan.count else { break }
            try? await Task.sleep(for: .seconds(command.action == .open ? 0.8 : command.action == .change ? 0.05 : 0.4))
            // What follows is about the screen just gone to, or the app just opened.
            if command.action == .open || command.action == .search { place = Windows.activeDisplay() ?? place }
            if command.action == .screen { place = Display.connected().first { $0.bounds.contains(Pointer.location) } ?? place }
        }
        if worked { last = plan; lastAt = now }
        // Long enough to read, and to finish speaking.
        let talking = speaks ? speaker.say(Replies.whole(replies, worked: worked)) : 0
        pill.close(after: max(worked ? 2.8 : 4.5, talking + 1))
        settleDown()
        // It asked you something: listen for the answer, without another key press.
        let question: VoiceCommand? = replies.last == "which video" ? VoiceCommand(.play) : replies.last == "to what" ? plan.last { $0.action == .change } : replies.last == "number" ? VoiceCommand(.numbers) : replies.last == "sure" ? stopped.map { var c = $0; c.sure = true; return c } : nil
        guard let question else { return }
        if stay != .no { expects = question; return }
        try? await Task.sleep(for: .seconds(talking + 0.2))
        guard mode != .called else { return }
        pressedAt = now
        releasedAt = now
        held = false
        call(byName: false)
        expects = question
        if let active { active.clear() } else { openMicrophone() }
        // Not `think`: that would cancel the task this runs in.
        Task { think() }
    }

    /// The answer is on the page in front. Only a question that need not be about it may go online, and only if the page
    /// has no answer.
    private func answerHere(_ c: VoiceCommand) {
        let began = now, place = place
        lookUp(c.name)
        let work = early!.answer
        early = nil
        pill.think()
        settleDown()
        answering = Task {
            let r = await work.value
            guard !Task.isCancelled else { return }
            guard let r, let a = r.answer else {
                if c.on == "maybe", answersOn { log?("voice question: not on the page, asking online"); return answer(c.name) }
                log?("voice question: not on the page")
                pill.answer("I can’t find that on this page.")
                if speaks { speaker.queue("Hmm. I'm afraid that isn't on this page.", log: log) }
                await speaker.finished()
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { answering = nil; pill.close(after: 1); restart() }
                return
            }
            await told?(r.question, a, place)
            log?("voice question: answered from the page after \(Int((now - began) * 1000)) ms")
            pill.answer(a.text)
            if speaks { speaker.queue(address(Aloud.say(a.text)), log: log); answered += 1 }
            async let read: Void? = try? Task.sleep(for: .seconds(2 + Double(a.text.count) / 16))
            await speaker.finished()
            _ = await read
            if !Task.isCancelled { answering = nil; pill.close(after: 1); restart() }
        }
    }

    /// How a person begins: a thought, a name, or, half the time, simply the answer. Only said, not shown.
    private var answered = 0
    private static let openings = ["Ah, yes, Master Bruce.", "", "Hmm. Let me see.", "", "Well now.", "", "Certainly, Master Bruce.", "", "Ah. Here we are.", ""]
    private func address(_ s: String) -> String {
        let o = Self.openings[answered % Self.openings.count]
        return o.isEmpty ? s : "\(o) \(s)"
    }

    /// Looks it up, shows it and says it. The microphone is already closed; call again to interrupt.
    private func answer(_ question: String) {
        guard answersOn else {
            pill.fail("Turn on “Answer Questions” in the Master Bruce menu")
            if speaks { speaker.say("answers off") }
            return settleDown()
        }
        let asked = now
        self.asked?(question)
        pill.think()
        settleDown()
        if speaks, #available(macOS 15, *) { Task.detached { _ = try? await LiveVoice.shared.load() } } // while the answer is on its way
        answering = Task {
            var whole: [String] = [], first: Int?, searched = false
            for await e in answers.ask(question) {
                guard !Task.isCancelled else { return }
                switch e {
                case .searching:
                    if speaks, !searched { speaker.say("looking") }
                    searched = true
                case .sentence(let s):
                    first = first ?? Int((now - asked) * 1000)
                    whole.append(s)
                    pill.answer(whole.joined(separator: " "))
                    if speaks { speaker.queue(whole.count == 1 ? address(Aloud.say(s)) : Aloud.say(s), log: log); if whole.count == 1 { answered += 1 } }
                case .failed(let why):
                    log?("voice question: failed, \(why)")
                    pill.fail(why)
                    if speaks { speaker.say("no answer") }
                    answering = nil
                    return
                }
            }
            guard !Task.isCancelled else { return }
            let text = whole.joined(separator: " ")
            answers.remember(question, text)
            log?("voice question: \(searched ? "searched the web" : "no search needed"), first words after \(first ?? 0) ms")
            // Stays while it speaks, and long enough to read.
            async let read: Void? = try? Task.sleep(for: .seconds(2 + Double(text.count) / 16))
            await speaker.finished()
            _ = await read
            if !Task.isCancelled { answering = nil; pill.close(after: 1); restart() }
        }
    }

    /// The text of a note about something.
    func draft(_ topic: String) async -> String? { answersOn ? await answers.write(about: topic) : nil }
}

extension VoiceCommand {
    private var which: String {
        guard let nth else { return "" }
        return nth == VoiceCommand.next ? "the next one" : nth == VoiceCommand.previous ? "the one before" : nth == -1 ? "the last one" : "number \(nth)"
    }
    /// Shown while it happens.
    var title: String {
        switch action {
        case .scrollDown: return amount == .little ? "Scroll down a bit" : "Scroll down"
        case .scrollUp: return amount == .little ? "Scroll up a bit" : "Scroll up"
        case .scrollTop: return "To the top"
        case .scrollBottom: return "To the end"
        case .open: return "Open \(name)"
        case .screen: return "Switch screen"
        case .nextDesktop: return "Next desktop"
        case .previousDesktop: return "Previous desktop"
        case .minimise: return "Minimise"
        case .restore: return "Bring back"
        case .enlarge: return "Full screen"
        case .shrink: return "Leave full screen"
        case .closeWindow: return "Close window"
        case .swipeLeft: return "Swipe left"
        case .swipeRight: return "Swipe right"
        case .search: return "Search “\(name)”" + (on.isEmpty ? "" : on == "web" ? " on Google" : " on \(on == "youtube" ? "YouTube" : on.capitalized)")
        case .play: return !name.isEmpty ? "Play “\(name)”" : "Play " + which
        case .click where on == "best": return name.capitalizedFirst
        case .click: return !name.isEmpty ? "Click “\(name)”" : "Open " + which
        case .change:
            if on == "nonstop" { return "Nonstop only" }
            let what = name.isEmpty ? "Type" : name == Form.same ? "Change it" : name.capitalizedFirst
            return on.isEmpty ? "Change the \(name)" : on == Form.clear ? "Clear \(name)" : "\(what): \(Day.mentions(on).first.map { Form.field(name)?.isDate == true ? $0.day.said() : on } ?? on)"
        case .question: return "Answer"
        case .note: return on == "draft" ? "Write a note about \(name)" : "Note “\(name)”"
        case .back: return "Back"
        case .forward: return "Forward"
        case .newTab: return "New tab"
        case .closeTab: return "Close tab"
        case .playPause: return "Play or pause"
        case .louder: return "Louder"
        case .quieter: return "Quieter"
        case .mute: return "Mute"
        case .again, .none: return ""
        case .lock: return "Lock"
        case .screenOff: return "Turn off the screen"
        case .sleep: return "Sleep"
        case .screenshot: return "Screenshot"
        case .showDesktop: return "Show the desktop"
        case .allWindows: return "All windows"
        case .brighter: return "Brighter"
        case .darker: return "Dimmer"
        case .volume: return "Volume \(nth ?? 50)%"
        case .numbers: return "Numbers"
        case .hideNumbers: return "Hide numbers"
        case .leave: return "Leave it"
        case .point:
            let how = ["right": "Right-click", "double": "Double-click", "hover": "Point at"][on] ?? "Press"
            return nth.map { "\(how) \($0)" } ?? (name.isEmpty ? how : "\(how) “\(name)”")
        case .place: return on == "screen" ? "Move to the \(name) screen" : name == "side by side" ? "Side by side" : name == "centre" ? "Centre the window" : "Window to the \(name)"
        case .quit: return name.isEmpty ? "Quit the app" : "Quit \(name)"
        case .closeApp: return "Close \(name)"
        case .menu: return name
        case .key:
            let signs = [("control", "⌃"), ("option", "⌥"), ("shift", "⇧"), ("command", "⌘")].filter { on.contains($0.0) }.map(\.1).joined()
            return name == "`" ? "Next window" : signs + (signs.isEmpty ? name.capitalizedFirst : name.uppercased()) + (nth.map { " ×\($0)" } ?? "")
        }
    }
}

/// Installed apps, and opening things.
@MainActor
enum Apps {
    static func running(_ name: String) -> NSRunningApplication? {
        let path = installed().first { $0.name == name }?.url.standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && ($0.bundleURL?.standardizedFileURL.path == path || $0.localizedName == name) }
    }

    static let names = installed().map(\.name)

    static func installed() -> [(name: String, url: URL)] {
        let places = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                      "/System/Library/CoreServices/Finder.app", "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
                      NSHomeDirectory() + "/Applications"]
        var all: [(String, URL)] = []
        func add(_ u: URL) { all.append((FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), u)) }
        for p in places {
            let u = URL(filePath: p)
            if u.pathExtension == "app" { add(u); continue }
            for item in (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] {
                if item.pathExtension == "app" { add(item) } else if item.hasDirectoryPath, p == "/Applications" {
                    for inner in (try? FileManager.default.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? [] where inner.pathExtension == "app" { add(inner) }
                }
            }
        }
        return all
    }

    /// What was opened, or nil if there is no such thing.
    static func open(_ name: String) -> String? {
        let apps = installed()
        switch Openable.find(name, apps: apps.map(\.name)) {
        case .app(let n):
            let c = NSWorkspace.OpenConfiguration()
            c.activates = true
            NSWorkspace.shared.openApplication(at: apps.first { $0.name == n }!.url, configuration: c)
            return n
        case .folder(let f):
            let home = URL(filePath: NSHomeDirectory())
            NSWorkspace.shared.open(f == "home" ? home : f == "applications" ? URL(filePath: "/Applications") : home.appending(path: f.capitalized))
            return f.capitalized
        case .site(let s):
            guard let u = URL(string: "https://\(s)") else { return nil }
            NSWorkspace.shared.open(u)
            return s
        case nil: return nil
        }
    }
}
