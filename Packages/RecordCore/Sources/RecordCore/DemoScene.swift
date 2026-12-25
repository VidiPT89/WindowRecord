import CoreGraphics
import CoreText
import Foundation

/// Pretend screens, drawn from scratch, for demo mode, the tests and the screenshots.
public enum DemoScene: Int, CaseIterable, Sendable {
    case poster, journeys, code

    /// In points. Everything below is laid out on this size.
    public static let size = CGSize(width: 1440, height: 900)
    public static let duration = 12.0

    struct Step {
        var t: Double, x: Double, y: Double
        var click = false
        var cursor: CursorKind = .arrow
    }

    var steps: [Step] {
        switch self {
        case .poster:
            [Step(t: 0, x: 700, y: 700), Step(t: 1.0, x: 1190, y: 318), Step(t: 1.6, x: 1190, y: 318, click: true, cursor: .hand),
             Step(t: 2.8, x: 1236, y: 318, click: true, cursor: .hand), Step(t: 5.4, x: 300, y: 260), Step(t: 5.9, x: 300, y: 260, click: true, cursor: .hand),
             Step(t: 8.4, x: 1216, y: 160), Step(t: 8.9, x: 1216, y: 160, click: true, cursor: .hand), Step(t: 11, x: 980, y: 560), Step(t: 12, x: 980, y: 560)]
        case .journeys:
            [Step(t: 0, x: 420, y: 760), Step(t: 1.4, x: 1052, y: 236), Step(t: 1.9, x: 1052, y: 236, click: true, cursor: .hand),
             Step(t: 3.4, x: 1136, y: 236, click: true, cursor: .hand), Step(t: 6.2, x: 640, y: 640), Step(t: 6.8, x: 640, y: 640, click: true),
             Step(t: 9.6, x: 296, y: 372), Step(t: 10.1, x: 296, y: 372, click: true, cursor: .hand), Step(t: 12, x: 420, y: 520)]
        case .code:
            [Step(t: 0, x: 900, y: 300), Step(t: 1.2, x: 640, y: 420), Step(t: 1.6, x: 640, y: 420, click: true, cursor: .text),
             Step(t: 6.0, x: 1218, y: 134), Step(t: 6.5, x: 1218, y: 134, click: true, cursor: .hand), Step(t: 9.0, x: 1080, y: 640), Step(t: 12, x: 1000, y: 610)]
        }
    }

    /// Where the pointer is, on screen, at a moment of the demo.
    func pointer(at time: Double) -> CGPoint {
        let steps = steps
        guard let next = steps.firstIndex(where: { $0.t > time }), next > 0 else {
            let edge = time <= 0 ? steps[0] : steps[steps.count - 1]
            return CGPoint(x: edge.x, y: edge.y)
        }
        let a = steps[next - 1], b = steps[next], progress = smoothstep((time - a.t) / (b.t - a.t))
        let bend = sin(.pi * progress) * hypot(b.x - a.x, b.y - a.y) * 0.08
        return CGPoint(x: lerp(a.x, b.x, progress), y: lerp(a.y, b.y, progress) - bend)
    }

