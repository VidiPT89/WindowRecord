import CoreImage
import Foundation
import Vision

/// Finds the person in front of the camera, on this Mac.
final class PersonMask: @unchecked Sendable {
    private let lock = NSLock()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    /// The camera is slower than the video, so the same picture comes more than once.
    private var recent: [(frame: CVPixelBuffer, mask: CIImage?)] = []

    /// White where the person is, with the size of the picture. Nil when it cannot be worked out.
    func mask(for image: CIImage, context: CIContext) -> CIImage? {
        lock.withLock {
            guard let frame = image.pixelBuffer else {
                return context.createCGImage(image, from: image.extent).flatMap { find(VNImageRequestHandler(cgImage: $0), extent: image.extent) }
            }
            if let known = recent.first(where: { $0.frame === frame }) { return known.mask }
            let mask = find(VNImageRequestHandler(cvPixelBuffer: frame), extent: image.extent)
            recent = [(frame, mask)] + recent.prefix(2)
            return mask
        }
    }

    private func find(_ handler: VNImageRequestHandler, extent: CGRect) -> CIImage? {
        guard (try? handler.perform([request])) != nil, let result = request.results?.first?.pixelBuffer else { return nil }
        // Numbers and not colours: nothing may brighten or darken them.
        let mask = CIImage(cvPixelBuffer: result, options: [.colorSpace: NSNull()])
        return mask.transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width, y: extent.height / mask.extent.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }
}
