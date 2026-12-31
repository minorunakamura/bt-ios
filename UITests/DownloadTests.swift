import XCTest

// The introduction and the download of a model, with the fake download and the fake engine.
@MainActor
final class DownloadTests: XCTestCase {
    private let app = XCUIApplication()
    private var translateButton: XCUIElement { app.buttons["翻訳"] }
    private var resumeButton: XCUIElement { app.buttons["再開"] }
    private var downloadButton: XCUIElement { app.buttons["ライセンスに同意して取得"] }

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testIntroductionThenDownloadThenTranslation() {
        launch("-resetModels", "YES")
        for title in ["英語のページを、日本語で読む", "翻訳は端末の中で", "原文も確かめられる"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title)
            XCTAssertFalse(downloadButton.exists)
            XCTAssertFalse(translateButton.exists)
            app.buttons["次へ"].tap()
        }

        XCTAssertTrue(downloadButton.waitForExistence(timeout: 10))
        XCTAssertTrue(row("0.8B").isSelected)
        XCTAssertFalse(row("2B").isSelected)
        XCTAssertTrue(row("0.8B").label.contains("0.57GB"))
        XCTAssertTrue(row("2B").label.contains("1.8GB"))
        // A button to iOS 26, a link to iOS 27.
        XCTAssertTrue(app.descendants(matching: .any)["公式のページで読む"].exists)
        // The first and the last line of the license.
        XCTAssertTrue(app.staticTexts["PLaMoコミュニティライセンス契約"].exists)
        XCTAssertTrue(app.staticTexts["2026 年 11 月 17 日改定"].exists)
        XCTAssertFalse(translateButton.exists)

