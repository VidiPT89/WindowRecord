import AppKit
import RecordCore
import SwiftUI
import Testing
@testable import WindowRecord

extension AppFlowTests {
    /// What VoiceOver finds: every control of every screen says what it is.
    @Test func everyControlHasAName() async throws {
        try await ready()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 2400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // SwiftUI describes itself only when someone is listening, as VoiceOver does.
        let listening = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = NSApp.perform(listening, with: true, with: "AXEnhancedUserInterface")
        defer {
            _ = NSApp.perform(listening, with: false, with: "AXEnhancedUserInterface")
            window.close()
        }

        func check(_ name: String, atLeast minimum: Int) async {
            try? await Task.sleep(for: .milliseconds(500))
            var controls = 0, nameless: [String] = []
            // The elements SwiftUI makes answer to these without saying that they do.
            func ask(_ element: NSObject, _ attribute: String) -> Any? {
                element.responds(to: NSSelectorFromString(attribute)) ? element.value(forKey: attribute) : nil
            }
            func visit(_ element: NSObject, depth: Int) {
                // The scroll bars belong to the system.
                guard depth < 60, !(element is NSScroller) else { return }
                let role = ask(element, "accessibilityRole") as? String ?? ""
                if ["AXButton", "AXLink", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXSlider", "AXTextField", "AXImage", "AXColorWell"].contains(role) {
                    controls += 1
                    let named = ask(element, "accessibilityTitleUIElement") as? NSObject
                    let texts = [ask(element, "accessibilityLabel"), ask(element, "accessibilityTitle"), ask(element, "accessibilityPlaceholderValue"), named.flatMap { ask($0, "accessibilityLabel") }, named.flatMap { ask($0, "accessibilityValue") }]
                    if !texts.contains(where: { ($0 as? String)?.isEmpty == false }) { nameless.append("\(role) \(type(of: element)) \(ask(element, "accessibilityIdentifier") ?? "") \(ask(element, "accessibilityValue") ?? "")") }
                }
                for case let child as NSObject in ask(element, "accessibilityChildren") as? [Any] ?? [] { visit(child, depth: depth + 1) }
            }
            if let view = window.contentView { visit(view, depth: 0) }
            #expect(controls >= minimum && nameless.isEmpty, "\(name): \(controls) controls, without a name: \(nameless)")
        }
        func show(_ view: some View) {
            window.contentView = NSHostingView(rootView: view.environment(model).environment(LanguageManager.shared))
            window.orderBack(nil)
        }

        show(RootView())
        for section in AppSection.allCases {
            model.section = section
            await check("\(section)", atLeast: 3)
        }
        model.edit(try #require(model.library.items.first { $0.project.kind != .image && $0.project.hasPicture }))
        let editor = try #require(model.editor)
        await wait { editor.isReady }
        for tab in Inspector.Tab.allCases {
            show(Inspector(editor: editor, tab: tab))
            await check("inspector \(tab)", atLeast: 11)
        }
        model.closeEditor()
        for tab in SettingsTab.allCases {
            SettingsRouter.shared.tab = tab
            show(SettingsView())
            await check("settings \(tab)", atLeast: 1)
        }
    }
}
