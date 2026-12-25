import CoreGraphics
import CoreText
import Foundation

/// Text, an arrow or a frame added in the editor. It belongs to the recorded picture, so it moves with a zoom.
public struct Annotation: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case text, arrow, frame }
    public var id = UUID()
    public var kind: Kind
    public var start: Double
    public var end: Double
    /// 0...1 from the top left of the content. The centre of a text, the tail of an arrow or a corner of a frame.
    public var from: CGPoint
    /// The tip of an arrow or the other corner of a frame.
    public var to: CGPoint
    public var text = ""
    public var color = RGB(hex: 0xFF5A47)
    public var size: Double = 1

    public init(kind: Kind, start: Double, end: Double, from: CGPoint, to: CGPoint, text: String = "") {
        self.kind = kind
        self.start = start
        self.end = end
        self.from = from
        self.to = to
        self.text = text
    }

    static let fade = 0.2

    /// How visible it is, fading at both ends. A still picture shows everything.
    func opacity(at time: Double, isStill: Bool) -> Double {
        if isStill { return 1 }
        guard time >= start, time <= end else { return 0 }
        let ramp = min(Self.fade, (end - start) / 3)
        return smoothstep(min(time - start, end - time) / max(ramp, 0.001))
    }
}

/// Text drawn as a picture: the lines are centred inside a rounded box.
enum TextArt {
    struct Layout {
        var lines: [(line: CTLine, width: Double)]
        var size: CGSize
        var lineHeight: Double
        var descent: Double
        var padding: CGSize
        var radius: Double
    }

    static func layout(_ text: String, font size: Double, color: RGB, maximumWidth: Double) -> Layout {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ])
        let setter = CTTypesetterCreateWithAttributedString(string)
        let padding = CGSize(width: size * 0.55, height: size * 0.3)
        let room = max(size, maximumWidth - padding.width * 2)
        func broken(_ width: Double) -> [(line: CTLine, width: Double)] {
            var lines: [(line: CTLine, width: Double)] = [], index = 0
            while index < string.length {
                let count = max(1, CTTypesetterSuggestLineBreak(setter, index, width))
                let line = CTTypesetterCreateLine(setter, CFRange(location: index, length: count))
                lines.append((line, CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
                index += count
            }
            return lines
        }
        var lines = broken(room)
        if lines.count == 2 {
            // Two lines of about the same length read better than a long one and a single word.
            var low = room / 2, high = room
            for _ in 0..<7 {
                let middle = (low + high) / 2
                if broken(middle).count <= 2 { high = middle } else { low = middle }
            }
            lines = broken(high)
        }
        let height = (CTFontGetAscent(font) + CTFontGetDescent(font)) * 1.06
        let width = lines.map(\.width).max() ?? 0
        return Layout(lines: lines, size: CGSize(width: (width + padding.width * 2).rounded(.up), height: (height * Double(lines.count) + padding.height * 2).rounded(.up)),
                      lineHeight: height, descent: CTFontGetDescent(font), padding: padding, radius: size * 0.36)
    }

    static func draw(_ layout: Layout, background: CGColor, in context: CGContext) {
        let box = CGRect(origin: .zero, size: layout.size), radius = min(layout.radius, box.height / 2, box.width / 2)
        context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(background)
        context.fillPath()
        for (index, item) in layout.lines.enumerated() {
            context.textPosition = CGPoint(x: (layout.size.width - item.width) / 2,
                                           y: layout.size.height - layout.padding.height - layout.lineHeight * Double(index + 1) + layout.descent)
            CTLineDraw(item.line, context)
        }
    }
}
