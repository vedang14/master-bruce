@preconcurrency import AVFoundation
import AlfredCore
import Speech

/// Turns the microphone into text on this Mac. Sound is never saved or sent anywhere.
/// Uses the dictation recogniser and tells it to finish at every pause: the full sentence is then there about 0.25 s
/// after your last sound. SpeechTranscriber hands out text only once a second.
/// Everything slow happens in `make`, ahead of time, so that opening the microphone is all that is left when you call.
@available(macOS 26, *)
@MainActor
final class Listener {
    enum Failure: LocalizedError {
        case noMicrophone, language
        var errorDescription: String? {
            switch self {
            case .noMicrophone: return "No microphone found"
            case .language: return "Speech recognition doesn't support this Mac's language"
            }
        }
    }

    /// Everything heard since the last `clear`, after each change.
    var onText: ((String) -> Void)?
    /// Loudness, 0...1, about 20 times a second.
    var onLevel: ((Double) -> Void)?
    /// The microphone was unplugged or changed.
    var onLost: (() -> Void)?

    let format: AVAudioFormat
    let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let microphone = Microphone()
    private let ears = Ears()
    /// Hears nothing until then, while Alfred itself is speaking.
    func deaf(until t: Double) { ears.closedUntil = t }
    private var results: Task<Void, Never>?
    private var settled = "", latest = ""
    private(set) var lastSound = 0.0            // when you last made a sound, as system uptime
    private(set) var complete = true            // you paused, and every word up to there has arrived
    private var quietLevel = -50.0, finished = true
    private var heardTo = 0.0, ignoreBefore = 0.0   // seconds of sound

    static func make(names: [String]) async throws -> Listener {
        // The commands are English, so on a German Mac too.
        var locale = Locale.current.language.languageCode == .english ? await DictationTranscriber.supportedLocale(equivalentTo: Locale.current) : nil
        if locale == nil { locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure.language }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
        // Only the first time: macOS downloads the speech model for your language.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Failure.language }
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let context = AnalysisContext()
        context.contextualStrings[.general] = names
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let me = Listener(analyzer, format, input)
        me.results = Task { [weak me] in
            do {
                for try await r in transcriber.results {
                    me?.heard(String(r.text.characters), from: r.range.start.seconds, to: r.range.end.seconds, final: r.isFinal)
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: stream)
        return me
    }

    private init(_ analyzer: SpeechAnalyzer, _ format: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation) {
        self.analyzer = analyzer
        self.format = format
        self.input = input
    }

    func openMicrophone() async throws {
        try await microphone.start(format, input, ears, level: { loudness in
            Task { @MainActor [weak self] in self?.sounded(loudness) }
        }, lost: {
            Task { @MainActor [weak self] in self?.onLost?() }
        })
    }

    /// Loudness in decibels. Speech is what stands out from the room's own noise, however noisy the room.
    func sounded(_ db: Double) {
        quietLevel = db < quietLevel ? quietLevel + (db - quietLevel) * 0.3 : quietLevel + min(db - quietLevel, 10) * 0.004
        let now = ProcessInfo.processInfo.systemUptime
        if db > max(quietLevel + 10, -58) {
            lastSound = now
            finished = false
            complete = false
        } else if !finished, now - lastSound > 0.22 {
            finished = true
            Task {
                try? await analyzer.finalize(through: nil)
                if finished { complete = true }
            }
        }
        onLevel?(min(max((db - quietLevel - 6) / 28, 0), 1))
    }

    private func heard(_ text: String, from: Double, to: Double, final: Bool) {
        // The final wording of something already dealt with must not count again.
        guard from >= ignoreBefore - 0.01 else { return }
        heardTo = max(heardTo, to)
        if final { settled += text; latest = "" } else { latest = text }
        onText?((settled + latest).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Drops talk that was not for Alfred, so that listening all day does not pile up text.
    func forget() { if latest.isEmpty { settled = "" } }

    /// What was said so far is dealt with; keep listening for the next thing.
    func clear() {
        ignoreBefore = heardTo
        settled = ""
        latest = ""
        Task { [analyzer] in try? await analyzer.finalize(through: nil) }
    }

    func close() {
        microphone.stop()
        onText = nil
        onLevel = nil
        onLost = nil
        input.finish()
        results?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    nonisolated static func convert(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let room = AVAudioFrameCount(Double(buffer.frameLength) * converter.outputFormat.sampleRate / converter.inputFormat.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        return out.frameLength > 0 ? out : nil
    }
}

final class Ears: @unchecked Sendable {
    private let lock = NSLock()
    private var until = 0.0
    var closedUntil: Double { get { lock.withLock { until } } set { lock.withLock { until = newValue } } }
    var open: Bool { ProcessInfo.processInfo.systemUptime >= closedUntil }
}

/// Owns the audio engine on its own queue: starting it takes a moment and must not hold up what you see.
@available(macOS 26, *)
final class Microphone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "alfred.microphone", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start(_ wanted: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation, _ ears: Ears,
               level: @escaping @Sendable (Double) -> Void, lost: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    let engine = AVAudioEngine(), node = engine.inputNode, native = node.outputFormat(forBus: 0)
                    guard native.sampleRate > 0, native.channelCount > 0, let converter = AVAudioConverter(from: native, to: wanted) else { throw Listener.Failure.noMicrophone }
                    node.installTap(onBus: 0, bufferSize: 1024, format: native) { buffer, _ in
                        guard ears.open else { return }
                        level(Self.loudness(buffer))
                        if let out = Listener.convert(buffer, converter) { input.yield(AnalyzerInput(buffer: out)) }
                    }
                    engine.prepare()
                    try engine.start()
                    observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in lost() }
                    self.engine = engine
                    done.resume()
                } catch { done.resume(throwing: error) }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if let observer { NotificationCenter.default.removeObserver(observer) }
            engine?.inputNode.removeTap(onBus: 0)
            engine?.stop()
            engine = nil
        }
    }

    static func loudness(_ b: AVAudioPCMBuffer) -> Double {
        guard let s = b.floatChannelData?[0], b.frameLength > 0 else { return -90 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += s[i] * s[i] }
        return 10 * log10(Double(sum) / Double(b.frameLength) + 1e-9)
    }
}
