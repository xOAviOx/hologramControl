import CoreGraphics
import CoreMedia
import Vision

/// Finds hands with Apple's on-device Vision framework. Not thread safe: use it from one queue.
public final class HandDetector {
    private let request = VNDetectHumanHandPoseRequest()
    private let minimumConfidence: Float = 0.3

    public init() {
        request.maximumHandCount = 2
    }

    /// - Parameter mirrored: true when the camera already flipped the image like a mirror.
    public func hands(in buffer: CMSampleBuffer, mirrored: Bool) throws -> HandFrame? {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return nil }
        let aspect = CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        let handler = VNImageRequestHandler(cmSampleBuffer: buffer)
        return HandFrame(time: time, hands: try detect(handler, aspect: aspect, mirrored: mirrored), aspect: aspect)
    }

    public func hands(in image: CGImage, mirrored: Bool) throws -> [Hand] {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        return try detect(VNImageRequestHandler(cgImage: image), aspect: aspect, mirrored: mirrored)
    }

    private func detect(_ handler: VNImageRequestHandler, aspect: CGFloat, mirrored: Bool) throws -> [Hand] {
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let points = try? observation.recognizedPoints(.all) else { return nil }
            var joints: [Joint: CGPoint] = [:]
            for joint in Joint.allCases {
                guard let point = points[joint.visionName], point.confidence >= minimumConfidence else { continue }
                let x = mirrored ? point.location.x : 1 - point.location.x
                joints[joint] = CGPoint(x: x * aspect, y: 1 - point.location.y)
            }
            return Hand(joints: joints)
        }
    }
}

extension Joint {
    fileprivate var visionName: VNHumanHandPoseObservation.JointName {
        switch self {
        case .wrist: .wrist
        case .thumbCMC: .thumbCMC
        case .thumbMP: .thumbMP
        case .thumbIP: .thumbIP
        case .thumbTip: .thumbTip
        case .indexMCP: .indexMCP
        case .indexPIP: .indexPIP
        case .indexDIP: .indexDIP
        case .indexTip: .indexTip
        case .middleMCP: .middleMCP
        case .middlePIP: .middlePIP
        case .middleDIP: .middleDIP
        case .middleTip: .middleTip
        case .ringMCP: .ringMCP
        case .ringPIP: .ringPIP
        case .ringDIP: .ringDIP
        case .ringTip: .ringTip
        case .littleMCP: .littleMCP
        case .littlePIP: .littlePIP
        case .littleDIP: .littleDIP
        case .littleTip: .littleTip
        }
    }
}
