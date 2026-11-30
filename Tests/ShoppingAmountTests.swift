import XCTest
import LiftCore
@testable import Coach

/// Coach's shopping amounts are the kit's `ShoppingAmountFormat`, the one
/// formatter the other builds and the list's Share/Print text use. They moved
/// from `CookFormat.amountsLabel`, whose `%g` printed six significant figures.
final class ShoppingAmountTests: XCTestCase {

    private func line(_ ingredient: String, recipeServings: Double, planned: Double) throws -> ShoppingListLine {
        let dish = Recipe(name: "Dish", servings: recipeServings)
        IngredientParser.parse(ingredient, sortOrder: 0).recipe = dish
        let meal = PlannedMeal(recipe: dish, mealType: .dinner,
                               plannedFor: try XCTUnwrap(DayKey.date(from: "2026-11-30")),
                               servings: planned)
        return try XCTUnwrap(ShoppingList.build(from: [meal], recipes: [dish.id: dish]).first)
    }

    /// One serving of a three-serving recipe with 1250 g of chicken.
    func testAThirdOfAWeightReadsToTwoDecimals() throws {
        let chicken = try line("1250 g chicken thigh", recipeServings: 3, planned: 1)
        XCTAssertEqual(ShoppingView.amountsText(chicken.amounts), "416.67 g")
        XCTAssertEqual(CookFormat.amountsLabel(chicken.amounts), "416.667 g",
                       "the old %g label, which the list no longer shows")
    }

    func testCountsStayBareAndWholeNumbersDropTheirDecimals() throws {
        let eggs = try line("5 eggs", recipeServings: 3, planned: 1)
        XCTAssertEqual(ShoppingView.amountsText(eggs.amounts), "1.67", "a count, with no unit word")
        let oats = try line("80 g rolled oats", recipeServings: 2, planned: 4)
        XCTAssertEqual(ShoppingView.amountsText(oats.amounts), "160 g")
    }

    func testHalfUpOnTheShortestDecimal() {
        XCTAssertEqual(ShoppingView.amountsText(["g": 1.005]), "1.01 g")
        XCTAssertEqual(ShoppingView.amountsText(["g": 2.5, "ml": 100]), "2.5 g + 100 ml")
    }
}
