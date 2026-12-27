import AVFoundation
import HologramCore

enum CameraError: LocalizedError {
    case noCamera
    case cannotConfigure

    var errorDescription: String? {
        switch self {
        case .noCamera: "No camera found"
        case .cannotConfigure: "The camera couldn't be started"
        }
    }
}

/// Runs the camera and hand detection on a private queue. Frames are analyzed and thrown away, never
/// saved or sent anywhere.
///
/// Unchecked because every mutable property is only touched on `queue`.
final class CameraTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let frames: AsyncStream<HandFrame>

    private let continuation: AsyncStream<HandFrame>.Continuation
    private let queue = DispatchQueue(label: "local.hologramcontrol.camera", qos: .userInteractive)
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let detector = HandDetector()
    private var isConfigured = false
    private var isMirrored = false
    private var emptyFrames = 0

    override init() {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(4))
        super.init()
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    self.session.startRunning()
                    result.resume()
                } catch {
                    result.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    private func configure() throws {
        guard !isConfigured else { return }

        // Center Stage pans and zooms to follow the user's face, which would drag the cursor along.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
        else { throw CameraError.noCamera }
        let input = try AVCaptureDeviceInput(device: camera)

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { throw CameraError.cannotConfigure }
        session.addInput(input)
        session.addOutput(output)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
            isMirrored = true
        }
        isConfigured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // With no hand in view for a second, look at every third frame to save battery.
        if emptyFrames > 30, !emptyFrames.isMultiple(of: 3) {
            emptyFrames += 1
            return
        }
        guard let frame = try? detector.hands(in: buffer, mirrored: isMirrored) else { return }
        emptyFrames = frame.hands.isEmpty ? emptyFrames + 1 : 0
        continuation.yield(frame)
    }
}
