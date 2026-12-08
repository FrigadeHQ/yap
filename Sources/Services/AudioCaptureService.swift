import AVFoundation

/// Records from one microphone through an `AVCaptureSession`, which opens only
/// that device. An `AVAudioEngine` input node connects the system default input
/// as soon as it is created, even when another microphone is chosen afterwards;
/// with Bluetooth headphones as the default, that alone switches them into their
/// call profile and interrupts whatever they are playing.
final class AudioCaptureService: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    /// Called on the capture queue for each captured buffer.
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    /// Called on the capture queue with a normalized 0...1 level.
    var onLevel: ((Float) -> Void)?
    /// The UID of the microphone to record from; nil records from the system
    /// default input. Read on every start, and again when the microphone goes
    /// away mid-dictation, so recording carries on with the next one.
    var inputDeviceUID: () -> String? = { nil }

    private(set) var isRunning = false
    private var session: AVCaptureSession?
    private var disconnectObserver: NSObjectProtocol?
    private let queue = DispatchQueue(label: "com.frigade.yap.capture")

    /// Mono 32-bit float at 16 kHz. The capture output converts to it from
    /// whatever the device delivers, so a device's own rate or channel count
    /// never reaches the analyzer's converter.
    private static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    func start() throws {
        try startSession()
        isRunning = true
        observeDisconnect()
    }

    /// Dropping the session closes the device, which is what lets Bluetooth
    /// headsets leave their low-quality call mode between dictations.
    func stop() {
        removeDisconnectObserver()
        session?.stopRunning()
        session = nil
        isRunning = false
    }

    private func startSession() throws {
        let chosen = inputDeviceUID().flatMap(AVCaptureDevice.init(uniqueID:)).flatMap { $0.isConnected ? $0 : nil }
        guard let device = chosen ?? AVCaptureDevice.default(for: .audio) else {
            throw CaptureError.noMicrophone
        }

        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()

        // Configuring and starting can raise Objective-C exceptions on a bad
        // device state. Swift cannot catch those, and unhandled they crash the
        // app, so fail the start cleanly instead.
        var added = false
        let raised = YapRunCatchingExceptions { [self] in
            output.audioSettings = Self.settings
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
            added = true
            session.startRunning()
        }
        if let raised { throw raised }
        guard added, session.isRunning else { throw CaptureError.couldNotStart(device.localizedName) }
        self.session = session
    }

    /// When the microphone in use goes away, carry on with the next one.
    private func observeDisconnect() {
        disconnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self, self.isRunning, let session = self.session,
                  let device = notification.object as? AVCaptureDevice,
                  session.inputs.contains(where: { ($0 as? AVCaptureDeviceInput)?.device == device })
            else { return }

            session.stopRunning()
            self.session = nil
            do {
                try self.startSession()
            } catch {
                NSLog("Yap: could not continue on another microphone: \(error.localizedDescription)")
                self.removeDisconnectObserver()
                self.isRunning = false
            }
        }
    }

    private func removeDisconnectObserver() {
        guard let disconnectObserver else { return }
        NotificationCenter.default.removeObserver(disconnectObserver)
        self.disconnectObserver = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = Self.pcmBuffer(from: sampleBuffer) else { return }
        onBuffer?(buffer)
        onLevel?(AudioLevel.normalized(from: buffer))
    }

    private static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sampleBuffer.formatDescription else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }

    enum CaptureError: LocalizedError {
        case noMicrophone
        case couldNotStart(String)

        var errorDescription: String? {
            switch self {
            case .noMicrophone: "No microphone is connected."
            case .couldNotStart(let name): "Could not start recording from \(name)."
            }
        }
    }
}
