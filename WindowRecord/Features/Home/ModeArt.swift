import SwiftUI

/// A tiny moving picture that explains a way of recording. `time` stops when nobody is looking.
struct ModeArt: View {
    let mode: CaptureMode
    let time: Double

    private let ink = Tokens.Palette.text, soft = Tokens.Palette.secondary, red = Tokens.Palette.record, blue = Tokens.Palette.lens

    var body: some View {
        Canvas { context, size in
            let k = min(size.width / 160, size.height / 92)
            context.translateBy(x: (size.width - 160 * k) / 2, y: (size.height - 92 * k) / 2)
            context.scaleBy(x: k, y: k)
            // 0...1, there and back.
            let wave = (1 - cos(time * 1.6)) / 2
            switch mode {
            case .display:
                window(context, CGRect(x: 18, y: 6, width: 124, height: 76), filled: false)
                window(context, CGRect(x: 32 + wave * 10, y: 20, width: 58, height: 38))
                window(context, CGRect(x: 76 - wave * 8, y: 34, width: 52, height: 34))
                corners(context, CGRect(x: 18, y: 6, width: 124, height: 76).insetBy(dx: -4 - wave * 3, dy: -4 - wave * 3))
            case .window:
                window(context, CGRect(x: 14, y: 16, width: 64, height: 44), opacity: 0.35)
                window(context, CGRect(x: 86, y: 30, width: 60, height: 44), opacity: 0.35)
                let front = CGRect(x: 40, y: 18 - wave * 3, width: 80, height: 56)
                window(context, front)
                corners(context, front.insetBy(dx: -6 + wave * 2, dy: -6 + wave * 2))
            case .area:
                window(context, CGRect(x: 18, y: 6, width: 124, height: 78), opacity: 0.35)
                let area = CGRect(x: 44, y: 24, width: 42 + wave * 36, height: 26 + wave * 24)
                context.fill(Path(roundedRect: area, cornerRadius: 3), with: .color(blue.opacity(0.16)))
                corners(context, area)
                arrow(context, CGPoint(x: area.maxX, y: area.maxY))
            case .app:
                for index in 0..<3 {
                    let step = Double(index) - 1
                    window(context, CGRect(x: 48 + step * (14 + wave * 18), y: 20 + step * (8 + wave * 2), width: 62, height: 46))
                }
                corners(context, CGRect(x: 24 - wave * 14, y: 6, width: 112 + wave * 28, height: 76))
            case .camera:
                context.fill(Path(ellipseIn: CGRect(x: 56, y: 22, width: 48, height: 48)), with: .color(blue.opacity(0.2)))
                context.fill(Path(ellipseIn: CGRect(x: 70, y: 30 - wave, width: 20, height: 20)), with: .color(ink))
            case .audio:
                for index in 0..<13 {
                    let height = 10 + abs(sin(Double(index) * 0.9 + time * 2.4)) * 38
                    context.fill(Path(roundedRect: CGRect(x: 42 + Double(index) * 6, y: 46 - height / 2, width: 3, height: height), cornerRadius: 1.5), with: .color(blue))
                }
            }
            if CaptureMode.main.contains(mode) {
                context.fill(Path(ellipseIn: CGRect(x: 77, y: 84, width: 7, height: 7)), with: .color(red))
            }
        }
        .accessibilityHidden(true)
    }

    private func window(_ context: GraphicsContext, _ rect: CGRect, filled: Bool = true, opacity: Double = 1) {
        var layer = context
        layer.opacity = opacity
        let shape = Path(roundedRect: rect, cornerRadius: 5)
        if filled { layer.fill(shape, with: .color(Tokens.Palette.raised)) } else { layer.fill(shape, with: .color(blue.opacity(0.1))) }
        layer.stroke(shape, with: .color(soft.opacity(0.7)), lineWidth: 1)
        guard filled else { return }
        for index in 0..<3 {
            layer.fill(Path(ellipseIn: CGRect(x: rect.minX + 4 + Double(index) * 4.5, y: rect.minY + 4, width: 2.6, height: 2.6)), with: .color(soft.opacity(0.7)))
        }
        for index in 0..<2 {
            layer.fill(Path(roundedRect: CGRect(x: rect.minX + 7, y: rect.minY + 14 + Double(index) * 7, width: rect.width * (index == 0 ? 0.6 : 0.4), height: 2.6), cornerRadius: 1.3), with: .color(soft.opacity(0.4)))
        }
    }

    private func corners(_ context: GraphicsContext, _ rect: CGRect) {
        context.stroke(FrameCorners(arm: 0.14, radius: 5).path(in: rect), with: .color(blue), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }

    private func arrow(_ context: GraphicsContext, _ point: CGPoint) {
        var path = Path()
        path.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 12), CGPoint(x: 3.2, y: 9.2), CGPoint(x: 8.4, y: 8.6)])
        path.closeSubpath()
        context.fill(path.offsetBy(dx: point.x, dy: point.y), with: .color(ink))
    }
}

/// A large card for a way of recording. It leans towards the pointer.
struct ModeCard: View {
    let mode: CaptureMode
    let isSelected: Bool
    let action: () -> Void
    @State private var pointer: CGPoint?
    @State private var since = Date()
    @State private var stopped = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: Tokens.Space.s) {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: pointer == nil || reduceMotion)) { timeline in
                    ModeArt(mode: mode, time: pointer == nil ? stopped : stopped + max(0, timeline.date.timeIntervalSince(since)))
                }
                .frame(maxHeight: .infinity)
                VStack(spacing: Tokens.Space.xxs) {
                    Text(mode.title).font(Tokens.Typography.headline).foregroundStyle(Tokens.Palette.text)
                    Text(mode.explanation).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(Tokens.Space.m)
            .frame(maxWidth: .infinity)
            .frame(height: Tokens.Size.modeCard)
            .card()
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous)
                    .strokeBorder(Tokens.Palette.lens, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: Tokens.Radius.large))
        }
        .buttonStyle(CardPress())
        .modifier(Lean(pointer: reduceMotion ? nil : pointer))
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                if pointer == nil { since = Date() }
                withAnimation(.interactiveSpring) { pointer = point }
            case .ended:
                stopped += Date().timeIntervalSince(since)
                withAnimation(Tokens.Motion.spring) { pointer = nil }
            }
        }
        .animation(Tokens.Motion.quick, value: isSelected)
        .accessibilityLabel(mode.title)
        .accessibilityHint(mode.explanation)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("mode.\(mode.rawValue)")
    }

    private struct Lean: ViewModifier {
        let pointer: CGPoint?
        @State private var width: CGFloat = 200
        func body(content: Content) -> some View {
            let x = pointer.map { ($0.x / width - 0.5) * 2 } ?? 0, y = pointer.map { ($0.y / Tokens.Size.modeCard - 0.5) * 2 } ?? 0
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
                .rotation3DEffect(.degrees(x * 4), axis: (0, 1, 0), perspective: 0.4)
                .rotation3DEffect(.degrees(-y * 3), axis: (1, 0, 0), perspective: 0.4)
        }
    }
}

struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).animation(Tokens.Motion.quick, value: configuration.isPressed)
    }
}
