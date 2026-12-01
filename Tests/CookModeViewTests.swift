import XCTest
import SwiftUI
import LiftCore
@testable import Coach

/// Cook mode on Coach iPhone (ReciMe plan 2, Task 6): the screen hold and the
/// approved words. Paging, the step label and the scaled lines are the kit's
/// `CookMode`, tested there.
final class CookModeViewTests: XCTestCase {

    func testTheScreenIsHeldOnlyWhileOpenAndInTheForeground() {
        XCTAssertTrue(CookModeView.holdsScreen(open: true, phase: .active))
        XCTAssertFalse(CookModeView.holdsScreen(open: true, phase: .inactive))
        XCTAssertFalse(CookModeView.holdsScreen(open: true, phase: .background))
        XCTAssertFalse(CookModeView.holdsScreen(open: false, phase: .active))
    }

    func testTheWordsAreTheApprovedOnes() {
        XCTAssertEqual(CookModeView.cookTitle, "Cook")
        XCTAssertEqual(CookModeView.backTitle, "Back")
        XCTAssertEqual(CookModeView.nextTitle, "Next")
        XCTAssertEqual(CookModeView.ingredientsTitle, "Ingredients")
        XCTAssertEqual(CookModeView.editTitle, "Edit")
        XCTAssertEqual(CookMode.noSteps, "This recipe has no steps yet.")
        XCTAssertEqual(CookMode(steps: ["a", " ", "b", "c"], recipeServings: 4).stepLabel, "Step 1 of 3")
    }

    func testARecipeWithoutServingsScalesAsOne() {
        let recipe = Recipe(name: "Rice", servings: 0)
        let rice = IngredientParser.parse("2 cups rice", sortOrder: 0)
        var mode = CookMode(steps: recipe.steps, recipeServings: recipe.servings)
        XCTAssertEqual(mode.servings, 1)
        mode.stepServings(by: 1)
        // `Recipe` stores a blank count as 0.0001, and kit a13cca0's CookMode
        // reads that as a real count (40000 cups). Reported to the kit; this
        // expectation stands, and the marker goes when the pin moves past it.
        XCTExpectFailure("CookMode reads Recipe's 0.0001 servings sentinel as a count", strict: false)
        XCTAssertEqual(mode.ingredientLines([rice]), ["4 cups rice"])
        mode.stepServings(by: -5)
        XCTAssertEqual(mode.servings, 1, "the stepper's floor is one serving")
    }
}
