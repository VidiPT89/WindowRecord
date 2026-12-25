import SwiftUI

/// Three short steps on the first launch: permission, sources, and a five second try.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    private var permissions: Permissions { .shared }

    var body: some View {
        ZStack {
            Tokens.Palette.background.ignoresSafeArea()
            VStack(spacing: Tokens.Space.xl) {
                Image("Logo").resizable().frame(width: Tokens.Size.logo, height: Tokens.Size.logo).accessibilityHidden(true)
                Group {
                    switch step {
                    case 0: permission
                    case 1: sources
                    default: ready
                    }
                }
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(x: 40).combined(with: .opacity), removal: .offset(x: -40).combined(with: .opacity)))
                .frame(width: 460)
                HStack(spacing: Tokens.Space.s) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule().fill(index == step ? Tokens.Palette.lens : Tokens.Palette.stroke).frame(width: index == step ? 24 : 8, height: 8)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(L("Step %lld of 3", step + 1))
                Button(L("Look around in demo mode")) { Task { await model.enterDemo() } }
                    .buttonStyle(.plain).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.lens).pointingHand()
                    .accessibilityIdentifier("guide.demo")
            }
            .padding(Tokens.Space.xl)
            .animation(Tokens.Motion.adaptive(Tokens.Motion.spring, reduceMotion), value: step)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide")
    }

    private func page(_ title: String, _ text: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: Tokens.Space.l) {
            Text(title).font(Tokens.Typography.display).multilineTextAlignment(.center)
            Text(text).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            content()
        }
    }

    private var permission: some View {
        page(L("Record what matters"), L("WindowRecord zooms in where you click and gives you a finished video. macOS asks for your permission before any app can see the screen.")) {
            let granted = permissions.isGranted(.screen)
            if granted { Label(L("Screen recording is allowed"), systemImage: "checkmark.circle.fill").font(Tokens.Typography.strong).foregroundStyle(Tokens.Palette.success) }
            if permissions.needsRelaunch, !granted {
                Text(L("Turn on WindowRecord in System Settings and then open the app again.")).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.secondary)
                Button(L("Reopen now")) { Permissions.relaunch() }.buttonStyle(PrimaryButtonStyle())
                Button(L("Later")) { step = 1 }.buttonStyle(SoftButtonStyle())
            } else {
                HStack {
                    if !granted { Button(L("Later")) { step = 1 }.buttonStyle(SoftButtonStyle()) }
                    Button(granted ? L("Continue") : L("Allow screen recording")) {
                        if granted { step = 1 } else { Task { await permissions.request(.screen) } }
                    }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var sources: some View {
        page(L("Add your voice and yourself"), L("Each one is asked for only when you turn it on, and you can change your mind at any time.")) {
            SourceToggles().padding(Tokens.Space.m).card()
            Button(L("Continue")) { step = 2 }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
        }
    }

    private var ready: some View {
        page(L("Try it for five seconds"), L("Record something short, click here and there, and see what comes out. You finish with the red button or with %@.", HotKeyAction.record.current.display)) {
            HStack {
                Button(L("Not now")) { model.settings.values.finishedGuide = true }.buttonStyle(SoftButtonStyle())
                Button(L("Record a test")) {
                    model.settings.values.mode = .display
                    model.testRecording()
                }
                .buttonStyle(PrimaryButtonStyle(tint: Tokens.Palette.record)).keyboardShortcut(.defaultAction)
            }
        }
    }
}
