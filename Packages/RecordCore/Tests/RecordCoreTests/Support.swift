import CoreGraphics
import CoreImage
import Foundation
@testable import RecordCore

/// A temporary folder that goes away with the test.
final class TempFolder {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("RecordCoreTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

enum Sample {
    static let size = CGSize(width: 480, height: 300)

    static func recording(in folder: URL, duration: Double = 2, camera: Bool = true, microphone: Bool = true) async throws -> (RecordingPackage, Project) {
        try await DemoSource.make(.poster, name: "Sample", in: folder, size: size, duration: duration, frameRate: 15, camera: camera, microphone: microphone)
    }

    static func project(duration: Double = 10, size: CGSize = CGSize(width: 1600, height: 1000)) -> Project {
        var project = Project()
        project.duration = duration
        project.pixelWidth = size.width
        project.pixelHeight = size.height
        project.scale = 1
        project.media.screen = "screen.mov"
        project.edits.timeline = Timeline(duration: duration)
        return project
    }

    static func click(_ t: Double, _ x: Double, _ y: Double) -> TimedPoint { TimedPoint(t: t, p: CGPoint(x: x, y: y)) }

    static func events(_ clicks: [TimedPoint], moves: [TimedPoint] = []) -> EventTrack {
        EventTrack(moves.map { RecordedEvent(t: $0.t, kind: .move, point: $0.p) } + clicks.map { RecordedEvent(t: $0.t, kind: .down, point: $0.p) })
    }
}

/// Reads single pixels of a rendered image, counted from the top left.
struct Pixels {
    let width: Int, height: Int
    private let data: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        self.data = data
    }

    subscript(x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
        let index = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return (Int(data[index]), Int(data[index + 1]), Int(data[index + 2]))
    }

    /// Mean difference for each channel, 0...255.
    func difference(from other: Pixels) -> Double {
        guard width == other.width, height == other.height else { return 255 }
        return zip(data, other.data).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(data.count)
    }
}

/// Drawn with the processor, so the results do not depend on the graphics card.
let testRenderer = SceneRenderer(software: true)
