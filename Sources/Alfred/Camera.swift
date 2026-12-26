import AVFoundation
import AlfredCore

/// Streams face features from one camera. Frames are analysed in memory and dropped.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    enum Face { case skipped, missing, found([Double]) }
    enum FaceRate { case off, saving, full }

    /// Called on the main queue; with every hand in the picture, or nil if nobody looked for one.
    var onFrame: ((Face, [HandFrame]?) -> Void)?

    /// Width over height of the picture. Most cameras are 16:9, some 4:3.
    private(set) var aspect = 16.0 / 9
    private let queue = DispatchQueue(label: "alfred.camera", qos: .userInteractive)
    /// The face has a queue of its own. A slow one must not cost pictures of a moving hand.
    private let faceQueue = DispatchQueue(label: "alfred.face", qos: .userInitiated)
    private let extractor = FaceFeatureExtractor()     // only used on `faceQueue`
    private let handExtractor = HandExtractor()
    // Only touched on `queue`.
    private var hands = false, faceBusy = false
    private var faceRate = FaceRate.full
    private var pacer = FacePacer()
    private var handPacer = HandPacer()

    /// How the last second or so went, for the log: pictures from the camera, and pictures lost because this was too slow.
    private(set) var pace = (came: 0, lost: 0)
    private var counting = (since: 0.0, came: 0, lost: 0)
    private func count(lost: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if lost { counting.lost += 1 } else { counting.came += 1 }
        guard now - counting.since >= 1 else { return }
        let c = counting, span = now - c.since
        counting = (now, 0, 0)
        guard span < 2 else { return }
        DispatchQueue.main.async { [weak self] in self?.pace = (Int((Double(c.came) / span).rounded()), Int((Double(c.lost) / span).rounded())) }
    }
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) { count(lost: true) }

    static func available() -> [AVCaptureDevice] {
        // External first: a webcam on the main monitor sees where you look best.
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera],
                                                   mediaType: .video, position: .unspecified).devices
        // A virtual camera (OBS and the like) shows whatever it is told to, so never by itself.
        let real = all.filter { $0.transportType != 0x76697274 }, virtual = all.filter { $0.transportType == 0x76697274 } // 'virt'
        return real.filter { $0.deviceType == .external } + real.filter { $0.deviceType != .external } + virtual
    }

    func start(_ device: AVCaptureDevice, hands: Bool, face: FaceRate) {
        queue.async { [self] in
            self.hands = hands
            faceRate = face
            pacer = FacePacer()
            if (session.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID != device.uniqueID {
                session.beginConfiguration()
                session.inputs.forEach(session.removeInput)
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                if session.outputs.isEmpty {
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: queue)
                    if session.canAddOutput(output) { session.addOutput(output) }
                }
                session.commitConfiguration()
            }
            if !session.isRunning { session.startRunning() }
            hurry(device)
        }
    }

    /// In dim light cameras take fewer pictures, for brighter ones. A darker picture with a sharp hand is worth more here.
    /// Some webcams decide this themselves and do not listen.
    private func hurry(_ device: AVCaptureDevice) {
        let full = CMTime(value: 1, timescale: 30)
        guard let range = device.activeFormat.videoSupportedFrameRateRanges.first(where: { $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.9 }),
              (try? device.lockForConfiguration()) != nil else { return }
        let t = range.minFrameRate == range.maxFrameRate ? range.minFrameDuration : full // some offer fixed rates only
        device.activeVideoMinFrameDuration = t
        device.activeVideoMaxFrameDuration = t
        device.unlockForConfiguration()
    }

    /// Look at every frame for a moment if you may be switching screens.
    func gaze(changing: Bool) {
        queue.async { [self] in pacer.read(at: ProcessInfo.processInfo.systemUptime, changing: changing) }
    }

    /// A camera that was pulled out and comes back has the same name, but its old connection stays dead.
    func forgetLost() {
        queue.async { [self] in
            for case let i as AVCaptureDeviceInput in session.inputs where !i.device.isConnected { session.beginConfiguration(); session.removeInput(i); session.commitConfiguration() }
        }
    }

    func stop() {
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        count(lost: false)
        let shape = Double(CVPixelBufferGetWidth(pixels)) / Double(max(1, CVPixelBufferGetHeight(pixels)))
        if !faceBusy, faceRate == .full || (faceRate == .saving && pacer.isDue(at: now, hand: hands && handPacer.isActive(at: now))) {
            faceBusy = true
            pacer.checked(at: now)
            faceQueue.async { [self] in
                let face = autoreleasepool { extractor.extract(from: pixels) }.map(Face.found) ?? .missing
                queue.async { [self] in faceBusy = false }
                DispatchQueue.main.async { [weak self] in self?.aspect = shape; self?.onFrame?(face, nil) }
            }
        }
        guard hands, handPacer.isDue(at: now) else {
            return DispatchQueue.main.async { [weak self] in self?.onFrame?(.skipped, nil) }
        }
        let seen = autoreleasepool { handExtractor.extract(from: pixels, at: now) }
        handPacer.checked(at: now, seen.max { ($0[.indexTip]?.y ?? 0) < ($1[.indexTip]?.y ?? 0) })
        DispatchQueue.main.async { [weak self] in self?.onFrame?(.skipped, seen) }
    }
}
