import AppKit
import RecordCore
import SwiftUI

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var tint = Tokens.Palette.lens
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Tokens.Typography.strong)
            .foregroundStyle(Tokens.Palette.onAccent)
            .padding(.horizontal, Tokens.Space.l)
            .padding(.vertical, Tokens.Space.s)
            .background(tint, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Tokens.Motion.quick, value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

struct SoftButtonStyle: ButtonStyle {
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Tokens.Typography.strong)
            .foregroundStyle(isSelected ? Tokens.Palette.lens : Tokens.Palette.text)
            .padding(.horizontal, Tokens.Space.m)
            .padding(.vertical, Tokens.Space.s - 1)
            .background(isSelected ? Tokens.Palette.lens.opacity(0.16) : Tokens.Palette.text.opacity(isHovered ? 0.11 : 0.06), in: RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Tokens.Motion.quick, value: configuration.isPressed)
            .onHover { isHovered = $0 }
            .contentShape(RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous))
    }
}

/// A symbol on its own, always with a name for VoiceOver and a tooltip.
struct IconButton: View {
    let symbol: String
    let title: String
    var isSelected = false
    var tint: Color = Tokens.Palette.text
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isSelected ? Tokens.Palette.lens : tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 28)
                .background((isSelected ? Tokens.Palette.lens : tint).opacity(isSelected ? 0.16 : (isHovered ? 0.1 : 0)), in: RoundedRectangle(cornerRadius: Tokens.Radius.small + 2, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Choices

/// A row of choices with a marker that glides to the chosen one.
struct ChoiceBar<Value: Hashable>: View {
    struct Option: Identifiable {
        var value: Value
        var title: String
        var symbol: String?
        var id: Value { value }
    }

    let label: String
    let options: [Option]
    @Binding var selection: Value
    var isLarge = false
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Tokens.Space.xxs) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    VStack(spacing: Tokens.Space.xs) {
                        if let symbol = option.symbol {
                            Image(systemName: symbol).font(.system(size: isLarge ? 18 : 13, weight: .medium))
                        }
                        if !option.title.isEmpty {
                            Text(option.title).font(isLarge ? Tokens.Typography.strong : Tokens.Typography.captionStrong).lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .foregroundStyle(isSelected ? Tokens.Palette.text : Tokens.Palette.secondary)
                    .padding(.vertical, isLarge ? Tokens.Space.m : Tokens.Space.s - 2)
                    .padding(.horizontal, Tokens.Space.s)
                    .frame(maxWidth: .infinity)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: Tokens.Radius.medium - 2, style: .continuous)
                                .fill(Tokens.Palette.raised)
                                .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "marker", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("\(label).\(option.value)")
            }
        }
        .padding(3)
        .background(Tokens.Palette.well, in: RoundedRectangle(cornerRadius: Tokens.Radius.medium, style: .continuous))
        .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A name, the current value and a slider.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: (Double) -> String
    var onEditing: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack {
                Text(title).font(Tokens.Typography.body)
                Spacer()
                Text(text(value)).font(Tokens.Typography.captionStrong).monospacedDigit().foregroundStyle(Tokens.Palette.secondary)
            }
            Slider(value: $value, in: range, onEditingChanged: onEditing)
                .controlSize(.small)
                .tint(Tokens.Palette.lens)
                .accessibilityLabel(title)
                .accessibilityValue(text(value))
        }
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title).font(Tokens.Typography.body)
                if let detail {
                    Text(detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(Tokens.Palette.lens)
    }
}

// MARK: - Pieces

struct Card: ViewModifier {
    var radius = Tokens.Radius.large
    func body(content: Content) -> some View {
        content
            .background(Tokens.Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Tokens.Palette.stroke) }
    }
}

extension View {
    func card(radius: CGFloat = Tokens.Radius.large) -> some View { modifier(Card(radius: radius)) }

    func pointingHand() -> some View {
        onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
    }
}

/// The level of a real microphone, as bars. Never moves on its own.
struct LevelMeter: View {
    let level: Double
    var bars = 12
    var tint = Tokens.Palette.success

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<bars, id: \.self) { index in
                Capsule()
                    .fill(Double(index) / Double(bars) < level ? (index > bars - 3 ? Tokens.Palette.amber : tint) : Tokens.Palette.paperSoft.opacity(0.35))
                    .frame(width: 3, height: 12)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L("Microphone level"))
        .accessibilityValue(Fmt.percent(level))
    }
}

struct DemoBadge: View {
    var body: some View {
        Text(L("Demo"))
            .font(Tokens.Typography.captionStrong)
            .foregroundStyle(Tokens.Palette.amber)
            .padding(.horizontal, Tokens.Space.s)
            .padding(.vertical, Tokens.Space.xxs + 1)
            .background(Tokens.Palette.amber.opacity(0.16), in: Capsule())
            .fixedSize()
            .accessibilityIdentifier("demoBadge")
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundStyle(Tokens.Palette.secondary)
            Text(title).font(Tokens.Typography.title)
            Text(message).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            if let actionTitle { Button(actionTitle, action: action).buttonStyle(PrimaryButtonStyle()).padding(.top, Tokens.Space.xs) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Tokens.Space.xl)
    }
}

/// A short message at the bottom of the window, with an optional way back.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var symbol: String
    var text: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

struct ToastView: View {
    let toast: Toast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Tokens.Space.m) {
            Image(systemName: toast.symbol).foregroundStyle(Tokens.Palette.nightAmber)
            Text(toast.text).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.paper).lineLimit(3)
            if let title = toast.actionTitle {
                Button(title) { toast.action?(); dismiss() }
                    .buttonStyle(.plain).font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.nightLens)
            }
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Tokens.Palette.paperSoft).accessibilityLabel(L("Close"))
        }
        .padding(.horizontal, Tokens.Space.l)
        .padding(.vertical, Tokens.Space.m)
        .background(Tokens.Palette.nightRaised, in: RoundedRectangle(cornerRadius: Tokens.Radius.large, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toast")
    }
}

/// A small picture of a look: its background with a window on it.
struct LookSwatch: View {
    let look: Look

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                switch look.background.kind {
                case .gradient: SceneRenderer.drawGradient(look.background, in: cg, size: size)
                case .color: cg.setFillColor((look.background.colors.first ?? RGB(0, 0, 0)).cgColor); cg.fill(CGRect(origin: .zero, size: size))
                default: cg.setFillColor(CGColor(gray: 0.08, alpha: 1)); cg.fill(CGRect(origin: .zero, size: size))
                }
            }
            let inset = max(look.padding * 2.2, 0) * min(size.width, size.height)
            let window = CGRect(origin: .zero, size: size).insetBy(dx: inset * 1.3, dy: inset)
            let shape = Path(roundedRect: window, cornerRadius: look.cornerRadius * 180)
            var shaded = context
            shaded.addFilter(.shadow(color: .black.opacity(look.shadow * 0.7), radius: 4, y: 2))
            shaded.fill(shape, with: .color(Color(hex: 0xFBFAF8)))
            for index in 0..<3 {
                context.fill(Path(ellipseIn: CGRect(x: window.minX + 5 + CGFloat(index) * 5, y: window.minY + 5, width: 3, height: 3)), with: .color(Color(hex: 0xC9C4CF)))
            }
        }
        .accessibilityHidden(true)
    }
}
