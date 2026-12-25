import XCTest

/// Drives the app in demo mode, in English, with a clean store.
@MainActor
final class WindowRecordUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }
    override func tearDown() async throws { app.terminate() }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-NSTreatUnknownArgumentsAsOpen", "NO", "-ApplePersistenceIgnoreState", "YES", "-uiTesting", "YES"] + arguments
        app.launch()
        app.activate()
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }

    private func click(_ identifier: String, timeout: Double = 20) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "Missing: \(identifier)")
        target.click()
    }

    func testRecordEditAndExport() {
        launch()
        click("mode.display")
        click("source.microphone")
        click("record")
        XCTAssertTrue(element("bar.finish").waitForExistence(timeout: 15))
        sleep(2)
        click("bar.pause")
        click("bar.pause")
        sleep(1)
        click("bar.finish")

        XCTAssertTrue(element("editor").waitForExistence(timeout: 20))
        click("look.lagoon")
        XCTAssertTrue(element("undo").isEnabled)
        click("undo")
        click("tab.captions")
        click("makeCaptions")
        XCTAssertTrue(app.staticTexts["Show them on the video"].waitForExistence(timeout: 10))
        click("tab.notes")
        click("add.text")
        XCTAssertTrue(element("annotationText").waitForExistence(timeout: 5))
        click("export")
        click("preset.small")
        click("startExport")
        XCTAssertTrue(element("exportDone").waitForExistence(timeout: 60))

        click("sidebar.library")
        XCTAssertGreaterThanOrEqual(app.descendants(matching: .any).matching(identifier: "recording").count, 2)
    }

    func testLanguageAndAppearance() {
        launch(["-settingsTab", "general"])
        let portuguese = element("language.portuguese")
        XCTAssertTrue(portuguese.waitForExistence(timeout: 20))
        portuguese.click()
        XCTAssertTrue(app.staticTexts["Idioma"].waitForExistence(timeout: 5))
        click("appearance.dark")
        XCTAssertTrue(element("appearance.dark").isSelected)
        click("appearance.light")
        XCTAssertTrue(element("appearance.light").isSelected)
        element("language.english").click()
        XCTAssertTrue(app.staticTexts["Language"].waitForExistence(timeout: 5))
    }

    func testOpeningPresentation() {
        launch(["-showSplash", "YES"])
        XCTAssertTrue(app.staticTexts["Developed by David Arsénio Martins"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("splash.website").exists)
        XCTAssertTrue(element("splash.github").exists)
        // It leaves by itself.
        XCTAssertTrue(element("splash").waitForNonExistence(timeout: 8))
        XCTAssertTrue(element("record").waitForExistence(timeout: 5))
    }
}
