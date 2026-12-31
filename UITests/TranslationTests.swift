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
            // The end of a preview and the translation after it come together, as one change.
            new MutationObserver((records) => {
              for (const target of new Set(records.map((record) => record.target)))
                if (target.localName === "p" && !target.textContent.endsWith("…")) log(target.id)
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
        // Its translation may have begun to show.
        let added = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Added'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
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

    func testShowsTheTranslationSoFarAndKeepsWhatIsBelowInPlace() throws {
        // In every frame the page looks at what its paragraphs show and where the text below them is. The first line has
        // room for the mark the fake engine adds, and line-height is set because Japanese text is higher by default: the
        // translation is as high as the original. Without a doctype, the height of a cell includes its padding.
        let words = "A.<br>Words that go on over more than one line of the page, and then <a href=\"#w\">a link</a> to follow."
        let page = try serve("""
            <meta name="viewport" content="width=device-width">
            <style>
              body, td { line-height: 1.5 }
              .box { padding: 12px; border: 3px solid } .border { box-sizing: border-box; opacity: 0.5 } td { padding: 8px; border: 1px solid }
            </style>
            <pre id="log">Log:</pre>
            <p id="plain">\(words)</p><div>.</div>
            <p class="box" style="min-height: 10px !important; color: green;">\(words)</p><div>.</div>
            <p class="box border">\(words)</p><div>.</div>
            <table><tr><td>\(words)</td><td>123</td></tr><tr><td>1</td><td>\(words) \(words)</td></tr></table><div>.</div>
            <script>
            const paragraphs = [...document.querySelectorAll("p, td")].filter((el) => el.querySelector("a"))
            // In any order.
            const style = (el) => el.getAttribute("style")?.split(";").map((part) => part.trim()).sort().join(";")
            const styles = paragraphs.map(style)
            const opacity = (el) => Number(getComputedStyle(el).opacity)
            const opacities = new Map(paragraphs.map((el) => [el, opacity(el)]))
            const below = [...document.querySelectorAll("div")]
            const tops = () => below.map((el) => el.getBoundingClientRect().top + scrollY)
            const first = tops()
            const isPreview = (el) => el.textContent.endsWith("…")
            const texts = paragraphs.map(() => []), times = paragraphs.map(() => [])
            let moved = 0, links = 0, bright = 0
            new MutationObserver((records) => {
              const changed = new Set(records.map(({ target }) => target.nodeType === Node.TEXT_NODE ? target.parentNode : target))
              paragraphs.forEach((el, i) => {
                if (!changed.has(el) || !isPreview(el)) return
                texts[i].push(el.textContent.slice(0, -1))
                times[i].push(performance.now())
              })
            }).observe(document.body, { childList: true, characterData: true, subtree: true })
            function look() {
              const previews = paragraphs.filter(isPreview)
              if (previews.length > 0) {
                moved = Math.max(moved, ...tops().map((top, i) => Math.abs(top - first[i])))
                links += previews.filter((el) => el.querySelector("a")).length
                bright += previews.filter((el) => opacity(el) >= opacities.get(el)).length
              }
              requestAnimationFrame(look)
            }
            look()
            setInterval(() => {
              // While a tag is being generated the text stays the same.
              const grows = texts.every((list) => new Set(list).size > 3 && list.every((text, i) => text.startsWith(list[i - 1] ?? "")))
              const gap = Math.min(...times.flatMap((list) => list.slice(1).map((time, i) => time - list[i])))
              const left = paragraphs.filter((el, i) => isPreview(el) || !el.querySelector("a") || style(el) !== styles[i] || opacity(el) !== opacities.get(el)).length
              document.getElementById("log").textContent = `Log: grows ${grows}, moved ${moved.toFixed(1)}, links ${links}, bright ${bright}, often ${gap < 149}, left ${left}, gap ${Math.round(gap)}`
            }, 500)
            </script>
            """)
        launch(fakeDelay: 20)
        open(page, showing: "123")
        button.tap()
        waitForButton("完了", timeout: 60)
        let log = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Log:'")).firstMatch
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(
            log.label.hasPrefix("Log: grows true, moved 0.0, links 0, bright 0, often false, left 0,"), log.label)
        XCTAssertEqual(try pageContent().text.components(separatedBy: "［訳］").count - 1, 5)
    }

    func testPutsAPreviewedParagraphBack() throws {
        // The page says what its paragraph holds. Its script can keep a node of the original and change it, or add to it.
        let page = try serve("""
            <button onclick="add()">Add</button>
            <p id="styled" style="opacity: 0.9; min-height: 30px !important;">Styled text with <a href="#s">a link</a> that stays.</p>
            <p id="bare">Bare text with <a href="#b">a link</a> that stays.</p><pre></pre>
            <script>
            const $ = (id) => document.getElementById(id)
            const first = ["styled", "bare"].map((id) => $(id).outerHTML)
            const link = document.querySelector("#bare a")
            function add() {
              link.textContent = "a new link"
              $("styled").append(" Added.")
            }
            const expected = () => [first[0].replace("</p>", " Added.</p>"), first[1].replace("a link", "a new link")]
            setInterval(() => {
              const now = ["styled", "bare"].map((id) => $(id).outerHTML)
              const is = (list) => list.every((html, i) => html === now[i])
              const previews = ["styled", "bare"].filter((id) => $(id).textContent.endsWith("…")).length
              document.querySelector("pre").textContent = `Log: ${previews === 2 ? "previews" : is(first) ? "original" : is(expected()) ? "changed" : "other"}`
            }, 100)
            </script>
            """)
        launch(fakeDelay: 200)
        open(page, showing: "Log: original")
        let shows = { (state: String) in
            XCTAssertTrue(self.app.webViews.staticTexts["Log: \(state)"].waitForExistence(timeout: 5), state)
        }
        button.tap()
        shows("previews")
        button.tap()
        waitForButton("オフ", timeout: 5)
        shows("original")

        button.tap()
        shows("previews")
        app.webViews.buttons["Add"].tap()
        // From here on they are translated without a preview.
        shows("changed")
        waitForButton("完了", timeout: 60)
        XCTAssertTrue(app.webViews.links["a new link"].exists)
        XCTAssertTrue(try pageContent().text.contains("［訳］Styledtextwithalinkthatstays.Added."))
        button.tap()
        waitForButton("オフ", timeout: 5)
        shows("changed")
    }

    func testStopsTranslatingParagraphsThatReactToTheirPreview() throws {
        // The page adds a note whenever it sees a preview: after it, in its place, by rewriting it, or
        // by adding to its HTML or its text.
        let page = try serve("""
            <p>Plain text.</p><p id="after">After text that is long.</p><p id="instead">Instead text that is long.</p>
            <p id="within">Within text that is long.</p><p id="html">Html text that is long.</p><p id="data">Data text that is long.</p>
            <script>
            new MutationObserver(() => {
              for (const el of document.querySelectorAll("p[id]")) {
                if (!el.textContent.endsWith("…")) continue
                if (el.id === "after") el.append(" (note)")
                else if (el.id === "instead") el.textContent = "Instead (note)"
                else if (el.id === "within") el.firstChild.data = "Within (note)"
                else if (el.id === "html") el.innerHTML += "<small> (note)</small>"
                else el.firstChild.data += " (note)"
              }
            }).observe(document.body, { childList: true, characterData: true, subtree: true })
            </script>
            """)
        launch(fakeDelay: 20)
        open(page, showing: "Plain text.")
        button.tap()
        waitForButton("完了", timeout: 30)
        // Between a translation and the reaction to it, the button can show "完了" for a moment.
        Thread.sleep(forTimeInterval: 2)
        let originals = [
            "Plaintext.", "Aftertextthatislong.(note)", "Instead(note)", "Within(note)", "Htmltextthatislong.(note)",
            "Datatextthatislong.(note)",
        ]
        let translated = originals.map { "［訳］\($0)" }.joined()
        XCTAssertEqual(try text(), translated)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(try text(), translated)
        XCTAssertEqual(button.value as? String, "完了")
        button.tap()
        waitForButton("オフ", timeout: 5)
        XCTAssertEqual(try text(), originals.joined())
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

    func testTranslatesAParagraphAgainAfterAFailure() throws {
        let page = try serve("<p>First text.</p><p>Bad text.</p><p>Last text.</p>")
        launch(fakeDelay: 0, "-fakeFail", "Bad", "-fakeFailTimes", "1")
        open(page, showing: "First text.")
        button.tap()
        waitForButton("完了", timeout: 10)
        XCTAssertEqual(try text(), "［訳］Firsttext.［訳］Badtext.［訳］Lasttext.")
        XCTAssertEqual(marks.count, 0)
    }

    func testMarksAParagraphThatKeepsFailing() throws {
        // A page that allows no styles but those its scripts set, and has its own style for what follows a paragraph.
        let page = try serve("""
            <meta http-equiv="Content-Security-Policy" content="style-src 'none'">
            <button onclick="document.getElementById('bad').textContent = 'New text.'">Edit</button>
            <p>First text.</p><p id="bad">Bad <a href="#b">text</a>.</p><p>Loose <a href="#l">text</a>.</p><p>Last text.</p><pre></pre>
            <script>
            const sheet = new CSSStyleSheet()
            sheet.replaceSync("p::after { content: '' !important; display: none !important }")
            document.adoptedStyleSheets = [sheet]
            const state = () => [...document.querySelectorAll("p")].map((el) => el.outerHTML).join() + document.adoptedStyleSheets.length
            const first = state()
            setInterval(() => { document.querySelector("pre").textContent = `Log: ${state() === first ? "original" : "changed"}` }, 100)
            </script>
            """)
        // "Bad" loses its tags twice, so its preview is shown before it fails as text alone.
        launch(fakeDelay: 20, "-fakeFail", "Bad text", "-fakeMismatch", "text</a>")
        open(page, showing: "Log: original")
        button.tap()
        waitForButton("完了", timeout: 10)
        XCTAssertTrue(app.webViews.staticTexts["Log: changed"].waitForExistence(timeout: 5))
        XCTAssertEqual(marks.count, 1)
        let mark = marks.firstMatch.label.filter { !$0.isWhitespace }
        XCTAssertEqual(try text(), "［訳］Firsttext.Badtext.\(mark)［訳］Loosetext.［訳］Lasttext.Log:changed")
        // The link that is left is the one of the original text.
        XCTAssertEqual(try pageContent().links.count, 1)

        button.tap()
        waitForButton("オフ", timeout: 5)
        XCTAssertTrue(app.webViews.staticTexts["Log: original"].waitForExistence(timeout: 5))
        XCTAssertEqual(marks.count, 0)

        button.tap()
        waitForButton("完了", timeout: 10)
        XCTAssertEqual(marks.count, 1)
        app.webViews.buttons["Edit"].tap()
        XCTAssertTrue(app.webViews.staticTexts["［訳］New text."].waitForExistence(timeout: 5))
        XCTAssertEqual(marks.count, 0)
    }

    func testTranslatesOnlyNearTheViewWhileTheDeviceIsHot() throws {
        let page = try serve(tallPage)
        launch(fakeDelay: 0, "-thermal", "serious")
        open(page, showing: "Paragraph 10.")
        button.tap()
        waitForButton("見えている所だけ", timeout: 10)
        // 4 paragraphs are in view and 8 in the next 2 screens.
        XCTAssertTrue(app.webViews.staticTexts["［訳］Paragraph 21."].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(try text(), (10..<50).map { ($0 < 22 ? "［訳］" : "") + "Paragraph\($0)." }.joined())
        XCTAssertEqual(button.value as? String, "見えている所だけ")

        app.webViews.firstMatch.swipeUp()
        XCTAssertTrue(app.webViews.staticTexts["［訳］Paragraph 22."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Paragraph 49."].exists)
        XCTAssertEqual(button.value as? String, "見えている所だけ")
    }

    func testTranslatesOnlyNearTheViewInLowPowerMode() throws {
        let page = try serve(tallPage)
        launch(fakeDelay: 0, "-thermal", "nominal", "-lowPower", "YES")
        open(page, showing: "Paragraph 10.")
        button.tap()
        waitForButton("見えている所だけ", timeout: 10)
        XCTAssertTrue(app.webViews.staticTexts["［訳］Paragraph 21."].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.webViews.staticTexts["Paragraph 49."].exists)
    }

    func testTranslatesNothingWhileTheDeviceIsTooHot() throws {
        launch(fakeDelay: 0, "-thermal", "critical")
        let reason = app.staticTexts["本体が熱くなっているため、翻訳を止めています。"]
        XCTAssertFalse(reason.exists)
        let original = try pageContent()
        button.tap()
        waitForButton("停止中", timeout: 10)
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(try pageContent().text, original.text)
        XCTAssertLessThanOrEqual(reason.frame.maxY, app.webViews.firstMatch.frame.minY)

        button.tap()
        waitForButton("オフ", timeout: 10)
        XCTAssertFalse(reason.exists)
    }

    func testTranslatesTheWholeArticleAfterATimeInTheBackground() throws {
        launch(fakeDelay: 10)
        button.tap()
        waitForButton("翻訳中", timeout: 10)
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertEqual(button.value as? String, "翻訳中")
        waitForButton("完了", timeout: 120)
        let translated = try pageContent()
        XCTAssertEqual(try recording().filter { appears($0.translation, in: translated) }.count, 79)
        XCTAssertEqual(marks.count, 0)
    }

    func testPutsAPreviewedParagraphBackInTheBackgroundAndPreviewsItAgain() throws {
        // The page writes down each kind of text its paragraph gets.
        let page = try serve("""
            <p>Some text that takes a while.</p><pre>Log:</pre>
            <script>
            const p = document.querySelector("p"), log = document.querySelector("pre").firstChild
            new MutationObserver(() => {
              const text = p.textContent
              const now = text.endsWith("…") ? " preview" : text.startsWith("［訳］") ? " translation" : " original"
              if (!log.data.endsWith(now)) log.data += now
            }).observe(p, { childList: true, characterData: true, subtree: true })
            </script>
            """)
        launch(fakeDelay: 200)
        open(page, showing: "Log:")
        button.tap()
        XCTAssertTrue(app.webViews.staticTexts["Log: preview"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        waitForButton("完了", timeout: 30)
        XCTAssertTrue(app.webViews.staticTexts["Log: preview original preview translation"].waitForExistence(timeout: 5))
    }

    // 40 paragraphs, 4 in a screen (the gaps keep the next ones off its edges). dvh: vh counts what is under the status bar.
    private let tallPage = """
        <meta name="viewport" content="width=device-width"><style>body { margin: 0 } p { height: 24dvh; margin: 0 0 2dvh }</style>
        \((10..<50).map { "<p>Paragraph \($0).</p>" }.joined())
        """

    // The marks of the paragraphs that failed.
    private var marks: XCUIElementQuery {
        app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS '翻訳できませんでした'"))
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

    private func launch(fakeDelay: Int, _ arguments: String...) {
        app.launchArguments = ["-checkArticle", "YES", "-engine", "fake", "-fakeDelay", "\(fakeDelay)"] + arguments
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
        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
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
