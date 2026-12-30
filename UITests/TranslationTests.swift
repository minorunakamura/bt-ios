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

        open(other, showing: "Another page.")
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

    func testTranslatesWhatIsInViewFirst() throws {
        // 40 paragraphs, 4 in a screen (the gaps keep the next ones off its edges). The page writes down the order in
        // which they change, and when it jumps.
        let paragraphs = (10..<50).map { "<p id=\"p\($0)\">Paragraph \($0).</p>" }.joined()
        let page = try serve("""
            <meta name="viewport" content="width=device-width">
            <style>p { height: 24vh; margin: 0 0 2vh } button { position: fixed; right: 0; top: 0; font-size: 2em }</style>
            <button onclick="show(40); log('jump')">Jump</button>\(paragraphs)<pre>Log:</pre><script>
            const log = (what) => { document.querySelector("pre").firstChild.data += " " + what }
            const show = (number) => document.getElementById("p" + number).scrollIntoView()
            new MutationObserver((records) => {
              for (const { target } of records) if (target.localName === "p") log(target.id)
            }).observe(document, { childList: true, subtree: true })
            show(25)
            </script>
            """)
        launch(fakeDelay: 100)
        open(page, showing: "Paragraph 25.")
        button.tap()
        let log = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Log:'")).firstMatch
        wait(for: [expectation(for: NSPredicate(format: "label MATCHES 'Log:( p[0-9]+){4,}'"), evaluatedWith: log)], timeout: 20)
        app.webViews.buttons["Jump"].tap()
        waitForButton("完了", timeout: 60)

        let done = log.label.split(separator: " ").dropFirst().map(String.init)
        XCTAssertEqual(Set(done.prefix(4)), ["p25", "p26", "p27", "p28"])
        // The look-ahead range comes before the top of the page.
        XCTAssertEqual(Set(done.filter { $0 != "jump" }.prefix(8)), Set((25...32).map { "p\($0)" }), log.label)
        let jump = try XCTUnwrap(done.firstIndex(of: "jump"))
        XCTAssertLessThan(jump, 20)
        // Before those in view now come only the 4 that were being translated, and 4 that may start as the page scrolls.
        XCTAssertTrue(Set(done[jump...].prefix(13)).isSuperset(of: ["p40", "p41", "p42", "p43"]), log.label)
        XCTAssertEqual(done.filter { $0 != "jump" }.sorted(), (10..<50).map { "p\($0)" })
    }

    func testFollowsThePageAsItChanges() throws {
        let page = try serve("""
            <button onclick="change()">Change</button> <button onclick="hide()">Hide</button>
            <button onclick="back()">Show</button> <button onclick="edit()">Edit</button>
            <p>First text.</p><div><p id="tab">Tab text.</p></div><p id="kept">Kept text.</p><p id="live">Live text.</p>
            <ul><li id="empty"></li><li id="outer">Outer text.</li></ul>
            <p id="changed">Old text.</p><p id="removed">Removed text.</p><p id="last">Last text.</p>
            <form name="title"></form>
            <script>
            const $ = (id) => document.getElementById(id)
            const tab = $("tab"), live = $("live").firstChild
            function change() {
              $("changed").firstChild.data = "New text."
              $("removed").remove()
              $("empty").textContent = "Filled text."
              $("outer").innerHTML = "<p>Inner text.</p>"
              $("kept").insertAdjacentHTML("afterend", "<p>Added text.</p>")
              $("last").insertAdjacentHTML("beforeend", '<img alt="Picture" width="20" height="20">')
            }
            const hide = () => tab.remove()
            const back = () => document.querySelector("div").append(tab)
            function edit() {
              live.data = "Fresh text."
              $("kept").append(" More text.")
            }
            </script>
            """)
        launch(fakeDelay: 200)
        open(page, showing: "First text.")
        button.tap()
        waitForButton("翻訳中", timeout: 10)
        app.webViews.buttons["Change"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Added text."].waitForExistence(timeout: 5))
        waitForButton("完了", timeout: 60)
        let names = ["First", "Tab", "Kept", "Added", "Live", "Filled", "Inner", "New", "Last"]
        XCTAssertEqual(try text(), names.map { "［訳］\($0)text." }.joined())
        XCTAssertTrue(app.webViews.images["Picture"].exists)

        app.webViews.buttons["Hide"].tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Tab text."].waitForNonExistence(timeout: 5))
        app.webViews.buttons["Show"].tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Tab text."].waitForExistence(timeout: 5))
        app.webViews.buttons["Edit"].tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Fresh text."].waitForExistence(timeout: 20))
        waitForButton("完了", timeout: 20)
        XCTAssertEqual(
            try text(),
            "［訳］Firsttext.［訳］Tabtext.［訳］Kepttext.Moretext.［訳］Addedtext.［訳］Freshtext."
                + "［訳］Filledtext.［訳］Innertext.［訳］Newtext.［訳］Lasttext.")

        button.tap()
        waitForButton("オフ", timeout: 10)
        XCTAssertTrue(app.webViews.staticTexts["Tab text."].waitForExistence(timeout: 5))
        XCTAssertEqual(
            try text(), "Firsttext.Tabtext.Kepttext.Moretext.Addedtext.Freshtext.Filledtext.Innertext.Newtext.Lasttext.")
    }

    func testStopsTranslatingParagraphsThatReactToTheirTranslation() throws {
        // The page adds a note to every link it has not seen, and a translated link is a new one. Only in "Marked" does
        // the note leave a mark on the link itself.
        let page = try serve("""
            <p>Plain text.</p><p id="marked">Marked <a href="#m">link</a> text.</p>
            <p id="inside">Inside <a href="#i">link</a> text.</p><p id="after">After <a href="#a">link</a> text.</p>
            <script>
            const seen = new WeakSet()
            function annotate() {
              for (const link of document.querySelectorAll("#marked a:not([data-seen])")) {
                link.dataset.seen = ""
                link.append(" (note)")
              }
              for (const link of document.querySelectorAll("#inside a, #after a")) {
                if (seen.has(link)) continue
                seen.add(link)
                if (link.closest("#inside")) link.append(" (note)")
                else link.insertAdjacentHTML("afterend", "<small> (note)</small>")
              }
            }
            annotate()
            new MutationObserver(annotate).observe(document.body, { childList: true, subtree: true })
            </script>
            """)
        launch(fakeDelay: 5)
        open(page, showing: "Plain text.")
        button.tap()
        waitForButton("完了", timeout: 30)
        // Between a translation and the reaction to it, the button can show "完了" for a moment.
        Thread.sleep(forTimeInterval: 2)
        let translated = try text()
        for paragraph in ["Plaintext.", "Markedlink(note)text.", "Inside", "After"] {
            XCTAssertTrue(translated.contains("［訳］\(paragraph)"), translated)
        }
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(try text(), translated)
        XCTAssertEqual(button.value as? String, "完了")
    }

    func testFollowsAParagraphThatChangesAgainAndAgain() throws {
        let page = try serve("""
            <button onclick="edit()">Edit</button><p>Text 0.</p>
            <script>
            let number = 0
            const edit = () => { document.querySelector("p").textContent = `Text ${++number}.` }
            </script>
            """)
        launch(fakeDelay: 0)
        open(page, showing: "Text 0.")
        button.tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Text 0."].waitForExistence(timeout: 10))
        for number in 1...4 {
            // A change within 1 second of the translation would count as a reaction to it.
            Thread.sleep(forTimeInterval: 1.5)
            app.webViews.buttons["Edit"].tap()
            XCTAssertTrue(app.webViews.staticTexts["［訳］Text \(number)."].waitForExistence(timeout: 10))
        }
        waitForButton("完了", timeout: 10)
    }

    // The page's text, without the list's bullets and the labels of its buttons.
    private func text() throws -> String {
        ["•", "Change", "Hide", "Show", "Edit"].reduce(try pageContent().text) { $0.replacing($1, with: "") }
    }

    private func open(_ address: String, showing text: String) {
        app.textFields["アドレス"].tap()
        app.textFields["アドレス"].typeText("\(address)\n")
        XCTAssertTrue(app.webViews.staticTexts[text].waitForExistence(timeout: 10))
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
