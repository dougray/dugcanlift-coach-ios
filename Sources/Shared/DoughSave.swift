import Foundation
import SwiftData
import LiftCore

/// Dough's "Save as recipe": an ordinary recipe in every way, so the plan,
/// the shopping list and the editor's costing all work on it.
///
/// The title, lines and steps are the kit's (`DoughFormula`), and every line
/// goes through `IngredientParser.parse` exactly as the recipe editor's Done
/// does, so a saved dough reads back the table's grams. The lines are grams
/// with a `.` decimal and no grouping in every locale -- the parser's own
/// shape, never the locale-aware field formatter's.
///
/// Servings are the pieces, `totalWeightGrams` is `T`, and the macros stay nil:
/// flour gets no assumed brand, so the recipe says "Macros not set" until the
/// coach costs it in the editor that opens next.
enum DoughSave {

    @discardableResult
    static func recipe(from input: DoughInput, unit: DoughUnit, context: ModelContext) -> Recipe {
        let recipe = Recipe(name: DoughFormula.recipeTitle(input, unit: unit),
                            servings: Double(input.pieces),
                            steps: DoughFormula.steps(input))
        // Zero is "not weighed" (`BackupCodec.weighed`), never a dish that
        // weighs nothing; the screen never lets T reach it.
        recipe.totalWeightGrams = input.totalGrams > 0 ? input.totalGrams : nil
        context.insert(recipe)
        for (index, line) in DoughFormula.recipeLines(input).enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        try? context.save()
        return recipe
    }
}
