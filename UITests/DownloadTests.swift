import XCTest

// The introduction and the download of a model, with the fake download and the fake engine.
@MainActor
final class DownloadTests: XCTestCase {
    private let app = XCUIApplication()
    private var translateButton: XCUIElement { app.buttons["翻訳"] }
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

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-checkArticle", "YES", "-engine", "fake", "-fakeDownload", "success", "-fakeDownloadTime", "6000"] + arguments
        app.launch()
    }

    private func row(_ model: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", model)).firstMatch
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