    /// What happens between two moments: moves, presses, pointer changes, a shortcut and a marker.
    func events(from start: Double, to end: Double) -> [RecordedEvent] {
        func normal(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / Self.size.width, y: point.y / Self.size.height) }
        var result: [RecordedEvent] = []
        var tick = (start * 60).rounded(.up)
        while tick / 60 < end {
            result.append(RecordedEvent(t: tick / 60, kind: .move, point: normal(pointer(at: tick / 60))))
            tick += 1
        }
        for step in steps where step.click && step.t >= start && step.t < end {
            let point = normal(CGPoint(x: step.x, y: step.y))
            result.append(RecordedEvent(t: step.t - 0.25, kind: .cursor, cursor: step.cursor))
            result.append(RecordedEvent(t: step.t, kind: .down, point: point))
            result.append(RecordedEvent(t: step.t + 0.09, kind: .up, point: point))
            result.append(RecordedEvent(t: step.t + 0.6, kind: .cursor, cursor: .arrow))
        }
        if self == .code, 6.5 >= start, 6.5 < end { result.append(RecordedEvent(t: 6.5, kind: .key, keys: "⌘ R")) }
        if 8.0 >= start, 8.0 < end { result.append(RecordedEvent(t: 8.0, kind: .marker)) }
        if self == .journeys, 7.2 >= start, 7.2 < end {
            let times = (0..<24).map { 7.2 + Double($0) * 0.03 }
            let points = times.indices.map { index -> CGPoint in
                normal(CGPoint(x: 560 + Double(index) * 9.6, y: 520 + Double(index) * 2.4))
            }
            result.append(RecordedEvent(t: 7.2, kind: .stroke, stroke: Stroke(tool: .rectangle, color: RGB(hex: 0xFF5A47), width: 0.007, points: points, times: times)))
            result.append(RecordedEvent(t: 9.2, kind: .clear))
        }
        return result.sorted { $0.t < $1.t }
    }

    // MARK: Drawing

    /// Draws the screen at `time` into a context of `DemoScene.size` counted from the top left.
    func draw(in context: CGContext, at time: Double) {
        let art = DemoArt(context: context)
        art.wallpaper(self)
        art.menuBar(name: ["Atelier", "Journeys", "Workbench"][rawValue])
        art.window(CGRect(x: 170, y: 84, width: 1100, height: 736), dark: self == .code)
        switch self {
        case .poster: drawPoster(art, time)
        case .journeys: drawJourneys(art, time)
        case .code: drawCode(art, time)
        }
    }

    private func drawPoster(_ art: DemoArt, _ t: Double) {
        let ink = RGB(hex: 0x1E1B26), soft = RGB(hex: 0x8A8494)
        let palettes = [[RGB(hex: 0x2F62D9), RGB(hex: 0xBFD0FF), RGB(hex: 0xF7F4EE)], [RGB(hex: 0xD93A2B), RGB(hex: 0xFFC9A8), RGB(hex: 0xFFF4EA)],
                        [RGB(hex: 0x1F7A5C), RGB(hex: 0xBFE8C9), RGB(hex: 0xF3FAEF)]]
        let choice = t < 1.6 ? 0 : (t < 2.8 ? 1 : 2)
        let mix = choice == 0 ? 1 : smoothstep((t - (choice == 1 ? 1.6 : 2.8)) / 0.45)
        let from = palettes[max(0, choice - 1)], to = palettes[choice]
        let colors = zip(from, to).map { $0.mixed(with: $1, mix) }

        art.fill(CGRect(x: 170, y: 124, width: 240, height: 696), RGB(hex: 0xF3F0EB), corners: 0)
        art.text("Layers", at: CGPoint(x: 194, y: 164), size: 13, weight: .bold, soft)
        for (index, name) in ["Headline", "Sun", "Waves", "Texture", "Paper"].enumerated() {
            let y = 190.0 + Double(index) * 48
            if index == (t < 5.9 ? 0 : 1) {
                art.fill(CGRect(x: 184, y: y, width: 212, height: 40), RGB(hex: 0xE2DCD3), corners: 9)
            }
            art.fill(CGRect(x: 196, y: y + 8, width: 24, height: 24), [ink, colors[1], colors[0], soft, colors[2]][index], corners: 6)
            art.text(name, at: CGPoint(x: 232, y: y + 25), size: 14, weight: .medium, ink)
        }

        let paper = CGRect(x: 500, y: 168, width: 440, height: 600)
        art.shadow(paper, blur: 30, alpha: 0.18)
        art.fill(paper, colors[2], corners: 4)
        art.clipped(paper) {
            let sun = t < 5.9 ? 0 : smoothstep((t - 5.9) / 0.9)
            let radius = 104 + 26 * sun
            art.circle(CGPoint(x: 720, y: 430 - 34 * sun), radius: radius, colors[1])
            for band in 0..<5 {
                let y = 560.0 + Double(band) * 46
                art.wave(from: paper.minX, to: paper.maxX, y: y, height: 14 + Double(band) * 3, phase: t * (0.7 + Double(band) * 0.12) + Double(band) * 1.4,
                         bottom: paper.maxY, colors[0].mixed(with: colors[1], Double(4 - band) * 0.17))
            }
        }
        art.text("Mar", at: CGPoint(x: 532, y: 262), size: 76, weight: .bold, colors[0])
        art.text("Summer sessions by the water", at: CGPoint(x: 536, y: 296), size: 16, weight: .medium, colors[0])

        art.fill(CGRect(x: 1030, y: 124, width: 240, height: 696), RGB(hex: 0xFBFAF8), corners: 0)
        let pressed = t > 8.9 && t < 9.05
        art.fill(CGRect(x: 1160, y: 142, width: 94, height: 34), RGB(hex: pressed ? 0x0B1B3D : 0x1E1B26), corners: 17)
        art.text("Publish", at: CGPoint(x: 1183, y: 164), size: 14, weight: .bold, RGB(1, 1, 1))
        art.text("Colour", at: CGPoint(x: 1054, y: 288), size: 13, weight: .bold, soft)
        for (index, palette) in palettes.enumerated() {
            let center = CGPoint(x: 1144 + Double(index) * 46, y: 318)
            if index == choice { art.circle(center, radius: 19, ink); art.circle(center, radius: 17, RGB(hex: 0xFBFAF8)) }
            art.circle(center, radius: 14, palette[0])
        }
        art.text("Palette", at: CGPoint(x: 1054, y: 323), size: 14, weight: .medium, ink)
        for (index, name) in ["Size", "Grain", "Tide"].enumerated() {
            let y = 378.0 + Double(index) * 62
            art.text(name, at: CGPoint(x: 1054, y: y), size: 14, weight: .medium, ink)
            art.fill(CGRect(x: 1054, y: y + 16, width: 192, height: 5), RGB(hex: 0xE6E1DA), corners: 2.5)
            let value = [0.45 + (t < 5.9 ? 0 : 0.25 * smoothstep((t - 5.9) / 0.9)), 0.3, 0.62][index]
            art.fill(CGRect(x: 1054, y: y + 16, width: 192 * value, height: 5), colors[0], corners: 2.5)
            art.circle(CGPoint(x: 1054 + 192 * value, y: y + 18.5), radius: 8, colors[0])
        }
        if t > 9 {
            let rise = smoothstep((t - 9) / 0.4)
            let toast = CGRect(x: 590, y: 800 - 70 * rise, width: 260, height: 46)
            art.shadow(toast, blur: 18, alpha: 0.25 * rise)
            art.fill(toast, ink, corners: 23)
            art.circle(CGPoint(x: toast.minX + 26, y: toast.midY), radius: 7, RGB(hex: 0x45D6A5))
            art.text("Your poster is published", at: CGPoint(x: toast.minX + 44, y: toast.midY + 5), size: 14, weight: .medium, RGB(1, 1, 1))
        }
    }

    private func drawJourneys(_ art: DemoArt, _ t: Double) {
        let ink = RGB(hex: 0x17243A), soft = RGB(hex: 0x7B879B), blue = RGB(hex: 0x2F62D9), sand = RGB(hex: 0xF2A65A)
        art.fill(CGRect(x: 170, y: 124, width: 230, height: 696), RGB(hex: 0xEEF2F8), corners: 0)
        let section = t < 10.1 ? 0 : 3
        for (index, name) in ["Overview", "Trains", "Ferries", "Favourites"].enumerated() {
            let y = 160.0 + Double(index) * 64
            if index == section { art.fill(CGRect(x: 186, y: y, width: 198, height: 46), RGB(1, 1, 1), corners: 12) }
            art.circle(CGPoint(x: 212, y: y + 23), radius: 8, index == section ? blue : RGB(hex: 0xB8C4D8))
            art.text(name, at: CGPoint(x: 232, y: y + 28), size: 15, weight: index == section ? .bold : .medium, ink)
        }
        art.text(section == 0 ? "Journeys" : "Favourites", at: CGPoint(x: 440, y: 190), size: 32, weight: .bold, ink)
        art.text("Lisbon, Cascais and the river", at: CGPoint(x: 440, y: 216), size: 15, weight: .regular, soft)

        let choice = t < 1.9 ? 0 : (t < 3.4 ? 1 : 2)
        for (index, name) in ["Week", "Month", "Year"].enumerated() {
            let pill = CGRect(x: 932 + Double(index) * 84, y: 218, width: 76, height: 36)
            if index == choice { art.fill(pill, blue, corners: 18) }
            art.text(name, at: CGPoint(x: pill.midX, y: 241), size: 14, weight: .bold, index == choice ? RGB(1, 1, 1) : soft, centered: true)
        }
        let values: [[Double]] = [[0.42, 0.55, 0.38, 0.7, 0.62, 0.3, 0.24], [0.5, 0.44, 0.66, 0.58, 0.72, 0.8, 0.6], [0.35, 0.48, 0.6, 0.74, 0.88, 0.96, 0.7]]
        let since = t - [0, 1.9, 3.4][choice]
        for (index, tile) in [("Trips", ["48", "203", "2,418"]), ("On time", ["91%", "94%", "93%"]), ("Hours saved", ["6", "27", "312"])].enumerated() {
            let card = CGRect(x: 440 + Double(index) * 268, y: 280, width: 252, height: 110)
            art.fill(card, RGB(hex: 0xF5F7FB), corners: 16)
            art.text(tile.0, at: CGPoint(x: card.minX + 20, y: card.minY + 34), size: 14, weight: .medium, soft)
            art.text(tile.1[choice], at: CGPoint(x: card.minX + 20, y: card.minY + 82), size: 36, weight: .bold, ink)
        }
        let chart = CGRect(x: 440, y: 414, width: 788, height: 370)
        art.fill(chart, RGB(hex: 0xF5F7FB), corners: 18)
        for index in 0..<7 {
            let grown = values[max(0, choice - 1)][index]
            let progress = choice == 0 ? smoothstep(t / 0.8) : smoothstep((since - Double(index) * 0.04) / 0.5)
            let value = choice == 0 ? values[0][index] * progress : lerp(grown, values[choice][index], progress)
            let bar = CGRect(x: 492 + Double(index) * 104, y: 740 - 280 * value, width: 60, height: 280 * value)
            art.fill(bar, index == 4 || index == 5 ? sand : blue.mixed(with: RGB(1, 1, 1), 0.12), corners: 10)
            art.text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][index], at: CGPoint(x: bar.midX, y: 766), size: 13, weight: .medium, soft, centered: true)
        }
    }

    private func drawCode(_ art: DemoArt, _ t: Double) {
        let text = RGB(hex: 0xE9E4DC), soft = RGB(hex: 0x85808F), coral = RGB(hex: 0xFF8A75), blue = RGB(hex: 0x9DB6FF), amber = RGB(hex: 0xFFC777), green = RGB(hex: 0x7FDCB5)
        art.fill(CGRect(x: 170, y: 124, width: 220, height: 696), RGB(hex: 0x18161D), corners: 0)
        for (index, name) in ["Sources", "  Tide.swift", "  Moon.swift", "  Harbour.swift", "Tests", "Readme"].enumerated() {
            if index == 1 { art.fill(CGRect(x: 182, y: 184, width: 196, height: 32), RGB(hex: 0x2C2934), corners: 8) }
            art.text(name, at: CGPoint(x: 196, y: 165 + Double(index) * 40), size: 14, weight: index == 0 ? .bold : .medium, index == 1 ? text : soft)
        }
        art.fill(CGRect(x: 1176, y: 118, width: 84, height: 32), RGB(hex: t > 6.5 && t < 6.65 ? 0x1E8C66 : 0x2BA579), corners: 16)
        art.text("Run", at: CGPoint(x: 1218, y: 139), size: 14, weight: .bold, RGB(1, 1, 1), centered: true)

        let lines: [[(String, RGB)]] = [
            [("struct ", coral), ("Tide", amber), (" {", text)], [("    let ", coral), ("harbour: ", text), ("Harbour", amber)],
            [("    let ", coral), ("moon: ", text), ("Moon", amber)], [],
            [("    func ", coral), ("height", blue), ("(at time: ", text), ("Date", amber), (") -> ", text), ("Double", amber), (" {", text)],
            [("        let ", coral), ("pull = moon.", text), ("pull", blue), ("(at: time)", text)],
            [("        let ", coral), ("swing = ", text), ("cos", blue), ("(pull.angle) * harbour.range", text)],
            [("        return ", coral), ("harbour.level + swing", text)], [("    }", text)], [("}", text)]
        ]
        var budget = t < 1.8 ? 90 : 90 + Int((t - 1.8) * 48)
        for (row, line) in lines.enumerated() {
            let y = 178.0 + Double(row) * 34
            art.text("\(row + 1)", at: CGPoint(x: 424, y: y), size: 15, weight: .mono, RGB(hex: 0x55505E))
            var x = 460.0
            for (part, color) in line where budget > 0 {
                let shown = String(part.prefix(budget))
                budget -= shown.count
                x += art.text(shown, at: CGPoint(x: x, y: y), size: 17, weight: .mono, color)
            }
            if budget <= 0 || row == lines.count - 1 {
                if sin(t * 7) > -0.2, budget <= 0 || t < 6 { art.fill(CGRect(x: x + 1, y: y - 16, width: 2, height: 21), coral, corners: 1) }
                if budget <= 0 { break }
            }
        }
        art.fill(CGRect(x: 390, y: 560, width: 880, height: 260), RGB(hex: 0x141218), corners: 0)
        art.text("Output", at: CGPoint(x: 424, y: 592), size: 13, weight: .bold, soft)
        guard t > 6.7 else { return }
        let count = min(3, Int((t - 6.7) / 0.35) + 1)
        for (index, line) in ["Building Tide", "12 tests passed", "High tide in Cascais at 16:42, 3.4 m"].prefix(count).enumerated() {
            art.text(line, at: CGPoint(x: 424, y: 624 + Double(index) * 28), size: 15, weight: .mono, index == 0 ? soft : green)
        }
        guard t > 8 else { return }
        let grown = smoothstep((t - 8) / 1.4)
        art.clipped(CGRect(x: 840, y: 580, width: 400 * grown, height: 220)) {
            art.wave(from: 840, to: 1240, y: 690, height: 44, phase: 0.6, bottom: 800, RGB(hex: 0x2F62D9))
            art.wave(from: 840, to: 1240, y: 720, height: 30, phase: 2.2, bottom: 800, RGB(hex: 0x7FA2FF))
        }
    }
}

