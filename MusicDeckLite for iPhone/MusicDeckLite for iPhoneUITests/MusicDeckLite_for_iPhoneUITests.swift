import XCTest

final class MusicDeckLite_for_iPhoneUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }


    @MainActor
    func testDisconnectedScreenOffersQRScanner() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "YES",
            "--ui-testing-disable-network"
        ]
        app.launch()

        XCTAssertTrue(app.buttons["scan-mac-qr"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testConnectedDeckCanOpenSettings() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "YES",
            "--ui-testing-preview",
            "--ui-testing-disable-network"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["After Hours"].waitForExistence(timeout: 3))
        let settingsButton = app.buttons["deck-settings"]
        XCTAssertTrue(settingsButton.exists)
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testDeckControlsFitInBothOrientations() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "YES",
            "--ui-testing-preview", "--ui-testing-disable-network"
        ]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(app.staticTexts["After Hours"].waitForExistence(timeout: 5))

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            let isPortrait = orientation == .portrait
            let rotated = NSPredicate { _, _ in
                let frame = app.frame
                return isPortrait ? frame.height > frame.width : frame.width > frame.height
            }
            expectation(for: rotated, evaluatedWith: app)
            waitForExpectations(timeout: 5)

            let controls = [app.buttons["前の曲"], app.buttons["一時停止"], app.buttons["次の曲"], app.buttons["deck-settings"]]
                + ["window_fullscreen", "window_minimize", "window_left_half", "window_right_half"].map { app.buttons[$0] }
            for button in controls {
                XCTAssertTrue(button.isHittable, button.identifier)
                // 回転後のフレーム計算に伴う浮動小数点の丸め誤差を許容する。
                XCTAssertGreaterThanOrEqual(button.frame.width, 44 - 0.001)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44 - 0.001)
                XCTAssertTrue(app.frame.contains(button.frame), button.identifier)
            }
            if isPortrait {
                let settings = app.buttons["deck-settings"].frame
                XCTAssertLessThanOrEqual(settings.maxY, 65, "Settings should sit beside Dynamic Island")
                XCTAssertGreaterThan(settings.midX, app.frame.midX)
            }
            for id in ["window_fullscreen", "window_minimize", "window_left_half", "window_right_half"] {
                let frame = app.buttons[id].frame
                XCTAssertEqual(frame.width, frame.height, accuracy: 1, "Shortcut tiles must be square")
            }
            XCTAssertFalse(app.staticTexts["ショートカット"].exists)
            XCTAssertFalse(app.staticTexts["MusicDeck"].exists)
            XCTAssertFalse(app.staticTexts["Studio Mac"].exists)
            XCTAssertFalse(app.staticTexts["未設定"].exists)
            XCTAssertFalse(app.buttons["lite-app-slot-0"].exists)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Deck-\(orientation.rawValue)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
    }

    @MainActor
    func testConnectionScreenScrollsWithAccessibilityText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "--ui-testing-disable-network"
        ]
        app.launch()
        let settings = app.buttons["deck-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.isHittable)
        let download = app.buttons["Mac版の準備手順に戻る"]
        for _ in 0..<12 {
            if download.isHittable && app.frame.contains(download.frame) { break }
            app.swipeUp()
        }
        XCTAssertTrue(download.isHittable)
        XCTAssertTrue(app.frame.contains(download.frame))
        XCTAssertTrue(settings.isHittable, "Settings stays accessible while scrolling")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Connection-Accessibility"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        settings.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testDeckShortcutsRemainReachableWithAccessibilityText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-MusicDeckLite.macSetup.completed", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "--ui-testing-preview", "--ui-testing-disable-network"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["After Hours"].waitForExistence(timeout: 5))
        let lastShortcut = app.buttons["window_right_half"]
        for _ in 0..<6 {
            if lastShortcut.isHittable && app.frame.contains(lastShortcut.frame) { break }
            app.swipeUp()
        }
        XCTAssertTrue(lastShortcut.isHittable)
        XCTAssertTrue(app.frame.contains(lastShortcut.frame))
        let first = app.buttons["window_fullscreen"].frame
        let second = app.buttons["window_minimize"].frame
        let third = app.buttons["window_left_half"].frame
        XCTAssertEqual(first.minY, second.minY, accuracy: 1)
        XCTAssertGreaterThan(third.minY, first.maxY)
        XCTAssertGreaterThanOrEqual(lastShortcut.frame.width, 44)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Deck-Accessibility"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = [
                "-MusicDeckLite.macSetup.completed", "YES",
                "--ui-testing-disable-network"
            ]
            app.launch()
        }
    }
}
