//
//  MusicDeckHostUITests.swift
//  MusicDeckHostUITests
//
//  Created by 林修多 on 2026/05/10.
//

import XCTest

/// アプリ起動と基本的な UI テストの雛形です。
final class MusicDeckHostUITests: XCTestCase {

    override func setUpWithError() throws {
        // UI テストでは最初の失敗で止め、後続の操作が誤った状態で進まないようにします。
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        // 将来、テスト用状態を作った場合の後片付けをここに集約します。
    }

    @MainActor
    func testExample() throws {
        // アプリがクラッシュせず起動できることを確認する最小テストです。
        let app = XCUIApplication()
        app.launch()
    }

    @MainActor
    func testLaunchPerformance() throws {
        // 起動時間の推移を Xcode の performance baseline で追えるようにします。
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