extension RGB {
    func mixed(with other: RGB, _ amount: Double) -> RGB {
        RGB(lerp(r, other.r, amount), lerp(g, other.g, amount), lerp(b, other.b, amount))
    }
}

/// Small drawing helpers for the demo screens.
struct DemoArt {
    enum Weight { case regular, medium, bold, mono }
    let context: CGContext

    func fill(_ rect: CGRect, _ color: RGB, corners: Double) {
        guard rect.width > 0, rect.height > 0 else { return }
        context.setFillColor(color.cgColor)
        let radius = min(corners, rect.width / 2, rect.height / 2)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }

    func circle(_ center: CGPoint, radius: Double, _ color: RGB) {
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    func shadow(_ rect: CGRect, blur: Double, alpha: Double) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -blur * 0.4), blur: blur, color: CGColor(gray: 0, alpha: alpha))
        fill(rect, RGB(1, 1, 1), corners: 12)
        context.restoreGState()
    }

    func clipped(_ rect: CGRect, _ body: () -> Void) {
        context.saveGState()
        context.clip(to: rect)
        body()
        context.restoreGState()
    }

    func wave(from: Double, to: Double, y: Double, height: Double, phase: Double, bottom: Double, _ color: RGB) {
        context.setFillColor(color.cgColor)
        context.move(to: CGPoint(x: from, y: bottom))
        var x = from
        while x <= to {
            context.addLine(to: CGPoint(x: x, y: y + sin(x / 58 + phase) * height))
            x += 6
        }
        context.addLine(to: CGPoint(x: to, y: bottom))
        context.closePath()
        context.fillPath()
    }

    @discardableResult
    func text(_ string: String, at point: CGPoint, size: Double, weight: Weight, _ color: RGB, centered: Bool = false) -> Double {
        let kind: CTFontUIFontType = switch weight {
        case .regular, .medium: .system
        case .bold: .emphasizedSystem
        case .mono: .userFixedPitch
        }
        guard let font = CTFontCreateUIFontForLanguage(kind, size, nil) else { return 0 }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: centered ? point.x - width / 2 : point.x, y: point.y)
        CTLineDraw(line, context)
        return width
    }

    func wallpaper(_ scene: DemoScene) {
        let colors: [UInt32] = [[0xF2A79B, 0x6B4E8E], [0xBFE3DE, 0x2A6F97], [0x3A2B52, 0x14121C]][scene.rawValue]
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let gradient = CGGradient(colorsSpace: space, colors: colors.map { RGB(hex: $0).cgColor } as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: DemoScene.size.width * 0.6, y: DemoScene.size.height), options: [.drawsAfterEndLocation])
        for index in 0..<3 {
            wave(from: 0, to: DemoScene.size.width, y: 640 + Double(index) * 80, height: 36, phase: Double(index) * 1.9, bottom: DemoScene.size.height,
                 RGB(hex: colors[1]).mixed(with: RGB(0, 0, 0), 0.12 + Double(index) * 0.1))
        }
    }

    func menuBar(name: String) {
        context.setFillColor(CGColor(gray: 1, alpha: 0.28))
        context.fill(CGRect(x: 0, y: 0, width: DemoScene.size.width, height: 30))
        text(name, at: CGPoint(x: 28, y: 20), size: 13, weight: .bold, RGB(1, 1, 1))
        text("File    Edit    View    Window    Help", at: CGPoint(x: 116, y: 20), size: 13, weight: .medium, RGB(1, 1, 1))
        text("10:24", at: CGPoint(x: 1376, y: 20), size: 13, weight: .medium, RGB(1, 1, 1))
    }

    func window(_ rect: CGRect, dark: Bool) {
        shadow(rect, blur: 44, alpha: 0.4)
        fill(rect, RGB(hex: dark ? 0x1F1C26 : 0xFFFFFF), corners: 12)
        for (index, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            circle(CGPoint(x: rect.minX + 22 + Double(index) * 20, y: rect.minY + 20), radius: 6, RGB(hex: UInt32(color)))
        }
    }
}
