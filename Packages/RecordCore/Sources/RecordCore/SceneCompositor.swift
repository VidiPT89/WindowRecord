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
    private let pieces: [Timeline.Piece]
    private let lead: Double
    private let content: Double
    let screenTrack: CMPersistentTrackID?
    let cameraTrack: CMPersistentTrackID?
    let renderer: SceneRenderer

    init(duration: CMTime, plan: ScenePlan, screenTrack: CMPersistentTrackID?, cameraTrack: CMPersistentTrackID?, renderer: SceneRenderer) {
        timeRange = CMTimeRange(start: .zero, duration: duration)
        self.plan = plan
        pieces = plan.project.edits.timeline.pieces
        lead = plan.project.lead
        content = pieces.last?.outputEnd ?? 0
        self.screenTrack = screenTrack
        self.cameraTrack = cameraTrack
        self.renderer = renderer
        requiredSourceTrackIDs = [screenTrack, cameraTrack].compactMap { $0.map { NSNumber(value: $0) } }
    }

    /// What there is to draw at a time of the finished video.
    func moment(at output: Double) -> (source: Double, card: CardMoment?) {
        let edits = plan.project.edits, source = Timeline.sourceTime(output: max(0, output - lead), in: pieces)
        if output < lead { return (source, CardMoment(card: edits.opening, elapsed: output, isOpening: true)) }
        if plan.project.tail > 0, output >= lead + content { return (source, CardMoment(card: edits.closing, elapsed: output - lead - content, isOpening: false)) }
        return (source, nil)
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
            let (time, card) = instruction.moment(at: request.compositionTime.seconds)
            func picture(_ track: CMPersistentTrackID?) -> CIImage? {
                track.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
            }
            let size = request.renderContext.size
            let image = instruction.renderer.image(instruction.plan, at: time, screen: picture(instruction.screenTrack),
                                                   camera: picture(instruction.cameraTrack), card: card, size: size)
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
