#if TOOLS
import AlfredCore
import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// For developing Alfred. Never in the app people use: with these, any program could make use of Alfred's permissions.
/// `./build.sh tools` makes a separate app with an identity, and permissions, of its own.
@MainActor
func runTools() {
    // Uses the app's own permission: `open -n build/Alfred.app --args --test windows OUTPUT`.
    if let i = CommandLine.arguments.firstIndex(of: "--test") {
        let a = Array(CommandLine.arguments[(i + 1)...])
        if a[0] == "windows" { try? Windows.describe(Display.connected()).write(toFile: a[1], atomically: true, encoding: .utf8) }
        if a.count == 2, a[0] == "login" { try? "\(SMAppService.mainApp.status.rawValue)".write(toFile: a[1], atomically: true, encoding: .utf8) } // 1: opens at login
        // `--test pill OUTPUT.png`: how it looks listening, kept open, working, and dozing.
        if a.count == 2, a[0] == "pill" {
            let looks: [(Pill.Model) -> Void] = [{ $0.text = "change the departure date to the tenth" }, { $0.kept = true; $0.level = 0.7 }, { $0.kept = true; $0.text = "change the departure date to the tenth"; $0.steps = [.init(id: 0, text: "Departure date: 10 January", state: .done)] }, { $0.kept = true; $0.dozing = true }, { $0.text = "which is the cheapest nonstop"; $0.mood = .thinking }, { $0.text = "which is the cheapest nonstop"; $0.mood = .acting; $0.answer = "The cheapest nonstop is Air India at 40,155 rupees, leaving at 7:35 PM. One more is the same." }, { $0.message = "I can't see that on this page." }, { $0.text = "close this and open notes"; $0.steps = [.init(id: 0, text: "Close window", state: .failed), .init(id: 1, text: "Open Notes", state: .waiting)] }]
            let view = VStack(spacing: 0) { ForEach(looks.indices, id: \.self) { i in PillView(model: { let m = Pill.Model(); m.open = true; m.still = true; looks[i](m); return m }()).frame(height: 110, alignment: .bottom).clipped() } }.background(Color.gray)
            let r = ImageRenderer(content: view)
            r.scale = 2
            if let c = r.cgImage { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(filePath: a[1])) }
            exit(0)
        }
        // `--test eye OUTPUT.png`: the eye as drawn, and how evenly it moves while the app is kept busy.
        if a.count == 2, a[0] == "eye" {
            NSApplication.shared.setActivationPolicy(.accessory)
            let v = EyeView(frame: CGRect(x: 0, y: 0, width: 24, height: 24)), w = NSPanel(contentRect: CGRect(x: 40, y: 40, width: 24, height: 24), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.backgroundColor = .black; w.contentView = v; w.orderFrontRegardless()
            if let c = CGContext(data: nil, width: 240, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                c.scaleBy(x: 10, y: 10); v.layer?.render(in: c)
                if let i = c.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: a[1])) }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            v.think(true)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            var was: CGPoint?, speeds: [Double] = [], reach = CGRect.null
            let end = Date().addingTimeInterval(8)
            var next = CACurrentMediaTime()
            while Date() < end {
                while CACurrentMediaTime() < next {}         // busy, as when reading a page
                next += 1.0 / 120
                CATransaction.flush()
                let p = v.gazing
                if let q = was { speeds.append(hypot(p.x - q.x, p.y - q.y) * 120) }
                was = p; reach = reach.union(CGRect(origin: p, size: CGSize(width: 0.001, height: 0.001)))
            }
            let turns = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) }
            print(String(format: "fastest %.1f points a second, largest change between two frames %.2f points a second, reaches %.1f x %.1f points", speeds.max()!, turns.max()!, reach.width, reach.height))
            exit(0)
        }
        // `--test icon FOLDER`: the app icon as an iconset for `iconutil`, and the menu bar icon large, on light and dark.
        if a.count == 2, a[0] == "icon" {
            @MainActor func save(_ v: some View, _ scale: Double, _ name: String) {
                let r = ImageRenderer(content: v); r.scale = scale
                if let c = r.cgImage { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(filePath: a[1]).appending(path: name)) }
            }
            for n in [16, 32, 128, 256, 512] { for x in [1, 2] { save(AppIcon(line: n * x <= 32 ? 0.07 : n * x <= 64 ? 0.05 : 0.029), Double(n * x) / 1024, "icon_\(n)x\(n)\(x == 2 ? "@2x" : "").png") } }
            let bar = { (dark: Bool) in HStack(spacing: 6) { ForEach(0..<3) { i in Image(nsImage: MenuIcon.image(paused: i == 1, problem: i == 2)).renderingMode(.template) } }.foregroundStyle(dark ? .white : .black).padding(6).background(dark ? Color(white: 0.15) : Color(white: 0.9)) }
            save(VStack(spacing: 0) { bar(false); bar(true) }, 8, "menu.png")
            exit(0)
        }
        if a.count >= 4, a[0] == "talk", #available(macOS 26, *) {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in await Rehearsal.run(a[1], a[2], Array(a[3...])) }
            NSApplication.shared.run()
        }
        // `--test page PID OUTPUT`: everything the front page of that browser says about itself.
        if a.count == 3, a[0] == "page", let pid = Int32(a[1]) {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                NSRunningApplication(processIdentifier: pid)?.activate()
                try? await Task.sleep(for: .seconds(1))
                var text = "not in front"
                if let d = Display.connected().first(where: { Windows.content(on: $0)?.pid == pid }), let w = Windows.front(on: d) {
                    let p = await Page.read(w)
                    // As the checks read it: OUTPUT.json.
                    if a[2].hasSuffix(".json"), let p, let j = try? JSONEncoder().encode(PageCopy(title: p.title, tree: p.tree, items: p.items)) { text = String(decoding: j, as: UTF8.self) } else { text = Page.describe(w) }
                }
                try? text.write(toFile: a[2], atomically: true, encoding: .utf8)
                exit(0)
            }
            NSApplication.shared.run()
        }
        // `--test do PID=PROFILE OUTPUT SENTENCE...`: says these one after the other to a separate Chrome with that profile folder, and writes what happened.
        if a.count >= 4, a[0] == "do", let pid = Int32(a[1].prefix { $0 != "=" }), let app = NSRunningApplication(processIdentifier: pid) {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                let was = NSWorkspace.shared.frontmostApplication, out = a[2]
                app.activate()
                try? await Task.sleep(for: .seconds(2))
                let assistant = Assistant()
                var log = ""
                assistant.log = { log += "   \($0)\n" }
                for said in a[3...] {
                    guard let d = Display.connected().first(where: { Windows.content(on: $0)?.pid == pid }) else { log += "not in front\n"; break }
                    assistant.prepare(d)
                    try? await Task.sleep(for: .seconds(1.5)) // saying it takes about this long
                    // As macOS does for the real browser: a new tab in the window used last.
                    assistant.open = { url in
                        let p = Process(); p.executableURL = app.executableURL
                        p.arguments = ["--user-data-dir=" + a[1].drop { $0 != "=" }.dropFirst(), url.absoluteString]
                        try? p.run()
                    }
                    let here = await assistant.look(d)
                    let before = await assistant.talkedAbout(d)
                    if let v = await assistant.view(d), let q = PageQuestion.parse(said, v, before) {
                        let t = ProcessInfo.processInfo.systemUptime
                        if q.opens { let r = await assistant.click(VoiceCommand(.click, name: said, on: "best"), on: d); log += "\(said) -> \(r.worked ? "OK" : "NO") \(r.text)" }
                        else if let r = await assistant.tell(said, on: d) { if let a = r.answer { await assistant.told(r.question, a, on: d) }; log += "\(said) -> \(r.answer?.text ?? (q.here ? "not on the page" : "asks the web"))" }
                        log += ", \(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms\n"
                        Page.times = ""
                        try? await Task.sleep(for: .seconds(2))
                        continue
                    }
                    for c in VoiceCommand.direct(said, apps: Apps.names, page: here?.items ?? [], last: assistant.talk.lastField(assistant.now)) ?? [] {
                        let t = ProcessInfo.processInfo.systemUptime
                        let r: (text: String, worked: Bool) = c.action == .play ? await assistant.play(c, on: d) : c.action == .click ? await assistant.click(c, on: d) : c.action == .change ? await assistant.change(c, on: d) : c.action == .search ? await assistant.search(c, on: d) : c.action == .question ? { assistant.wondered(c.name); return ("asked", true) }() : ("not tested here: \(c.action.rawValue)", false)
                        log += "\(said) -> \(c.title) -> \(r.worked ? "OK" : "NO") \(r.text), \(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms \(Page.times)\n"
                        Page.times = ""
                    }
                    if let c = assistant.talk.chosen { log += "   list: " + assistant.talk.listed.prefix(4).enumerated().map { ($0.offset == c ? "*" : "") + $0.element.title.prefix(28) }.joined(separator: " / ") + "\n" }
                    try? await Task.sleep(for: .seconds(a[2].hasSuffix(".form") ? 0.5 : 3))
                }
                was?.activate()
                try? log.write(toFile: out, atomically: true, encoding: .utf8)
                exit(0)
            }
            NSApplication.shared.run()
        }
        // `--test act PID OUTPUT SENTENCE...`: carries these out as the app does, only while that app is in front on its screen.
        // "=N" waits. "raw close" presses the close button and nothing else, as up to 0.16.
        if a.count >= 4, a[0] == "act", let pid = Int32(a[1]) {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                let c = AppController(), was = NSWorkspace.shared.frontmostApplication
                c.testing()
                var log = ""
                @MainActor func mine() -> Windows.Window? { Windows.window(of: pid) }
                if let w = mine() { _ = await Windows.bring(w) }
                var asked: VoiceCommand?
                for said in a[3...] {
                    if said.hasPrefix("="), let s = Double(said.dropFirst()) { try? await Task.sleep(for: .seconds(s)); continue }
                    guard let d = Display.connected().first(where: { Windows.content(on: $0)?.pid == pid }) else { log += "\(said) -> the test app is not in front\n"; continue }
                    if said == "raw close" { log += "raw close -> \(Windows.rawClose(on: d))\n"; continue }
                    var plan = asked.flatMap { VoiceCommand.consents(said) ? [$0] : nil } ?? VoiceCommand.marked(said).flatMap { c.numbered ? [$0] : nil } ?? VoiceCommand.direct(said, apps: Apps.names) ?? []
                    if plan.isEmpty, let m = await c.menuItem(said, on: d) { plan = [VoiceCommand(.menu, name: m)] }
                    asked = nil
                    for step in plan {
                        guard step.action == .key || Windows.content(on: d)?.pid == pid, ![.lock, .screenOff, .sleep].contains(step.action) else { log += "\(said) -> stopped\n"; break }
                        let t = ProcessInfo.processInfo.systemUptime, r = await c.perform(step, on: d)
                        log += "\(said) -> \(step.title) -> \(r.1 ? "OK" : "NO") \(r.0), \(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms\n"
                        log += "      \(Page.times)\n"; Page.times = ""
                        if r.0.hasPrefix("Shall I") { asked = step; asked?.sure = true }
                    }
                    if plan.isEmpty { log += "\(said) -> not understood\n" }
                    if c.numbered { log += c.drawn(to: a[2] + ".png") + "\n" }
                    try? await Task.sleep(for: .seconds(0.4))
                }
                was?.activate()
                try? log.write(toFile: a[2], atomically: true, encoding: .utf8)
                exit(0)
            }
            NSApplication.shared.run()
        }
        // `--test say FOLDER`: records FOLDER/clips.json as it would be said, numbers and all.
        if a.count == 2, a[0] == "say", #available(macOS 15, *), let d = try? Data(contentsOf: URL(filePath: a[1]).appending(path: "say.json")), let all = try? JSONDecoder().decode([String].self, from: d) {
            let clips = all.enumerated().map { ["id": $0.offset, "key": "x", "words": Aloud.say($0.element)] as [String: Any] }
            try? JSONSerialization.data(withJSONObject: clips).write(to: URL(filePath: a[1]).appending(path: "clips.json"))
            exit(0)
        }
        // `--test ask QUESTION OUTPUT`: the answer, spoken too, with times.
        if a.count == 3, a[0] == "ask", #available(macOS 15, *) {
            let answers = Answers(), speaker = Speaker(), out = a[2], question = a[1]
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                let t = ProcessInfo.processInfo.systemUptime
                var log = ""
                func note(_ s: String) { log += "\(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms \(s)\n" }
                Task.detached { _ = try? await LiveVoice.shared.load() }
                for await e in answers.ask(question) {
                    if case .searching = e { speaker.say("looking") }
                    if case .sentence(let s) = e { speaker.queue(s) { note($0) } }
                    note("\(e)")
                }
                let heard = Task { while !Task.isCancelled { if speaker.quietAt > 0 { note("speaking"); return }; try? await Task.sleep(for: .milliseconds(10)) } }
                await speaker.finished()
                heard.cancel()
                note("finished speaking")
                try? log.write(toFile: out, atomically: true, encoding: .utf8)
                exit(0)
            }
            NSApplication.shared.run()
        }
        // `--test slide SCREEN next,previous OUTPUT`: slides that screen, checked as in real use.
        if a.count == 4, a[0] == "slide", let d = Display.connected().first(where: { $0.name.hasPrefix(a[1]) }) {
            let pointer = Pointer.location
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                var out = "start \(Spaces.position(on: d).map { "\($0.index + 1) of \($0.count)" } ?? "?")\n"
                Pointer.put(CGPoint(x: d.bounds.midX, y: d.bounds.midY))
                // 300 ms apart, like quick swipes.
                var all: [Task<String, Never>] = []
                for way in a[2].split(separator: ",") {
                    all.append(Task { @MainActor in
                        let t = ProcessInfo.processInfo.systemUptime, o = await Windows.slide(toNext: way == "next", on: d)
                        return "\(way): \(o.worked) \(o.text), \(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms \(Page.times)\n"
                        Page.times = ""
                    })
                    try? await Task.sleep(for: .milliseconds(300))
                }
                for one in all { out += await one.value }
                Pointer.put(pointer)
                try? out.write(toFile: a[3], atomically: true, encoding: .utf8)
                exit(0)
            }
            NSApplication.shared.run()
        }
        // `--test ACTION PID OUTPUT` acts on that app's front window, and on nothing else.
        if a.count == 3, let pid = Int32(a[1]) {
            let say = { (t: String) in try? t.write(toFile: a[2], atomically: true, encoding: .utf8); exit(0) }
            guard let d = Display.connected().first(where: { Windows.content(on: $0)?.pid == pid }) else { say("not in front"); fatalError() }
            let w = Windows()
            Task { @MainActor in
                switch a[0] {
                case "minimise": let o = await w.minimise(on: d); say("\(o.worked) \(o.text)")
                case "enlarge": let o = await w.enlarge(on: d); say("\(o.worked) \(o.text)")
                case "shrink": let o = await w.shrink(on: d); say("\(o.worked) \(o.text)")
                case "scroll": let o = Windows.scroll(on: d, pages: 0.75, down: true); try? await Task.sleep(for: .seconds(0.5)); say("\(o)")
                default: say("?")
                }
            }
            RunLoop.main.run()
        }
        exit(0)
    }
    if #available(macOS 15, *), let i = CommandLine.arguments.firstIndex(of: "--voices"), CommandLine.arguments.count > i + 1 {
        let folder = URL(filePath: CommandLine.arguments[i + 1])
        let lines = CommandLine.arguments.count > i + 2 ? Int(CommandLine.arguments[i + 2]) : nil
        if let lines { Task.detached { await LiveVoice.wear(lines); exit(0) }; RunLoop.main.run() }
        Task.detached { do { try await LiveVoice.compare(folder); exit(0) } catch { print(error); exit(1) } }
        RunLoop.main.run()
    }
    if #available(macOS 15, *), let i = CommandLine.arguments.firstIndex(of: "--voice"), CommandLine.arguments.count > i + 2, let seed = UInt64(CommandLine.arguments[i + 2]) {
        let folder = URL(filePath: CommandLine.arguments[i + 1])
        Task.detached { do { try await LiveVoice.record(folder, seed: seed); exit(0) } catch { print(error); exit(1) } }
        RunLoop.main.run()
    }
}

