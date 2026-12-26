import AVFoundation
import CryptoKit
import FluidAudio

/// Alfred's voice: PocketTTS, on this Mac, for the recorded replies and for new sentences alike. It speaks as in
/// `Resources/Voice/alfred.wav`, a performance made by computer of a voice made by computer: nobody's voice was copied.
/// It never says a line quite the same way twice, and it can hesitate.
///
/// It runs as a helper: this same program with `--speak`. A fault in speech making must not take Alfred with it, and the
/// helper gives its memory back when it leaves, a few minutes later.
@available(macOS 15, *)
actor LiveVoice {
    static let shared = LiveVoice()
    /// `life` is how freely it varies; `chest` is weight low down; `crisp` is clear consonants.
    struct Manner: Codable, Sendable { var life: Float = 0.6, chest: Float = 0.35, crisp: Float = 0.25 }
    static let manner = Manner()
    private struct Request: Codable { var text = "", how = Manner(), stop = false, id = 0 }
    struct Silent: LocalizedError { var errorDescription: String? { "the voice stopped" } }
    static let rate = 24_000.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!

    private var helper: (process: Process, to: FileHandle, from: FileHandle)?
    private var leaving: Task<Void, Never>?
    private var last: Task<Void, Never>?
    /// It has spoken since Alfred was started, so the model is here and works.
    nonisolated(unsafe) private(set) static var isReady = false

    /// The sound as it is being made, ready to play: it starts long before the sentence is finished.
    /// Nothing is lost if nobody listens yet. Dropping it stops the work.
    nonisolated func speak(_ text: String, _ how: Manner = manner) -> AsyncThrowingStream<AVAudioPCMBuffer, Error> {
        AsyncThrowingStream { c in
            let work = Task { await self.next(text, how, c) }
            c.onTermination = { if case .cancelled = $0 { work.cancel(); Task { await self.hush() } } }
        }
    }

    /// Ready to speak. The first time ever this downloads the model.
    func load() async throws { if helper?.process.isRunning != true { _ = try await make("Ready.") } }

    /// The whole sentence at once.
    func make(_ text: String, _ how: Manner = manner) async throws -> AVAudioPCMBuffer? {
        var x: [Float] = []
        for try await b in speak(text, how) { x += UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)) }
        return Self.buffer(x)
    }

    /// Set by the sound as it arrives, read only after it ended.
    private final class Flag: @unchecked Sendable { var on = false }

    /// One after the other. If the helper crashed before the first sound, a new one tries once more.
    private func next(_ text: String, _ how: Manner, _ c: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation) async {
        let before = last
        let mine = Task {
            await before?.value
            guard !Task.isCancelled else { return }
            for again in [true, false] {
                let begun = Flag()
                do {
                    try await self.ask(text, how) { begun.on = true; if let b = Self.buffer($0) { c.yield(b) } }
                    return c.finish()
                } catch {
                    self.leave()
                    if begun.on || !again { return c.finish(throwing: error) }
                }
            }
        }
        last = mine
        leaving?.cancel()
        waiting += 1
        await withTaskCancellationHandler { await mine.value } onCancel: { mine.cancel() }
        waiting -= 1
        // Counts from when it is done: the first time, that includes a long download.
        guard waiting == 0 else { return }
        leaving?.cancel()
        leaving = Task { try? await Task.sleep(for: .seconds(300)); if !Task.isCancelled { self.leave() } }
    }

    private func send(_ r: Request) throws { try helper?.to.write(contentsOf: JSONEncoder().encode(r) + Data([10])) }
    private var asking = 0, waiting = 0     // the request at hand, so that a stop never hits another one
    private func hush() { try? send(Request(stop: true, id: asking)) }

    private func ask(_ text: String, _ how: Manner, _ heard: @escaping @Sendable ([Float]) -> Void) async throws {
        if helper?.process.isRunning != true { try start() }
        guard let h = helper else { throw Silent() }
        asking += 1
        try send(Request(text: text, how: how, id: asking))
        // One that hangs would keep Alfred silent for good. The first time, it may be downloading.
        let alive = Alive(), limit: Double = Self.isReady ? 25 : 1800, process = h.process
        let watch = Task.detached { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled, alive.silence > limit { process.terminate(); return } } }
        defer { watch.cancel() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    while true {
                        guard let head = try h.from.read(exactly: 4) else { throw Silent() }
                        let n = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                        alive.sign()
                        if n == 0 { Self.isReady = true; return c.resume() }
                        if n == Self.failed { throw Silent() }
                        guard n < 20_000_000, let body = try h.from.read(exactly: n * 4) else { throw Silent() }
                        heard(body.withUnsafeBytes { b in (0..<n).map { b.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } })
                    }
                } catch { c.resume(throwing: error) }
            }
        }
    }

    private static let failed = Int(UInt32.max)
    private final class Alive: @unchecked Sendable {
        private let lock = NSLock()
        private var at = ProcessInfo.processInfo.systemUptime
        func sign() { lock.withLock { at = ProcessInfo.processInfo.systemUptime } }
        var silence: Double { lock.withLock { ProcessInfo.processInfo.systemUptime - at } }
    }

    private(set) var starts = 0
    private func start() throws {
        starts += 1
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--speak"]
        // Nothing from outside may point the download elsewhere.
        p.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin"]
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        try p.run()
        helper = (p, i.fileHandleForWriting, o.fileHandleForReading)
    }
    private func leave() { try? helper?.to.close(); helper?.process.terminate(); helper = nil }

    /// The helper: a request on each line; then pieces of sound, each after its count of samples, and a zero. Ends when Alfred does.
    static func serve() async {
        // Libraries may print; only sound may go to Alfred.
        let out = FileHandle(fileDescriptor: dup(1))
        dup2(2, 1)
        let asked = Asked()
        Thread.detachNewThread {
            while let line = readLine() { if let r = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)) { r.stop ? asked.stop(r.id) : asked.add(r) } }
            exit(0)
        }
        do {
            ModelRegistry.revisionOverrides[Model.name] = Model.revision
            Model.dropDamaged()
            // All of it is here and checked before any of it is loaded.
            _ = try await PocketTtsResourceDownloader.ensureModels(language: .english, precision: .int8)
            _ = try await PocketTtsResourceDownloader.ensureMimiEncoder()
            guard Model.isGenuine() else { throw Silent() }
            let m = PocketTtsManager(language: .english, precision: .int8)
            try await m.initialize()
            let voice = try await voice(m)
            func write(_ x: [Float]) throws {
                var d = withUnsafeBytes(of: UInt32(x.count)) { Data($0) }
                x.withUnsafeBytes { d.append(contentsOf: $0) }
                try out.write(contentsOf: d)
            }
            while true {
                let r = await asked.next()
                if asked.stopped { try write([]); continue }
                var tone = Tone(r.how), silence: [Float] = [], begun = false, broke = false
                do {
                    for try await piece in try await m.synthesizeStreaming(text: r.text, voiceData: voice, temperature: r.how.life) {
                        if asked.stopped { break }
                        let x = tone.colour(piece.samples)
                        // Silence before the first word is dropped, and after the last one too.
                        guard x.contains(where: { abs($0) > 0.012 }) else { if begun { silence += x }; continue }
                        try write(silence + x)
                        begun = true; silence = []
                    }
                } catch { broke = true; FileHandle.standardError.write(Data("\(error)\n".utf8)) }
                if broke { try out.write(contentsOf: withUnsafeBytes(of: UInt32.max) { Data($0) }) } else { try write([]) }
            }
        } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }

    /// What the helper still has to say.
    private final class Asked: @unchecked Sendable {
        private let lock = NSLock(), some = DispatchSemaphore(value: 0)
        private var list: [Request] = [], now = 0, off = 0
        func add(_ r: Request) { lock.withLock { list.append(r) }; some.signal() }
        /// This one only, said already or not: whatever was asked later is still wanted.
        func stop(_ id: Int) { lock.withLock { off = max(off, id) } }
        var stopped: Bool { lock.withLock { now <= off } }
        func next() async -> Request {
            await withCheckedContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async { self.some.wait(); c.resume(returning: self.lock.withLock { let r = self.list.removeFirst(); self.now = r.id; return r }) }
            }
        }
    }

    /// Weight below about 250 Hz, where a chest resonates, and clear consonants above 2.5 kHz. At the loudness of the recorded replies.
    private struct Tone {
        let how: Manner
        init(_ how: Manner) { self.how = how }
        private var a: Float = 0, b: Float = 0, under: Float = 0, low: Float = 0
        private static func share(_ hz: Double) -> Float { Float(1 - exp(-2 * Double.pi * hz / rate)) }
        private let chest = share(250), rumble = share(45), high = share(2500)
        mutating func colour(_ x: [Float]) -> [Float] {
            x.map { v in
                a += chest * (v - a); b += chest * (a - b); under += rumble * (b - under)
                let full = v + how.chest * (b - under)
                low += high * (full - low)
                let y = (full + how.crisp * (full - low)) * gain
                return abs(y) < 0.7 ? y : (y > 0 ? 1 : -1) * (0.7 + 0.25 * tanh((abs(y) - 0.7) / 0.25))
            }
        }
    }
    private static let gain: Float = 0.74

    /// Learned from the performance each time the helper starts: a few hundredths of a second.
    private static func voice(_ m: PocketTtsManager) async throws -> PocketTtsVoiceData {
        let folder = Bundle.main.resourceURL?.appending(path: "Voice")
        let beside = URL(filePath: "Resources/Voice")     // run from the project, without the app around it
        guard let wav = [folder, beside].compactMap({ $0?.appending(path: "alfred.wav") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { throw Silent() }
        return try await m.cloneVoice(from: wav)
    }

    static func buffer(_ x: [Float]) -> AVAudioPCMBuffer? {
        guard !x.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        return b
    }
}

private extension FileHandle {
    func read(exactly n: Int) throws -> Data? {
        var d = Data()
        while d.count < n { guard let more = try read(upToCount: n - d.count), !more.isEmpty else { return nil }; d.append(more) }
        return d
    }
}

/// The voice's model: always this one version, and only if every file is exactly what it was when Alfred was made.
/// The list is made by `Voice/pin.py`.
@available(macOS 15, *)
private enum Model {
    static let name = "FluidInference/pocket-tts-coreml", revision = "c2e998e269e4d4b51f74061faddb8450cd8f9a9a"
    private static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache/fluidaudio/Models/pocket-tts")
    /// Written once all files were checked in full: after that, their sizes are enough.
    private static let checked = URL.applicationSupportDirectory.appending(path: "Alfred/voice-checked")
    private static let files: [String: (size: Int, sha: String)] = {
        let places = [Bundle.main.resourceURL?.appending(path: "Voice"), URL(filePath: "Resources/Voice")]
        guard let text = places.compactMap({ $0.flatMap { try? String(contentsOf: $0.appending(path: "model.txt"), encoding: .utf8) } }).first else { return [:] }
        return Dictionary(uniqueKeysWithValues: text.split(separator: "\n").compactMap { l in
            let p = l.split(separator: " ", maxSplits: 2).map(String.init)
            return p.count == 3 ? Int(p[1]).map { (p[2], ($0, p[0])) } : nil
        })
    }()
    private static func size(_ path: String) -> Int? { (try? FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path))?[.size] as? Int }

    /// An interrupted download leaves folders that look complete. What is not right is thrown away, and fetched again.
    static func dropDamaged() {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let whole = (try? String(contentsOf: checked, encoding: .utf8)) == revision
        guard files.contains(where: { size($0.key) != $0.value.size }) || !whole && !isGenuine() else { return }
        try? FileManager.default.removeItem(at: checked)
        for (path, want) in files where size(path) != want.size || sha(path) != want.sha {
            // The library looks only whether some folders are there, so the whole part goes: "v2.1" or the encoder.
            try? FileManager.default.removeItem(at: folder.appending(path: String(path.prefix { $0 != "/" })))
        }
    }

    static func isGenuine() -> Bool {
        if (try? String(contentsOf: checked, encoding: .utf8)) == revision, files.allSatisfy({ size($0.key) == $0.value.size }) { return true }
        guard !files.isEmpty, files.allSatisfy({ size($0.key) == $0.value.size && sha($0.key) == $0.value.sha }) else { return false }
        try? FileManager.default.createDirectory(at: checked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? revision.write(to: checked, atomically: true, encoding: .utf8)
        return true
    }

    private static func sha(_ path: String) -> String? {
        guard let f = try? FileHandle(forReadingFrom: folder.appending(path: path)) else { return nil }
        defer { try? f.close() }
        var h = SHA256()
        while let d = try? f.read(upToCount: 1 << 22), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
