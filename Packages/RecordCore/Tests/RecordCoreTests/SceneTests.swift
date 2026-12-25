import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import RecordCore

/// Pictures with known answers. A few levels of difference are allowed for rounding.
struct SceneTests {
    private let size = CGSize(width: 800, height: 500)
    private let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))

    private func near(_ a: (r: Int, g: Int, b: Int), _ b: (Int, Int, Int), within tolerance: Int = 6) -> Bool {
        abs(a.r - b.0) <= tolerance && abs(a.g - b.1) <= tolerance && abs(a.b - b.2) <= tolerance
    }

    private func render(_ project: Project, events: EventTrack = EventTrack(), at time: Double = 1, screen: CIImage? = nil, camera: CIImage? = nil) throws -> Pixels {
        let plan = ScenePlan(project: project, events: events)
        return Pixels(try #require(testRenderer.cgImage(plan, at: time, screen: screen ?? red, camera: camera, size: size)))
    }

    private func plain() -> Project {
        var project = Sample.project()
        project.edits.look = LookPreset.plain.look
        return project
    }

    /// Left half green, right half blue; the top quarter is white.
    private var quarters: CIImage {
        func block(_ color: CIColor, _ rect: CGRect) -> CIImage { CIImage(color: color).cropped(to: rect) }
        return block(.white, CGRect(x: 0, y: 750, width: 1600, height: 250))
            .composited(over: block(.green, CGRect(x: 0, y: 0, width: 800, height: 1000)))
            .composited(over: block(.blue, CGRect(x: 800, y: 0, width: 800, height: 1000)))
    }

    @Test func backgroundContentAndCorners() throws {
        var project = Sample.project()
        project.edits.look = Look(background: Background(kind: .color, colors: [RGB(0, 0, 1)]), padding: 0.1, cornerRadius: 0.1, shadow: 0)
        let pixels = try render(project)
        #expect(near(pixels[5, 5], (0, 0, 255)))
        #expect(near(pixels[400, 250], (255, 0, 0)))
        // Ten per cent of 500 is a margin of 50, so 80 at the sides to keep the shape.
        #expect(near(pixels[400, 45], (0, 0, 255)))
        #expect(near(pixels[400, 55], (255, 0, 0)))
        #expect(near(pixels[82, 52], (0, 0, 255)), "the corner is not round")
    }

    @Test func thePictureIsTheRightWayUp() throws {
        let pixels = try render(plain(), screen: quarters)
        #expect(near(pixels[200, 40], (255, 255, 255)))
        #expect(near(pixels[200, 400], (0, 255, 0)))
        #expect(near(pixels[600, 400], (0, 0, 255)))
    }

    @Test func aCropUsesOnlyThatPart() throws {
        var project = plain()
        // Below the white band, a little on each side of the middle.
        project.edits.canvas.crop = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        #expect(project.edits.canvas.size(source: project.pixelSize) == CGSize(width: 800, height: 500))
        let pixels = try render(project, screen: quarters)
        #expect(near(pixels[200, 3], (0, 255, 0)) && near(pixels[390, 496], (0, 255, 0)))
        #expect(near(pixels[410, 3], (0, 0, 255)) && near(pixels[796, 250], (0, 0, 255)))

        // A zoom outside the crop stops at its edge, and one inside aims at the same place as before.
        project.edits.zooms = [ZoomBlock(start: 0, end: 10, scale: 2, focus: CGPoint(x: 1, y: 0), followsPointer: false)]
        let corner = ScenePlan(project: project, events: EventTrack()).viewport.viewport(at: 5)
        #expect(abs(corner.maxX - 0.75) < 0.001 && abs(corner.minY - 0.25) < 0.001 && abs(corner.width - 0.25) < 0.001)
        project.edits.zooms[0].focus = CGPoint(x: 0.5, y: 0.5)
        let middle = ScenePlan(project: project, events: EventTrack()).viewport.viewport(at: 5)
        #expect(abs(middle.midX - 0.5) < 0.001 && abs(middle.midY - 0.5) < 0.001)
    }

    @Test func aCropIsNeverTooSmallNorOutside() {
        var canvas = CanvasSettings()
        let source = CGSize(width: 640, height: 320)
        #expect(canvas.area(source: source) == CanvasSettings.whole)
        canvas.crop = CGRect(x: 0.99, y: -1, width: 0.001, height: 0.001)
        let area = canvas.area(source: source)
        #expect(area == CGRect(x: 0.9, y: 0, width: 0.1, height: 0.2))
        #expect(canvas.size(source: source) == CGSize(width: 64, height: 64))
        canvas.aspect = .wide
        canvas.crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        #expect(canvas.size(source: source) == CGSize(width: 320, height: 180))
    }

    /// A cropped recording that follows the pointer still only shows what was left by the crop.
    @Test func aCropAndAnotherFormat() {
        var project = Sample.project()
        project.edits.look = LookPreset.plain.look
        project.edits.canvas.crop = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        project.edits.canvas.aspect = .vertical
        project.edits.canvas.framing = .follow
        let plan = ScenePlan(project: project, events: Sample.events([], moves: [Sample.click(0, 0.1, 0.5), Sample.click(9, 0.2, 0.5)]))
        let view = plan.viewport.viewport(at: 8), size = project.edits.canvas.size(source: project.pixelSize)
        #expect(view.minX >= 0.4999 && view.maxX <= 1.0001)
        // What is seen has the shape of the video, so nothing is stretched.
        #expect(abs((view.width * 1600) / (view.height * 1000) - size.width / size.height) < 0.01)
    }

    @Test func zoomShowsTheFocus() throws {
        var project = plain()
        project.edits.zooms = [ZoomBlock(start: 0, end: 10, scale: 4, focus: CGPoint(x: 0.9, y: 0.9), followsPointer: false)]
        let pixels = try render(project, at: 5, screen: quarters)
        for (x, y) in [(20, 20), (400, 250), (780, 480)] { #expect(near(pixels[x, y], (0, 0, 255))) }
    }

    @Test func coversFollowTheContentThroughAZoom() throws {
        var project = plain()
        project.edits.redactions = [Redaction(start: 0, end: 10, rect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))]
        let whole = try render(project, at: 5)
        #expect(near(whole[400, 250], (0x17, 0x15, 0x1C)))
        #expect(near(whole[300, 250], (255, 0, 0)))
        project.edits.zooms = [ZoomBlock(start: 0, end: 10, scale: 2, focus: CGPoint(x: 0.5, y: 0.5), followsPointer: false)]
        let zoomed = try render(project, at: 5)
        #expect(near(zoomed[250, 250], (0x17, 0x15, 0x1C)))
        #expect(near(zoomed[230, 250], (255, 0, 0)))
        #expect(near(try render(project, at: 10.5)[400, 250], (255, 0, 0)))
    }

    @Test func blurHidesDetail() throws {
        var project = plain()
        let stripes = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
            .applyingFilter("CIStripesGenerator", parameters: ["inputWidth": 6, "inputColor0": CIColor.black, "inputColor1": CIColor.white]).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
        project.edits.redactions = [Redaction(start: 0, end: 10, rect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6), style: .blur)]
        let pixels = try render(project, screen: stripes)
        let row = (300..<500).map { pixels[$0, 250].r }
        #expect((row.max() ?? 255) - (row.min() ?? 0) < 60)
    }

    @Test func thePointerIsDrawnWhereItClicked() throws {
        let events = Sample.events([Sample.click(2, 0.25, 0.5)], moves: [Sample.click(0, 0.9, 0.9), Sample.click(3, 0.8, 0.2)])
        var project = plain()
        project.edits.cursor.clickEffect = .none
        project.edits.cursor.size = 3
        let with = try render(project, events: events, at: 2)
        project.edits.cursor.visible = false
        let without = try render(project, events: events, at: 2)
        var top = Int.max, left = Int.max
        for y in 0..<500 { for x in 0..<800 where abs(with[x, y].r - without[x, y].r) > 120 { top = min(top, y); left = min(left, x) } }
        #expect(abs(left - 200) <= 5 && abs(top - 250) <= 5, "the tip is at \(left), \(top)")
    }

    @Test func cameraMovesBetweenLayouts() throws {
        var project = plain()
        project.media.camera = "camera.mov"
        project.edits.camera.center = CGPoint(x: 0.9, y: 0.9)
        project.edits.cameraBlocks = [CameraBlock(start: 2, end: 6, mode: .featured), CameraBlock(start: 7, end: 9, mode: .hidden)]
        let green = CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        let normal = try render(project, at: 1, camera: green)
        #expect(near(normal[400, 100], (255, 0, 0)))
        #expect(near(normal[725, 425], (0, 255, 0)))
        #expect(near(try render(project, at: 4, camera: green)[400, 100], (0, 255, 0)))
        #expect(near(try render(project, at: 8, camera: green)[725, 425], (255, 0, 0)))
    }

    @Test func drawingsAppearAndCanBeRemoved() throws {
        let stroke = Stroke(tool: .pen, color: RGB(0, 1, 0), width: 0.05, points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)], times: [1, 2])
        var events = EventTrack()
        events.drawings = [EventTrack.Drawing(stroke: stroke, end: 5)]
        var project = plain()
        #expect(near(try render(project, events: events, at: 3)[400, 250], (0, 255, 0)))
        #expect(near(try render(project, events: events, at: 0.5)[400, 250], (255, 0, 0)))
        #expect(near(try render(project, events: events, at: 6)[400, 250], (255, 0, 0)))
        project.edits.removedDrawings = [stroke.id]
        #expect(near(try render(project, events: events, at: 3)[400, 250], (255, 0, 0)))
    }

    @Test func theFormatsKeepTheirShape() {
        let source = CGSize(width: 3024, height: 1964)
        for aspect in CanvasSettings.Aspect.allCases {
            var canvas = CanvasSettings()
            canvas.aspect = aspect
            let size = canvas.size(source: source)
            #expect(abs(size.width / size.height - (aspect.ratio ?? source.width / source.height)) < 0.01)
            #expect(max(size.width, size.height) <= 3024)
        }
    }

    @Test func followingFillsAVerticalVideo() throws {
        var project = plain()
        project.edits.canvas.aspect = .vertical
        project.edits.canvas.framing = .follow
        project.edits.look = Look(background: Background(kind: .color, colors: [RGB(0, 0, 0)]), padding: 0.05, cornerRadius: 0, shadow: 0)
        let plan = ScenePlan(project: project, events: EventTrack())
        let canvas = CGSize(width: 540, height: 960), frame = plan.contentFrame(in: canvas), view = plan.viewport.viewport(at: 1)
        // What is shown has the same shape as where it is shown, so nothing is stretched.
        #expect(abs(view.width * 1600 / (view.height * 1000) - frame.width / frame.height) < 0.01)
        #expect(frame.height > 850)
    }
}
