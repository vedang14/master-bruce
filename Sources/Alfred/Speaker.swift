import AVFoundation
import AlfredCore

/// Says briefly what was done, with recordings of a natural voice. Making that voice on the spot takes seconds; a recording starts at once.
@MainActor
final class Speaker {
    private struct Clip: Decodable { let file: String, words: String }
    private let folder = Bundle.main.resourceURL?.appending(path: "Replies")
    private lazy var clips: [String: [Clip]] = {
        guard let folder, let d = try? Data(contentsOf: folder.appending(path: "replies.json")) else { return [:] }
        return (try? JSONDecoder().decode([String: [Clip]].self, from: d)) ?? [:]
    }()
    var volume: Float = 0.85                     // silent in rehearsals
    private var lastSaid: [String: String] = [:]
    private var player: AVAudioPlayer?

    /// Reads the list, so the first reply is not late.
    func prepare() { _ = clips }
    func has(_ key: String) -> Bool { clips[key] != nil }

    /// How long it takes to say, in seconds. Never the same words twice running if there is another way to say it.
    @discardableResult
    func say(_ key: String?) -> Double {
        guard let key, let folder, let ways = clips[key], !ways.isEmpty else { return 0 }
        stop()
        let clip = ways.filter { $0.file != lastSaid[key] }.randomElement() ?? ways[0]
        lastSaid[key] = clip.file
        guard let p = try? AVAudioPlayer(contentsOf: folder.appending(path: clip.file)) else { return 0 }
        p.volume = volume
        player = p
        guard p.play() else { return 0 }
        onSound?(ProcessInfo.processInfo.systemUptime + p.duration + 0.25)
        return p.duration
    }

    /// Told until when there will be sound; 0 when it stops.
    var onSound: ((Double) -> Void)?

    func stop() { onSound?(0); player?.stop(); player = nil; turn += 1; quietAt = 0; if let node { node.stop(); engine.stop() } }

    // MARK: new sentences

    private let engine = AVAudioEngine()
    private var node: AVAudioPlayerNode?
    private var turn = 0                         // a new one makes whatever is still being prepared pointless
    private var queue: Task<Void, Never>?
    private(set) var quietAt = 0.0               // when the queued sentences will have been said
    var talking: Bool { player?.isPlaying == true || ProcessInfo.processInfo.systemUptime < quietAt + 0.3 }

    /// Begun while you are still pausing, so that it can be said at once.
    private var ready: (text: String, sound: Any)?
    func getReady(_ text: String) {
        guard #available(macOS 15, *), LiveVoice.isReady, ready?.text != text else { return }
        ready = (text, LiveVoice.shared.speak(Self.unnamed(text)))
    }
    /// The name would sound like a call.
    private static func unnamed(_ s: String) -> String { s.replacingOccurrences(of: "Alfred", with: "your butler") }

    /// Says these one after the other, with a breath in between. Returns at once.
    func queue(_ text: String, log: ((String) -> Void)? = nil) {
        // While the voice is still being fetched the first time, the words on the screen must do.
        guard #available(macOS 15, *), LiveVoice.isReady else { ready = nil; return }
        // Begins to be made now, while the one before is still being said.
        let sound = ready?.text == text ? ready?.sound as? AsyncThrowingStream<AVAudioPCMBuffer, Error> : nil
        ready = nil
        let mine = turn, before = queue, stream = sound ?? LiveVoice.shared.speak(Self.unnamed(text))
        queue = Task {
            await before?.value
            guard turn == mine else { return }
            do {
                // An answer spoken long after it was shown is worse than one that is only shown.
                let first = First()
                let work = Task {
                    for try await b in stream {
                        guard turn == mine, !Task.isCancelled else { return }
                        if !first.come { log?("voice: speaking") }
                        try play(b, continues: first.come)
                        first.come = true
                    }
                }
                let limit = Task {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, !first.come { log?("voice: too late to speak"); work.cancel() }
                }
                defer { limit.cancel() }
                try await work.value
            } catch { log?("voice: could not speak: \(error.localizedDescription)") }
        }
    }
    private final class First { var come = false }
    /// Everything has been handed over and said.
    func finished() async {
        let mine = turn
        await queue?.value
        while turn == mine, talking { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func play(_ b: AVAudioPCMBuffer, continues: Bool) throws {
        let node = self.node ?? AVAudioPlayerNode()
        if self.node == nil {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: b.format)
            self.node = node
        }
        if !engine.isRunning { try engine.start(); node.volume = volume }
        let now = ProcessInfo.processInfo.systemUptime
        // Not over the "let me check" that may still be playing.
        let wait = continues ? 0 : max(0, (player?.isPlaying == true ? player!.duration - player!.currentTime + 0.25 : 0), quietAt > now ? 0.28 : 0)
        if wait > 0, let gap = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(wait * b.format.sampleRate)) {
            gap.frameLength = gap.frameCapacity
            memset(gap.floatChannelData![0], 0, Int(gap.frameLength) * 4)
            node.scheduleBuffer(gap)
        }
        node.scheduleBuffer(b)
        node.play()
        quietAt = max(now, quietAt) + wait + Double(b.frameLength) / b.format.sampleRate
        onSound?(quietAt + 0.3)
    }
}
