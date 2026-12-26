#if TOOLS
import AppKit
import AVFoundation
import AlfredCore

/// `--test talk tap|keep|doze OUTPUT FILE|=SECONDS...`: plays recordings into the real listener as if spoken, on a made-up
/// flights page, and writes what would have been done and when. Nothing is really done.
@available(macOS 26, *)
@MainActor
enum Rehearsal {
    static func run(_ how: String, _ out: String, _ script: [String]) async {
        let page = [PageItem(.button, "Change ticket type. Round trip", value: "Round trip", opens: true), PageItem(.button, "1 passenger, change number of passengers.", opens: true), PageItem(.button, "Change seating class. Economy", value: "Economy", opens: true),
                    PageItem(.field, "Where from?", value: "Hyderabad", opens: true), PageItem(.field, "Where to?", opens: true), PageItem(.field, "Departure", value: "Tue, Jan 5"), PageItem(.field, "Return", value: "Sat, Jan 9"), PageItem(.button, "Search")]
        let v = Voice(), began = ProcessInfo.processInfo.systemUptime
        var mic: Listener?, log = "", spoke = 0.0, talk = Conversation()
        func note(_ s: String) { log += String(format: "%6.2f s  ", ProcessInfo.processInfo.systemUptime - began) + s + "\n" }
        v.open = { mic = $0 }
        v.display = { Display.connected().last }
        v.page = { _ in Voice.Here(items: page, last: talk.lastField(ProcessInfo.processInfo.systemUptime), title: "Flights") }
        v.speaks = false
        // `page=FILE.json` first: on that saved page, with spoken answers, silently.
        var script = script, asked = PageTalk()
        if let f = script.first, f.hasPrefix("page="), let d = try? Data(contentsOf: URL(filePath: String(f.dropFirst(5)))), let copy = try? JSONDecoder().decode(PageCopy.self, from: d) {
            script.removeFirst()
            let view = copy.view
            func now() -> Double { ProcessInfo.processInfo.systemUptime }
            v.page = { _ in Voice.Here(items: copy.items, last: nil, title: copy.title, view: view, talk: asked.fresh(now(), "")) }
            v.tell = { said, _ in
                let before = asked.fresh(now(), "")
                guard let q = PageQuestion.parse(said, view, before) else { return nil }
                if let a = view.answer(q, before) { return (q, a) }
                return (q, (try? await VoiceBrain.read(said, view, entry: view.entry(for: q, before))).flatMap { $0 }.map { PageAnswer(text: $0) })
            }
            v.told = { q, a, _ in asked.said(q, a.entry, page: "", now: now()); note(String(format: "ANSWERS %@  (%.2f s after the last sound)", a.text, now() - spoke)) }
            v.speaks = true
            v.speaker.volume = 0
        }
        v.answersOn = false
        v.log = { if !$0.hasPrefix("voice ") { note("   (\($0))" + ($0 == "voice: speaking" ? String(format: " %.2f s after the last sound", ProcessInfo.processInfo.systemUptime - spoke) : "")) } }
        v.perform = { c, _ in
            note(String(format: "DOES %@, %.2f s after the last sound", c.title, ProcessInfo.processInfo.systemUptime - spoke))
            if c.action == .change { talk.changed(c.name, now: ProcessInfo.processInfo.systemUptime); if c.on.isEmpty { return ("Change it to what?", false) } }
            try? await Task.sleep(for: .seconds(0.8))
            return (c.title, true)
        }
        v.prepare()
        try? await Task.sleep(for: .seconds(1.5))
        if how != "tap" { v.keep(true, quietly: how == "doze") }

        var clock = 0.0, converters: [Double: AVAudioConverter] = [:]
        func play(_ f: AVAudioFile?, _ seconds: Double) async {
            let format = f?.processingFormat ?? AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!, rate = format.sampleRate
            let start = ProcessInfo.processInfo.systemUptime
            clock = 0
            while clock < seconds {
                let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
                if let f { guard f.framePosition < f.length, (try? f.read(into: b)) != nil else { break } } else { b.frameLength = 512; for i in 0..<512 { b.floatChannelData![0][i] = .random(in: -0.001...0.001) } }
                let db = Microphone.loudness(b)
                if db > -45 { spoke = ProcessInfo.processInfo.systemUptime }
                if let m = mic {
                    m.sounded(db)
                    if converters[rate] == nil { converters[rate] = AVAudioConverter(from: format, to: m.format) }
                    if let c = Listener.convert(b, converters[rate]!) { m.input.yield(.init(buffer: c)) }
                }
                clock += Double(b.frameLength) / rate
                let ahead = start + clock - ProcessInfo.processInfo.systemUptime
                if ahead > 0 { try? await Task.sleep(for: .seconds(ahead)) }
            }
        }
        for s in script {
            if s.hasPrefix("=") { await play(nil, Double(s.dropFirst()) ?? 1); continue }
            if s == "stop" { v.stop(); note("(Escape twice)"); continue }
            if how == "tap" { mic = nil; v.press(); v.release(); while mic == nil { try? await Task.sleep(for: .milliseconds(5)) } }
            note("says \(URL(filePath: s).deletingPathExtension().lastPathComponent)")
            if let f = try? AVAudioFile(forReading: URL(filePath: s)) { await play(f, 60) } else { note("cannot read it") }
            if how == "tap" { await play(nil, 4.5) }
        }
        note("end, \(v.kept ? "still listening" : "not listening")")
        try? log.write(toFile: out, atomically: true, encoding: .utf8)
        exit(0)
    }
}
#endif
