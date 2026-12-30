import XCTest

// Performs the steps in DRIVE_STEPS (one per line) on the app that is already running; drive.sh lists them.
final class Drive: XCTestCase {
    @MainActor func testSteps() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "io.github.minorunakamura.bt")
        XCTAssertEqual(app.state, .runningForeground, "launch the app first")
        let button = app.buttons["翻訳"]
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
            case "sleep":
                Thread.sleep(forTimeInterval: TimeInterval(argument)!)
            case "page":
                var lines: [String] = []
                func walk(_ element: any XCUIElementSnapshot, inLink: Bool) {
                    if element.elementType == .link { lines.append("link \(element.label)") }
                    if element.elementType == .staticText, !inLink { lines.append("text \(element.label)") }
                    for child in element.children { walk(child, inLink: inLink || element.elementType == .link) }
                }
                walk(try app.webViews.firstMatch.snapshot(), inLink: false)
                try lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            default:
                XCTFail("unknown step: \(step)")
            }
        }
    }
}
