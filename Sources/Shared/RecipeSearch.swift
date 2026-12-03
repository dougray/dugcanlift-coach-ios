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

    /// The recipes the list shows: the search text AND the tag chip (nil is
    /// All). "Add all to the list" adds exactly these, so it can never reach a
    /// recipe the coach could not see.
    static func shown(_ recipes: [Recipe], query: String, chip: String?,
                      tags: [UUID: [String]]) -> [Recipe] {
        filter(recipes, query: query).filter { RecipeTags.matches(tags[$0.id] ?? [], chip: chip) }
    }
}
