import XCTest

final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMacSetupFixedFooterAndScrollableSteps() {
        for largeText in [false, true] {
            let app = launch(largeText: largeText)
            let footer = app.buttons["接続画面へ"]
            XCTAssertTrue(footer.waitForExistence(timeout: 5))
            assertVisible(footer, in: app)
            let initialY = footer.frame.minY
            capture("Mac-Setup-\(largeText ? "AX" : "Default")")
            let lastStep = app.staticTexts["この iPhone で Mac の接続 QR を読み取る"]
            for _ in 0..<16 {
                if lastStep.isHittable && app.frame.contains(lastStep.frame) { break }
                app.scrollViews.firstMatch.swipeUp()
            }
            XCTAssertTrue(lastStep.isHittable)
            assertVisible(footer, in: app)
            XCTAssertEqual(footer.frame.minY, initialY, accuracy: 1)
            capture("Mac-Steps-\(largeText ? "AX" : "Default")")
            app.terminate()
        }
    }


    @MainActor
    private func launch(largeText: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "NO",
            "--ui-testing-disable-network"
        ]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func assertVisible(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.isHittable)
        XCTAssertTrue(app.frame.contains(element.frame))
        XCTAssertGreaterThanOrEqual(element.frame.height, 44)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44)
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
