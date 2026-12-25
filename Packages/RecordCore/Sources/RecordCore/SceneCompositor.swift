@preconcurrency import AVFoundation
import CoreImage

/// Tells the compositor what to draw for the whole video.
final class SceneInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let plan: ScenePlan
    let pieces: [Timeline.Piece]
    let screenTrack: CMPersistentTrackID?
    let cameraTrack: CMPersistentTrackID?
    let renderer: SceneRenderer

    init(duration: CMTime, plan: ScenePlan, screenTrack: CMPersistentTrackID?, cameraTrack: CMPersistentTrackID?, renderer: SceneRenderer) {
        timeRange = CMTimeRange(start: .zero, duration: duration)
        self.plan = plan
        self.pieces = plan.project.edits.timeline.pieces
        self.screenTrack = screenTrack
        self.cameraTrack = cameraTrack
        self.renderer = renderer
        requiredSourceTrackIDs = [screenTrack, cameraTrack].compactMap { $0.map { NSNumber(value: $0) } }
    }
}

final class SceneCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.ividi.WindowRecord.compositor", qos: .userInteractive)
    private let lock = NSLock()
    private var generation = 0

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let current = lock.withLock { generation }
        queue.async { [self] in
            guard lock.withLock({ generation }) == current else { return request.finishCancelledRequest() }
            guard let instruction = request.videoCompositionInstruction as? SceneInstruction,
                  let output = request.renderContext.newPixelBuffer() else {
                return request.finish(with: RecordError.exportFailed("frame"))
            }
            let time = Timeline.sourceTime(output: request.compositionTime.seconds, in: instruction.pieces)
            func picture(_ track: CMPersistentTrackID?) -> CIImage? {
                track.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
            }
            let size = request.renderContext.size
            let image = instruction.renderer.image(instruction.plan, at: time, screen: picture(instruction.screenTrack),
                                                   camera: picture(instruction.cameraTrack), size: size)
            SceneRenderer.tag(output)
            instruction.renderer.context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: SceneRenderer.colorSpace)
            request.finish(withComposedVideoFrame: output)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.withLock { generation += 1 }
    }
}

extension SceneRenderer {
    static func tag(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}
