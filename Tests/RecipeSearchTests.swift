import XCTest
import LiftCore
@testable import Coach

final class RecipeSearchTests: XCTestCase {

    private func recipe(_ name: String, _ lines: [String]) -> Recipe {
        let recipe = Recipe(name: name, servings: 2)
        for (i, line) in lines.enumerated() {
            IngredientParser.parse(line, sortOrder: i).recipe = recipe
        }
        return recipe
    }

    private lazy var chilli = recipe("Beef Chilli", ["500 g lean beef mince", "1 can kidney beans"])
    private lazy var oats = recipe("Overnight Oats", ["80 g rolled oats", "200 g Greek yogurt"])

    func testSearchMatchesTitleAndIngredient() {
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "chilli").map(\.name), ["Beef Chilli"])
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "yogurt").map(\.name), ["Overnight Oats"],
                       "an ingredient as written counts")
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "g ").count, 2, "a substring, not a word")
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "salmon"), [])
    }

    func testSearchIsCaseInsensitive() {
        XCTAssertTrue(RecipeSearch.matches(chilli, query: "BEEF"))
        XCTAssertTrue(RecipeSearch.matches(oats, query: "greek YOGURT"))
        XCTAssertTrue(RecipeSearch.matches(oats, query: "  oats  "), "surrounding space is ignored")
    }

    func testEmptyQueryMatchesAll() {
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "").count, 2)
        XCTAssertEqual(RecipeSearch.filter([chilli, oats], query: "   ").count, 2)
    }
}
