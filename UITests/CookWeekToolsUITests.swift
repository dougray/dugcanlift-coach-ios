import XCTest

/// Cook week tools on a simulator (LIFT superproject,
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`).
/// The app opens on `UITestSample`'s in-memory store, so nothing here touches a
/// coach's data. Run with `make uitest`; `SHOTS=<dir>` also writes each
/// screenshot there as a PNG.
final class CookWeekToolsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-coachUITestSample"]
        // iPad in landscape: wide enough for the week's seven day columns.
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()
    }

    // MARK: - Helpers

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty {
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("\(device)-\(name).png"))
        }
    }

    private func dayKey(_ offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now))!
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Scrolls until `element` can be tapped, toward wherever it is, by
    /// dragging inside the scroll view that holds it: on an iPad the review is
    /// a form sheet over the page, so a swipe on the whole app moves neither,
    /// and the suggestion it wants can be above the sheet's top.
    @discardableResult
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "missing: \(element)", file: file, line: line)
        let holders = app.scrollViews.containing(NSPredicate(format: "label == %@", element.label))
        // The outermost: a chip row is a scroll view too, and sideways.
        let scroller: XCUIElement = holders.count > 0 ? holders.firstMatch : app
        var tries = 0
        while !element.isHittable && tries < 12 {
            let up = element.frame.midY < scroller.frame.midY
            let from = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.7))
            let to = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.3))
            from.press(forDuration: 0.05, thenDragTo: to)
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "not hittable: \(element)", file: file, line: line)
        return element
    }

    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    /// Waits for `element` before tapping it: nothing here taps what it has
    /// not first seen exist.
    private func tapWhenReady(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "missing: \(element)", file: file, line: line)
        element.tap()
    }

    /// Cook, Train and the other sections. On a phone they are the top tab
    /// row's buttons; at regular width they are rows of the sidebar
    /// (`RootView.regularShell`), a cell whose label is static text, so
    /// `app.buttons["Cook"]` never exists on an iPad.
    private func section(_ name: String) -> XCUIElement {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return app.collectionViews["Sidebar"].staticTexts[name].firstMatch
        }
        return button(name)
    }

    private func openCook(_ section: String) {
        tapWhenReady(self.section("Cook"))
        tapWhenReady(button(section))
    }

    private func pickClient(_ name: String) {
        let picker = app.buttons["planClientPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        button(name).tap()
    }

    private func dismissSheet() {
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        if cancel.waitForExistence(timeout: 3) { cancel.tap() }
    }

    // MARK: - Move, with no drag (spec "Behavior to pin" 7)

    func testMoveWithoutDragging() throws {
        let tomorrow = dayKey(1)
        openCook("Plan")
        pickClient("Jordan Reyes")
        XCTAssertFalse(button("Add breakfast on \(tomorrow)").exists, "the sample plans tomorrow's breakfast")
        XCTAssertTrue(button("Add lunch on \(tomorrow)").exists)
        shot("1-plan")

        reveal(button("Move Overnight oats")).tap()
        XCTAssertTrue(app.navigationBars["Move Overnight oats"].waitForExistence(timeout: 5))
        let move = app.navigationBars.buttons["Move"].firstMatch
        XCTAssertFalse(move.isEnabled, "Move is disabled until the day or meal changes")
        let meal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Meal'")).firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        meal.tap()
        button("Lunch").tap()
        shot("2-move-sheet")
        XCTAssertTrue(move.isEnabled)
        move.tap()

        XCTAssertTrue(button("Add breakfast on \(tomorrow)").waitForExistence(timeout: 5),
                      "breakfast is empty once the oats have moved")
        XCTAssertFalse(button("Add lunch on \(tomorrow)").exists, "lunch now holds the oats")
        XCTAssertTrue(button("Move Overnight oats").exists, "the same meal, still movable")
        shot("3-after-move")
    }

    // MARK: - Fill this week

    func testFillThisWeek() throws {
        openCook("Plan")
        pickClient("Sam Ortiz")
        XCTAssertTrue(app.staticTexts["Sam Ortiz hasn't sent a goal, so there is nothing to aim at."]
            .waitForExistence(timeout: 5))
        XCTAssertFalse(button("Fill this week").isEnabled)
        shot("4-fill-no-goal")

        pickClient("Jordan Reyes")
        let fill = button("Fill this week")
        XCTAssertTrue(fill.waitForExistence(timeout: 5))
        XCTAssertTrue(fill.isEnabled)
        fill.tap()
        XCTAssertTrue(button("Suggest").waitForExistence(timeout: 5))
        shot("5-fill-settings")
        button("Suggest").tap()

        let add = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'to the plan'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        shot("6-fill-review")
        app.swipeUp(velocity: .slow)
        shot("7-fill-review-more")
        // Remove one suggestion: the add button counts what is left.
        let before = add.label
        reveal(app.buttons.matching(NSPredicate(format: "label ENDSWITH 'from the suggestions'")).firstMatch).tap()
        XCTAssertNotEqual(add.label, before)
        reveal(add).tap()

        XCTAssertTrue(fill.waitForExistence(timeout: 5))
        shot("8-plan-after-fill")
    }

    // MARK: - Add all to the list, Duplicate

    func testAddAllAndDuplicateRecipe() throws {
        openCook("Recipes")
        reveal(button("Thanksgiving")).tap()
        let addAll = button("Add all to the list")
        reveal(addAll)
        shot("9-tag-add-all")
        addAll.tap()
        XCTAssertTrue(app.staticTexts["Thanksgiving · 3 recipes"].waitForExistence(timeout: 5))
        shot("10-add-all-sheet")
        dismissSheet()

        button("All").tap()
        reveal(button("Duplicate Turkey chili")).tap()
        let name = app.textFields.matching(NSPredicate(format: "value == 'Turkey chili copy'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the copy's editor opens on its name")
        shot("11-recipe-duplicate-editor")
    }

    func testDuplicateWorkout() throws {
        tapWhenReady(section("Train"))
        reveal(button("Duplicate Push A")).tap()
        let name = app.textFields.matching(NSPredicate(format: "value == 'Push A copy'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Superset A'")).firstMatch.exists)
        shot("12-workout-duplicate-editor")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'L drop'")).firstMatch
            .waitForExistence(timeout: 5))
        shot("13-workout-duplicate-editor-sets")
    }

    // MARK: - Drag (iPad, seven day columns)

    func testDragAMealToAnotherDay() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the drag is checked on iPad") }
        let tomorrow = dayKey(1), later = dayKey(3)
        openCook("Plan")
        pickClient("Jordan Reyes")
        let oats = app.staticTexts["Overnight oats"].firstMatch
        let target = button("Add dinner on \(later)")
        XCTAssertTrue(oats.waitForExistence(timeout: 5))
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        shot("1-plan")
        oats.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 3.0)
        XCTAssertTrue(button("Add breakfast on \(tomorrow)").waitForExistence(timeout: 5))
        XCTAssertFalse(button("Add dinner on \(later)").exists)
        shot("2-after-drag")
    }
}
