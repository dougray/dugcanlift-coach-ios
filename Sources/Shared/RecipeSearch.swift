import Foundation
import LiftCore

/// The search field over Cook's recipe list: a case-insensitive substring of
/// the title or of any ingredient as written. No ranking and no fuzzy match --
/// a coach's library is small, and their own words are what they search for.
/// Coach web's `recipeMatches` holds the same rule.
///
/// Nothing is stored: the field is a filter for the moment, and leaving the
/// Recipes section clears it.
enum RecipeSearch {

    static func matches(_ recipe: Recipe, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if recipe.name.range(of: needle, options: .caseInsensitive) != nil { return true }
        return (recipe.ingredients ?? []).contains {
            $0.rawText.range(of: needle, options: .caseInsensitive) != nil
        }
    }

    static func filter(_ recipes: [Recipe], query: String) -> [Recipe] {
        recipes.filter { matches($0, query: query) }
    }
}