        downloadButton.tap()
        waitForPartOfTheModel("573MB")
        XCTAssertFalse(downloadButton.exists)
        XCTAssertFalse(translateButton.exists)
        translateTheArticle()
    }

    func testSkippingTheIntroductionAndDownloadingTheLargeModel() {
        launch("-resetModels", "YES")
        XCTAssertTrue(app.buttons["スキップ"].waitForExistence(timeout: 10))
        app.buttons["スキップ"].tap()
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 10))

        // The introduction is shown once. The download stays until there is a model.
        launch()
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 10))
        XCTAssertFalse(translateButton.exists)
        row("2B").tap()
        XCTAssertTrue(row("2B").isSelected)
        XCTAssertFalse(row("0.8B").isSelected)
        downloadButton.tap()
        waitForPartOfTheModel("1807MB")
        translateTheArticle()

        launch()
        XCTAssertTrue(translateButton.waitForExistence(timeout: 10))
        XCTAssertFalse(downloadButton.exists)
    }

    func testStoppingAndResumingAlsoInTheNextLaunch() {
        launch("-resetModels", "YES")
        app.buttons["スキップ"].tap()
        row("2B").tap()
        downloadButton.tap()
        waitForPartOfTheModel("1807MB")
        app.buttons["中止"].tap()
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 5))
        let stopped = received()
        XCTAssertGreaterThan(stopped, 0)
        // Longer than a step of the download.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(received(), stopped)

        resumeButton.tap()
        XCTAssertTrue(app.buttons["中止"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(received(), stopped)
        app.buttons["中止"].tap()
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 5))
        let stoppedAgain = received()
        XCTAssertGreaterThanOrEqual(stoppedAgain, stopped)

        launch()
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["スキップ"].exists)
        XCTAssertFalse(downloadButton.exists)
        XCTAssertFalse(translateButton.exists)
        XCTAssertTrue(app.staticTexts["2B の取得は止まっています。"].exists)
        XCTAssertEqual(received(), stoppedAgain)
        resumeButton.tap()
        XCTAssertTrue(app.buttons["中止"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(received(), stoppedAgain)
        XCTAssertTrue(translateButton.waitForExistence(timeout: 20))
    }

    func testChoosingAnotherModelAfterStopping() {
        launch("-resetModels", "YES")
        app.buttons["スキップ"].tap()
        downloadButton.tap()
        waitForPartOfTheModel("573MB")
        app.buttons["中止"].tap()
        app.buttons["取得をやめてモデルを選び直す"].tap()
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 5))
        XCTAssertFalse(resumeButton.exists)

        // Nothing is left of it for the next launch either.
        launch()
        XCTAssertTrue(downloadButton.waitForExistence(timeout: 10))
        row("2B").tap()
        downloadButton.tap()
        waitForPartOfTheModel("1807MB")
        XCTAssertTrue(translateButton.waitForExistence(timeout: 20))
    }

    func testFailingAndTryingAgain() {
        let failures = [
            ("connection", "通信が切れました。", goesOn: true),
            ("server", "配信元（Hugging Face）がエラーを返しました。", goesOn: false),
            ("storage", "空き容量が足りなくなりました。", goesOn: true),
            ("corrupt", "取得したファイルが壊れていました。", goesOn: false),
        ]
        for (failure, reason, goesOn) in failures {
            launch("-resetModels", "YES", "-fakeDownloadFailTimes", "1", download: failure)
            app.buttons["スキップ"].tap()
            downloadButton.tap()
            let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", reason)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 20), failure)
            XCTAssertTrue(app.staticTexts["0.8B を取得できませんでした。"].exists, failure)
            XCTAssertTrue(app.buttons["取得をやめてモデルを選び直す"].exists, failure)
            XCTAssertFalse(translateButton.exists, failure)
            let failed = received()
            XCTAssertEqual(failed > 0, goesOn, failure)

            app.buttons["再試行"].tap()
            XCTAssertTrue(app.buttons["中止"].waitForExistence(timeout: 5), failure)
            if goesOn {
                XCTAssertGreaterThanOrEqual(received(), failed, failure)
            } else {
                XCTAssertLessThan(received(), 500, failure)
            }
            XCTAssertTrue(translateButton.waitForExistence(timeout: 20), failure)
        }
    }

    func testTooLittleSpaceKeepsTheDownloadFromStarting() {
        launch("-resetModels", "YES", "-fakeFreeSpace", "573")
        app.buttons["スキップ"].tap()
        downloadButton.tap()
        let alert = app.alerts["空き容量が足りません"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["0.8B の取得には 0.57GB の空きが必要です。"].exists)
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(downloadButton.isEnabled)
        XCTAssertFalse(app.buttons["中止"].exists)
    }

    func testExpensiveConnectionIsAskedAboutOnce() {
        launch("-resetModels", "YES", "-fakeExpensive", "YES")
        app.buttons["スキップ"].tap()
        downloadButton.tap()
        let alert = app.alerts["通信量のかかる接続です"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(downloadButton.exists)
        XCTAssertFalse(app.buttons["中止"].exists)

        downloadButton.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["取得する"].tap()
        waitForPartOfTheModel("573MB")
        XCTAssertFalse(app.staticTexts["Wi-Fi につながるのを待っています。"].exists)
        app.buttons["中止"].tap()
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 5))
        resumeButton.tap()
        XCTAssertTrue(app.buttons["中止"].waitForExistence(timeout: 5))
        XCTAssertFalse(alert.exists)
        XCTAssertTrue(translateButton.waitForExistence(timeout: 20))
    }

    func testDownloadStartedOnWiFiWaitsForIt() {
        launch("-resetModels", "YES", "-fakeExpensive", "halfway")
        app.buttons["スキップ"].tap()
        downloadButton.tap()
        let waiting = app.staticTexts["Wi-Fi につながるのを待っています。"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 20))
        let half = received()
        // Longer than a step of the download.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(received(), half)
        XCTAssertTrue(waiting.exists)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 10))
        XCTAssertTrue(translateButton.waitForExistence(timeout: 20))
    }

    private func launch(_ arguments: String..., download: String = "success") {
        app.launchArguments = ["-checkArticle", "YES", "-engine", "fake", "-fakeDownload", download, "-fakeDownloadTime", "6000"] + arguments
        app.launch()
    }

    private func row(_ model: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", model)).firstMatch
    }

    // In MB, as shown.
    private func received() -> Int {
        let label = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+MB / [0-9]+MB")).firstMatch.label
        return Int(label.prefix { $0 != "M" })!
    }

    private func waitForPartOfTheModel(_ size: String) {
        let part = NSPredicate(format: "label MATCHES %@ AND NOT label BEGINSWITH %@", "[1-9][0-9]*MB / \(size)", size)
        XCTAssertTrue(app.staticTexts.matching(part).firstMatch.waitForExistence(timeout: 5))
    }

    private func translateTheArticle() {
        XCTAssertTrue(translateButton.waitForExistence(timeout: 20))
        XCTAssertTrue(app.webViews.staticTexts["Git"].firstMatch.waitForExistence(timeout: 30))
        wait(for: [expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: translateButton)], timeout: 10)
        translateButton.tap()
        wait(for: [expectation(for: NSPredicate(format: "value == '完了'"), evaluatedWith: translateButton)], timeout: 60)
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Gitの設計目標'")).firstMatch.exists)
    }
}
