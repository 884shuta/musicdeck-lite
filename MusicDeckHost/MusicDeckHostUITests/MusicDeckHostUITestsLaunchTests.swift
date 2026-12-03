//
//  MusicDeckHostUITestsLaunchTests.swift
//  MusicDeckHostUITests
//
//  Created by 林修多 on 2026/05/10.
//

import XCTest

/// 各 UI 構成で起動画面のスクリーンショットを保存するテストです。
final class MusicDeckHostUITestsLaunchTests: XCTestCase {

    /// Xcode が用意する各 target application UI configuration で同じ起動確認を行います。
    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        // 起動確認で失敗した場合は、スクリーンショット保存まで進めず原因を明確にします。
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        // 起動直後の見た目を添付し、UI 変更時の確認材料にします。
        let app = XCUIApplication()
        app.launch()

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
