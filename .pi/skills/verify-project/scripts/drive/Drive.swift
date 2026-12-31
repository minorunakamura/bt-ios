import XCTest

// Performs the steps in DRIVE_STEPS (one per line) on the app that is already running; drive.sh lists them.
final class Drive: XCTestCase {
    @MainActor func testSteps() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "io.github.minorunakamura.bt")
        XCTAssertEqual(app.state, .runningForeground, "launch the app first")
        let button = app.buttons["翻訳"]
        func printTime(_ step: String) {
            print("DRIVE \(step) \(Date.now.ISO8601Format(.iso8601(timeZone: .current, includingFractionalSeconds: true)))")
        }
        for step in try XCTUnwrap(ProcessInfo.processInfo.environment["DRIVE_STEPS"]).split(separator: "\n") {
            let parts = step.split(separator: " ", maxSplits: 1).map(String.init)
            let argument = parts.count > 1 ? parts[1] : ""
            switch parts[0] {
            case "translate":
                button.tap()
            case "state":
                print("DRIVE state \(button.value as? String ?? "") \(button.isEnabled ? "enabled" : "disabled")")
            case "wait":
                let words = argument.split(separator: " ")
                let reached = expectation(for: NSPredicate(format: "value == %@", String(words[0])), evaluatedWith: button)
                wait(for: [reached], timeout: TimeInterval(words[1])!)
            case "open":
                app.textFields["アドレス"].tap()
                app.textFields["アドレス"].typeText(argument + "\n")
            case "address":
                print("DRIVE address \(app.textFields["アドレス"].value as? String ?? "")")
            case "scroll":
                app.webViews.firstMatch.swipeUp()
            case "tap":
                app.webViews.buttons[argument].tap()
            case "press":
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", argument)).firstMatch.tap()
            case "home":
                XCUIDevice.shared.press(.home)
                printTime("home")
            case "return":
                printTime("return")
                app.activate()
            case "quit":
                let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999)).press(
                    forDuration: 0.1, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 1)
                let card = home.otherElements.matching(
                    NSPredicate(format: "identifier BEGINSWITH 'card:io.github.minorunakamura.bt:'")).firstMatch
                XCTAssertTrue(card.waitForExistence(timeout: 5))
                Thread.sleep(forTimeInterval: 1)
                // Its left part: the right one can be off the screen.
                card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)).press(
                    forDuration: 0.05, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: -0.3)),
                    withVelocity: .fast, thenHoldForDuration: 0)
                XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
                printTime("quit")
            case "sleep":
                Thread.sleep(forTimeInterval: TimeInterval(argument)!)
            case "page", "view":
                if parts[0] == "view" { printTime("view") }
                let web = try app.webViews.firstMatch.snapshot()
                var lines: [String] = []
                func walk(_ element: any XCUIElementSnapshot, inLink: Bool) {
                    let shown = parts[0] == "page" || element.frame.intersects(web.frame)
                    if shown, element.elementType == .link { lines.append("link \(element.label)") }
                    if shown, element.elementType == .staticText, !inLink { lines.append("text \(element.label)") }
                    for child in element.children { walk(child, inLink: inLink || element.elementType == .link) }
                }
                walk(web, inLink: false)
                try lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "screen":
                var lines: [String] = []
                func walk(_ element: any XCUIElementSnapshot) {
                    switch element.elementType {
                    case .webView: return
                    case .staticText: lines.append("text \(element.label)")
                    case .link: return lines.append("link \(element.label)")
                    case .progressIndicator: return lines.append("progress \(element.label) \(element.value ?? "")")
                    case .button:
                        let selected = element.isSelected ? " selected" : ""
                        return lines.append("button \(element.label)\(selected) \(element.isEnabled ? "enabled" : "disabled")")
                    default: break
                    }
                    element.children.forEach(walk)
                }
                walk(try app.snapshot())
                try lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "top":
                let text = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", argument)).firstMatch
                print("DRIVE top \(argument) \(text.frame.minY)")
            case "screenshot":
                try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: argument))
            default:
                XCTFail("unknown step: \(step)")
            }
        }
    }
}
