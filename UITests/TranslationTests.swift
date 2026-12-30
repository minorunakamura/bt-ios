import Network
import XCTest

// The app with the fake engine and the check article. What is on the page is read as VoiceOver reads it.
@MainActor
final class TranslationTests: XCTestCase {
    private let app = XCUIApplication()
    private var button: XCUIElement { app.buttons["翻訳"] }

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testTranslatesTheArticleAndPutsTheOriginalBack() throws {
        launch(fakeDelay: 0)
        let original = try pageContent()
        XCTAssertEqual(button.value as? String, "オフ")

        button.tap()
        waitForButton("完了", timeout: 60)
        let translated = try pageContent()
        let shown = try recording().filter { appears($0.translation, in: translated) }
        XCTAssertEqual(shown.count, 79)
        // A heading such as "Git" may be translated as it is.
        let left = shown.filter { $0.translation != $0.source && appears($0.source, in: translated) }
        XCTAssertEqual(left.map(\.source), [])
        // The model lost a tag of the paragraph about Windows both times, so its translation is text alone, without its
        // 6 links and the footnotes [80] and [81]. Every other link and footnote stays.
        XCTAssertEqual(translated.links.count, original.links.count - 8)
        XCTAssertEqual(footnotes(translated), footnotes(original).filter { $0 != "[80]" && $0 != "[81]" })

        button.tap()
        waitForButton("オフ", timeout: 10)
        let restored = try pageContent()
        XCTAssertEqual(restored.text, original.text)
        XCTAssertEqual(restored.links, original.links)
    }

    func testLeavingThePageTurnsTranslationOff() throws {
        let other = try serve("""
            <p>Another page.</p><a href="/next">Next</a> <a href="javascript:history.back()">Back</a>
            <pre></pre><script>
            addEventListener("pageshow", (e) => { if (e.persisted) document.querySelector("pre").textContent = "Kept." })
            </script>
            """)
        launch(fakeDelay: 50)
        button.tap()
        waitForButton("翻訳中", timeout: 10)

        let address = app.textFields["アドレス"]
        address.tap()
        address.typeText("\(other)\n")
        XCTAssertTrue(app.webViews.staticTexts["Another page."].waitForExistence(timeout: 10))
        waitForButton("オフ", timeout: 10)

        button.tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Another page."].waitForExistence(timeout: 10))
        waitForButton("完了", timeout: 10)

        // A page kept in the back/forward cache comes back in its original text.
        app.webViews.links["Next"].tap()
        waitForButton("オフ", timeout: 10)
        app.webViews.links["Back"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Kept."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Another page."].exists)
        XCTAssertEqual(button.value as? String, "オフ")
    }

    private func launch(fakeDelay: Int) {
        app.launchArguments = ["-checkArticle", "YES", "-engine", "fake", "-fakeDelay", "\(fakeDelay)"]
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Git"].firstMatch.waitForExistence(timeout: 30))
        wait(for: [expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: button)], timeout: 10)
    }

    private func waitForButton(_ value: String, timeout: TimeInterval) {
        wait(for: [expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: button)], timeout: timeout)
    }

    // All of the page's text without whitespace, and its links' labels.
    private func pageContent() throws -> (text: String, links: [String]) {
        var text = ""
        var links: [String] = []
        func walk(_ element: any XCUIElementSnapshot) {
            if element.elementType == .link { links.append(element.label) }
            if element.elementType == .staticText { text += element.label }
            element.children.forEach(walk)
        }
        walk(try app.webViews.firstMatch.snapshot())
        return (withoutSpaces(text), links)
    }

    private func footnotes(_ content: (text: String, links: [String])) -> [String] {
        content.links.filter { $0.wholeMatch(of: /\[\w+\]/) != nil }.sorted()
    }

    // source as sent -> the last answer recorded for it.
    private func recording() throws -> [(source: String, translation: String)] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "check-article", withExtension: "jsonl"))
        var last: [String: String] = [:]
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let item = try JSONDecoder().decode([String: String].self, from: Data(line.utf8))
            last[try XCTUnwrap(item["source"])] = item["translation"]
        }
        return last.map { ($0.key, $0.value) }
    }

    // The text between the tags is on the page in this order, with no more between than what was sent empty
    // (footnote marks) or kept as it was (code).
    private func appears(_ tagged: String, in content: (text: String, links: [String])) -> Bool {
        let pieces = tagged.replacing(/<code[^>]*>[^<]*<\/code>/, with: "<code>").split(separator: /<[^>]*>/).map {
            withoutSpaces($0.replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&amp;", with: "&"))
        }
        // The article hides one link, "[update]": it is translated but not shown.
        let pattern = pieces.filter { !$0.isEmpty && $0 != "更新" }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: ".{0,80}?")
        return content.text.range(of: pattern, options: .regularExpression) != nil
    }

    private func withoutSpaces(_ text: some StringProtocol) -> String { String(text.filter { !$0.isWhitespace }) }

    // Serves one page on this machine until the test ends.
    private func serve(_ html: String) throws -> String {
        let listener = try NWListener(using: .tcp)
        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        addTeardownBlock { listener.cancel() }
        wait(for: [ready], timeout: 10)
        return "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/"
    }
}
