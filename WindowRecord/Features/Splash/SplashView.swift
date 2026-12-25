import SwiftUI

/// The short opening. Corners frame the centre, close into a window, and the recording point comes on.
/// It leaves by itself; a click outside the links or any key skips it.
struct SplashView: View {
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var framed = false
    @State private var closed = false
    @State private var focused = false
    @State private var lit = false
    @State private var wave = false
    @State private var letters = 0
    @State private var credits = 0
    @State private var opened = false
    @State private var finished = false
    @FocusState private var hasFocus: Bool
    private static let name = Array("WindowRecord")

    var body: some View {
        ZStack {
            Tokens.Palette.night
            RadialGradient(colors: [Tokens.Palette.nightRecord.opacity(lit ? 0.2 : 0), .clear], center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 440)
            VStack(spacing: Tokens.Space.xl) {
                Spacer()
                lens
                title
                Spacer()
                links.padding(.bottom, Tokens.Space.xxl)
            }
            .opacity(opened && !reduceMotion ? 0 : 1)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .focusable()
        .focusEffectDisabled()
        .focused($hasFocus)
        .onKeyPress { _ in finish(); return .handled }
        .task { await run() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("splash")
    }

    private var lens: some View {
        ZStack {
            FrameCorners(arm: 0.2, radius: 22, spread: framed ? 0 : 150)
                .stroke(Tokens.Palette.paper, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .frame(width: 150, height: 130)
                .opacity(framed ? (closed ? 0 : 1) : 0)
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(hex: 0xEADFD2)], startPoint: .top, endPoint: .bottom))
                .frame(width: 132, height: 114)
                .blur(radius: focused ? 0 : 18)
                .scaleEffect(closed ? 1 : 1.16)
                .opacity(closed ? 1 : 0)
                .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            Circle().stroke(Tokens.Palette.nightRecord, lineWidth: 2)
                .frame(width: 54, height: 54)
                .scaleEffect(wave ? 6 : 1)
                .opacity(lit && !wave ? 0.9 : 0)
            Circle().fill(RadialGradient(colors: [Color(hex: 0xFF7A5E), Tokens.Palette.recordDeep], center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: 46))
                .frame(width: 54, height: 54)
                .scaleEffect(lit ? 1 : 0.2)
                .opacity(lit ? 1 : 0)
        }
        .frame(height: 170)
        // The lens opens until it is the whole window.
        .scaleEffect(opened && !reduceMotion ? 9 : 1)
        .accessibilityHidden(true)
    }

    private var title: some View {
        HStack(spacing: 0) {
            ForEach(Self.name.indices, id: \.self) { index in
                let shown = index < letters
                Text(String(Self.name[index]))
                    .font(Tokens.Typography.splashName)
                    .foregroundStyle(index < 6 ? Tokens.Palette.paper : Tokens.Palette.nightRecord)
                    .opacity(shown ? 1 : 0)
                    .blur(radius: shown || reduceMotion ? 0 : 8)
                    .offset(y: shown || reduceMotion ? 0 : 10)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("WindowRecord")
        .accessibilityIdentifier("splash.name")
    }

    /// The same in both languages: never translated.
    private var links: some View {
        VStack(spacing: Tokens.Space.s) {
            Text(Links.author).font(Tokens.Typography.splashCredit).foregroundStyle(Tokens.Palette.paper)
                .modifier(Entrance(visible: credits > 0)).accessibilityIdentifier("splash.author")
            link(Links.website, Links.websiteURL).modifier(Entrance(visible: credits > 1)).accessibilityIdentifier("splash.website")
            link(Links.github, Links.githubURL).modifier(Entrance(visible: credits > 2)).accessibilityIdentifier("splash.github")
        }
    }

    private func link(_ text: String, _ url: URL) -> some View {
        Link(destination: url) { Text(text).font(Tokens.Typography.splashLink).foregroundStyle(Tokens.Palette.paperSoft).underline(color: Tokens.Palette.paperSoft.opacity(0.3)) }
            .pointingHand()
            .accessibilityLabel(text)
    }

    private struct Entrance: ViewModifier {
        let visible: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        func body(content: Content) -> some View { content.opacity(visible ? 1 : 0).offset(y: visible || reduceMotion ? 0 : 8) }
    }

    private func run() async {
        hasFocus = true
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) {
                framed = true; closed = true; focused = true; lit = true; wave = true
                letters = Self.name.count
                credits = 3
            }
            try? await Task.sleep(for: .seconds(Tokens.Motion.reducedSplash))
            return finish()
        }
        let start = Date()
        try? await Task.sleep(for: .milliseconds(60))
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { framed = true }
        try? await Task.sleep(for: .milliseconds(420))
        withAnimation(.easeInOut(duration: 0.26)) { closed = true }
        withAnimation(.easeOut(duration: 0.4)) { focused = true }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(Tokens.Motion.elastic) { lit = true }
        withAnimation(.easeOut(duration: 0.9).delay(0.12)) { wave = true }
        for index in 1...Self.name.count {
            withAnimation(.easeOut(duration: 0.24)) { letters = index }
            try? await Task.sleep(for: .milliseconds(38))
        }
        for index in 1...3 {
            withAnimation(Tokens.Motion.spring) { credits = index }
            try? await Task.sleep(for: .milliseconds(130))
        }
        try? await Task.sleep(for: .seconds(max(0.1, Tokens.Motion.splash - 0.35 - Date().timeIntervalSince(start))))
        guard !finished else { return }
        withAnimation(.easeIn(duration: 0.32)) { opened = true }
        try? await Task.sleep(for: .milliseconds(240))
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}
