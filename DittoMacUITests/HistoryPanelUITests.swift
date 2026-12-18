import XCTest

/// Drives the history panel in UI-test mode: a temporary history seeded with
/// UITestConfiguration.sampleTexts, no global shortcut, no real pasteboard or ⌘V.
final class HistoryPanelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestShowPanel", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "Le panneau ne s’est pas ouvert")
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    private var searchField: XCUIElement { app.textFields["searchField"] }
    private var rows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "clipRow") }
    private var footer: XCUIElement { app.staticTexts["footerNotice"] }

    private func waitForRowCount(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "count == %d", count)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: rows)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed,
                       "Attendu \(count) éléments, trouvé \(rows.count)", file: file, line: line)
    }

    /// SwiftUI exposes a Text's string as its value or its label depending on the context.
    private func waitForFooter(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "value == %@ OR label == %@", text, text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: footer)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed,
                       "Pied attendu « \(text) », trouvé « \(footer.value ?? footer.label) »", file: file, line: line)
    }

    func testPanelListsSeededHistory() {
        waitForRowCount(5)
    }

    /// The bug this target was created for: typing right after the panel opens,
    /// without clicking, must reach the search field.
    func testTypingRightAfterOpeningSearches() {
        app.typeText("wifi")
        XCTAssertEqual(searchField.value as? String, "wifi")
        waitForRowCount(1)
    }

    func testFuzzySearchAndFzfSyntax() {
        app.typeText("gcm")
        waitForRowCount(1)
        searchField.typeKey("a", modifierFlags: .command)
        app.typeText("^export")
        waitForRowCount(1)
        searchField.typeKey("a", modifierFlags: .command)
        app.typeText("!e")
        // Every sample contains an "e" (accents ignored), so excluding it leaves nothing.
        waitForRowCount(0)
    }

    func testReturnPastesSelection() {
        app.typeText("reunion")
        waitForRowCount(1)
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    func testArrowSelectsNextEntry() {
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        // Newest first: the second row is the fourth sample.
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    func testEscapeClosesPanel() {
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 2))
    }
}