@available(macOS 15, *)
extension LiveVoice {
    /// `Alfred --voice CLIPS SEED`: records CLIPS/clips.json as CLIPS/NNN-SEED.wav. With checked.json there, only what was unclear.
    /// The seed only names the take: this voice says a line a little differently each time.
    static func record(_ folder: URL, seed: UInt64) async throws {
        struct Clip: Decodable { let id: Int, words: String }
        struct Checked: Decodable { let unclear: [Int] }
        let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: folder.appending(path: "clips.json")))
        let only = (try? Data(contentsOf: folder.appending(path: "checked.json"))).flatMap { try? JSONDecoder().decode(Checked.self, from: $0) }?.unclear
        for c in clips where only?.contains(c.id) ?? true {
            let to = folder.appending(path: String(format: "%03d-%d.wav", c.id, seed))
            guard !FileManager.default.fileExists(atPath: to.path), let b = try await shared.make(c.words) else { continue }
            let file = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: b.format.sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
            try file.write(from: b)
        }
    }

    /// `Alfred --voices FOLDER N`: N lines in a row, to see how often the helper falls over.
    static func wear(_ n: Int) async {
        var times: [Double] = [], failed = 0, made = 0.0, lasted = 0.0
        let names = ["Safari", "your Downloads folder", "the cheapest flight at seven thirty", "a note about the meeting on Tuesday", "Numbers"]
        for i in 0..<n {
            let t = Date()
            var first: Double?, sound = 0.0
            do { for try await b in shared.speak("Very good, Master Bruce. Here is \(names[i % names.count]), number \(i).") { first = first ?? Date().timeIntervalSince(t); sound += Double(b.frameLength) / rate } } catch { failed += 1 }
            if first == nil { failed += 1 }
            times.append(first ?? 9); made += Date().timeIntervalSince(t); lasted += sound
        }
        print("to the first sound: the first line \(Int(times[0] * 1000)) ms; made \(String(format: "%.1f", lasted / made)) times as fast as spoken"); times.sort()
        print("\(n) lines, \(failed) failed, \(await shared.starts) helpers started, median \(Int(times[n / 2] * 1000)) ms, slowest \(Int(times[n - 1] * 1000)) ms")
    }

    /// `Alfred --voices FOLDER`: some lines to judge the voice by ear.
    static func compare(_ folder: URL) async throws {
        let lines = [("1-greeting", "Ah, good evening, Master Bruce. What can I do for you?"), ("2-thinking", "Hmm. Let me see."),
                     ("3-answer", "Ah, yes. Here we are. The cheapest nonstop is Air India, at forty thousand rupees. It leaves at seven thirty five."),
                     ("4-sorry", "Ah. I'm afraid that didn't work, Master Bruce. Shall I try again?"), ("5-done", "Done, that's closed.")]
        for (name, words) in lines {
            guard let b = try await shared.make(words) else { continue }
            let f = try AVAudioFile(forWriting: folder.appending(path: "\(name).wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: b.format.sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
            try f.write(from: b)
        }
    }
}
#endif
