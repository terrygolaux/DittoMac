import XCTest

/// Drives the history panel in UI-test mode: a temporary history seeded with
/// UITestConfiguration.samples, no global shortcut, no real pasteboard or ⌘V.
final class HistoryPanelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestShowPanel", "-ApplePersistenceIgnoreState", "YES"]
        // Relaunching inside a test leaves the app inactive: set per-test defaults before launch.
        if name.contains("testConfiguredSeparatorIsUsed") {
            app.launchArguments += ["-pasteSeparator", "comma"]
        }
        if name.contains("testRepeatedShortcutMovesDown") {
            app.launchArguments += ["-pasteOnModifierRelease", "NO"]
        }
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

    func testAppFilter() {
        app.typeText("@safari")
        waitForRowCount(1)
        searchField.typeKey("a", modifierFlags: .command)
        app.typeText("@term")
        waitForRowCount(2)
        searchField.typeKey("a", modifierFlags: .command)
        app.typeText("!@terminal git")
        waitForRowCount(0)
    }

    func testReturnPastesSelection() {
        app.typeText("reunion")
        waitForRowCount(1)
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    /// ⇧↩ pastes the other way than the preference, which keeps the formatting by default.
    func testShiftReturnPastesPlainText() {
        app.typeText("reunion")
        waitForRowCount(1)
        app.typeKey(.return, modifierFlags: .shift)
        waitForFooter("Collé en texte brut : Réunion de lundi à 10 h")
    }

    func testArrowSelectsNextEntry() {
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        // Newest first: the second row is the fourth sample.
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    /// As in Ditto: pressing the shortcut again (⌃⌥V by default) moves down, ⇧ moves back up.
    func testRepeatedShortcutMovesDown() {
        app.typeKey("v", modifierFlags: [.control, .option])
        app.typeKey("v", modifierFlags: [.control, .option])
        app.typeKey("v", modifierFlags: [.control, .option, .shift])
        app.typeKey(.return, modifierFlags: [])
        // Newest first: the second row is the fourth sample.
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    /// typeKey releases the modifiers after the key: moving down with the shortcut, then releasing, pastes.
    func testReleasingShortcutModifiersPastes() {
        app.typeKey("v", modifierFlags: [.control, .option])
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    /// Holding the modifiers: two presses move down twice, releasing pastes the third row.
    func testHoldingModifiersThenReleasingPastes() {
        XCUIElement.perform(withKeyModifiers: [.control, .option]) {
            app.typeKey("v", modifierFlags: [.control, .option])
            app.typeKey("v", modifierFlags: [.control, .option])
            waitForFooter("Relâcher le raccourci pour coller · Échap annuler")
        }
        waitForFooter("Collé : git commit --amend --no-edit")
    }

    /// Escape, modifiers still held, cancels the paste on release and keeps the panel open.
    func testEscapeCancelsPasteOnRelease() {
        XCUIElement.perform(withKeyModifiers: [.control, .option]) {
            app.typeKey("v", modifierFlags: [.control, .option])
            app.typeKey(.escape, modifierFlags: [.control, .option])
        }
        waitForFooter("↩ coller · ⇥ sélection multiple · ⌘P épingler · ⌘⌫ supprimer")
        XCTAssertTrue(searchField.exists)
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : Réunion de lundi à 10 h")
    }

    /// Releasing the modifiers without having navigated with the shortcut pastes nothing.
    func testReleasingModifiersAloneDoesNotPaste() {
        app.typeKey(.downArrow, modifierFlags: .command)
        waitForFooter("↩ coller · ⇥ sélection multiple · ⌘P épingler · ⌘⌫ supprimer")
        XCTAssertTrue(searchField.exists)
    }

    func testDraggingEdgesAndCornerResizesPanel() {
        let panel = app.dialogs.firstMatch
        XCTAssertTrue(panel.exists)
        /// `inset` goes from the frame's limit to a point inside the grip.
        func drag(from start: CGVector, inset: CGVector, by offset: CGVector) {
            let grip = panel.coordinate(withNormalizedOffset: start).withOffset(inset)
            grip.click(forDuration: 0.1, thenDragTo: grip.withOffset(offset))
        }

        // Shrinking always fits, wherever the panel opened.
        let initial = panel.frame
        drag(from: CGVector(dx: 1, dy: 0.5), inset: CGVector(dx: -3, dy: 0), by: CGVector(dx: -40, dy: 0))
        XCTAssertEqual(panel.frame.width, initial.width - 40, accuracy: 3)
        XCTAssertEqual(panel.frame.height, initial.height, accuracy: 1)
        XCTAssertEqual(panel.frame.minX, initial.minX, accuracy: 1)

        drag(from: CGVector(dx: 0, dy: 1), inset: CGVector(dx: 8, dy: -8), by: CGVector(dx: 30, dy: -80))
        XCTAssertEqual(panel.frame.width, initial.width - 70, accuracy: 5)
        XCTAssertEqual(panel.frame.height, initial.height - 80, accuracy: 3)
        XCTAssertEqual(panel.frame.minY, initial.minY, accuracy: 1)

        let right = panel.frame.maxX
        drag(from: CGVector(dx: 0, dy: 0.5), inset: CGVector(dx: 3, dy: 0), by: CGVector(dx: 200, dy: 0))
        XCTAssertEqual(panel.frame.width, 320, accuracy: 2, "Largeur minimale")
        XCTAssertEqual(panel.frame.maxX, right, accuracy: 2, "Le bord opposé ne bouge pas")

        let screenshot = XCTAttachment(screenshot: panel.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // Still usable after a resize.
        app.typeText("wifi")
        waitForRowCount(1)
    }

    func testCommandPlusMinusAndZeroChangeTextSize() {
        func waitForRowHeight(_ condition: String, _ height: CGFloat, line: UInt = #line) {
            let row = rows.firstMatch
            let predicate = NSPredicate { _, _ in
                switch condition {
                case ">": row.frame.height > height + 3
                case "<": row.frame.height < height - 3
                default: abs(row.frame.height - height) <= 1
                }
            }
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed,
                           "Hauteur attendue \(condition) \(height), trouvée \(row.frame.height)", line: line)
        }

        waitForRowCount(5)
        let standard = rows.firstMatch.frame.height
        for _ in 0..<6 { app.typeKey("+", modifierFlags: .command) }
        waitForRowHeight(">", standard)
        let screenshot = XCTAttachment(screenshot: app.dialogs.firstMatch.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.typeKey("0", modifierFlags: .command)
        waitForRowHeight("=", standard)
        for _ in 0..<3 { app.typeKey("-", modifierFlags: .command) }
        waitForRowHeight("<", standard)
        XCTAssertEqual(searchField.value as? String, "", "Les raccourcis ne doivent rien taper")
    }

    func testEscapeClosesPanel() {
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 2))
    }

    // MARK: Multi-selection

    /// Tab marks and moves on, as in fzf; Return pastes the marks joined, in marking order.
    func testTabMarksEntriesAndReturnPastesThemTogether() {
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        waitForFooter("2 sélectionnés · ↩ coller ensemble · Échap désélectionner")
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : https://example.com/documentation ⏎ Réunion de lundi à 10 h")
    }

    /// Marks survive a new search and keep their order.
    func testMarksSurviveSearch() {
        app.typeText("gcm")
        waitForRowCount(1)
        app.typeKey(.tab, modifierFlags: [])
        searchField.typeKey("a", modifierFlags: .command)
        app.typeText("^export")
        waitForRowCount(1)
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : git commit --amend --no-edit ⏎ export PATH=/usr/local/bin:$PATH")
    }

    func testShiftArrowExtendsSelection() {
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.typeKey(.downArrow, modifierFlags: .shift)
        waitForFooter("3 sélectionnés · ↩ coller ensemble · Échap désélectionner")
    }

    /// The first Escape drops the marks, the second one closes the panel.
    func testEscapeClearsSelectionBeforeClosing() {
        app.typeKey(.tab, modifierFlags: [])
        waitForFooter("1 sélectionné · ↩ coller ensemble · Échap désélectionner")
        app.typeKey(.escape, modifierFlags: [])
        waitForFooter("↩ coller · ⇥ sélection multiple · ⌘P épingler · ⌘⌫ supprimer")
        XCTAssertTrue(searchField.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 2))
    }

    func testCommandDeleteRemovesMarkedEntries() {
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: .command)
        waitForRowCount(3)
    }

    /// The separator preference is read from the defaults; the argument domain sets it here.
    func testConfiguredSeparatorIsUsed() {
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        waitForFooter("Collé : https://example.com/documentation, Réunion de lundi à 10 h")
    }
}
