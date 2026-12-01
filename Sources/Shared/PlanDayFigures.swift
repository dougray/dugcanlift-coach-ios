import Foundation
import LiftCore

/// What Cook → Plan reads into each day's totals (LIFT superproject,
/// `docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`). The lines
/// themselves are the kit's `PlanDayTotals.lines`, checked against the shared
/// `plan-day-totals-cases.json`; this is only where Coach's figures come from,
/// held as a value with no view in it for the reason `MacroFields` is one: it
/// decides a number a coach reads about a client's day.
///
/// - **A meal's figures** are its recipe's **current** `nutritionPerServing`
///   times the meal's servings, the numbers `PlanLinkEncoder` sends as `u` and
///   `q`, so the day reads what the client's LIFT will show. Never the booking's
///   own snapshot. A meal whose recipe is gone has no nutrition, and the kit
///   leaves it out and says "from N of M meals" rather than counting it zero.
/// - **The goal** is the selected plan client's own `Client.goal`, the one they
///   sent in their link. Measured against, never graded: no colour, no score.
///
/// Nothing here is stored and nothing reaches the plan link.
enum PlanDayFigures {

    /// One meal's figures, unrounded, or nil when its recipe is gone or has no
    /// nutrition. The kit's `hasNutrition` decides the all-zero shape.
    static func figures(of meal: PlannedMeal, recipes: [UUID: Recipe]) -> PlanDayTotals.Figures? {
        guard let facts = recipes[meal.recipeID]?.nutritionPerServing else { return nil }
        return PlanDayTotals.Figures(facts, scale: meal.servings)
    }

    /// The day's meals among `meals` (one client's week), in slot order, as
    /// the kit's input.
    static func meals(on day: String, in meals: [PlannedMeal],
                      recipes: [UUID: Recipe]) -> [PlanDayTotals.Figures?] {
        meals.filter { $0.dayKey == day }
            .sorted { slotOrder($0.mealType) < slotOrder($1.mealType) }
            .map { figures(of: $0, recipes: recipes) }
    }

    /// The client's own goal, or nil when they sent none. A goal whose
    /// calories are 0 is no goal; the kit holds that rule.
    static func goal(of client: Client?) -> PlanDayTotals.Figures? {
        guard let goal = client?.goal else { return nil }
        return PlanDayTotals.Figures(calories: Double(goal.calories), proteinG: Double(goal.proteinG),
                                     carbsG: Double(goal.carbsG), fatG: Double(goal.fatG))
    }

    /// The selected plan client's goal, looked up by id.
    static func goal(clientID: String, in clients: [Client]) -> PlanDayTotals.Figures? {
        goal(of: clients.first { $0.id == clientID })
    }

    /// Zero or two lines for the day.
    static func lines(on day: String, in meals: [PlannedMeal], recipes: [UUID: Recipe],
                      goal: PlanDayTotals.Figures?) -> [String] {
        PlanDayTotals.lines(meals: self.meals(on: day, in: meals, recipes: recipes), goal: goal)
    }

    /// Recipes by id, built once per render.
    static func byID(_ recipes: [Recipe]) -> [UUID: Recipe] {
        Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func slotOrder(_ type: MealType) -> Int {
        MealType.allCases.firstIndex(of: type) ?? 0
    }
}
