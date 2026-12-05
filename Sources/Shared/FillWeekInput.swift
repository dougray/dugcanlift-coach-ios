import Foundation
import SwiftData
import LiftCore

/// "Fill this week" on Cook → Plan (LIFT superproject,
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 19). The search and its summary are the kit's `FillWeek`, checked
/// against the shared `fill-week-cases.json`; what Coach owns is the input it
/// hands the search and the review that books the picks.
///
/// - **The goal is the selected plan client's own `Client.goal`**, the one day
///   totals already read against. No goal, or 0 calories, and Fill is off and
///   says so with the client's name. Coach never invents a target.
/// - **A planned meal's figures are its recipe's current figures times
///   servings** (`PlanDayFigures`), the numbers day totals and the plan link
///   use. Only this client's meals in the shown week count.
/// - **It ranks recipes, never the client.** No string here says best,
///   optimal, perfect, balanced, matches or a percentage, and nothing is
///   colored: the only verdict on a day is the day-totals lines.
///
/// Nothing is booked until the review's "Add N meals to the plan", and nothing
/// is sent: "Send this week" is unchanged. A value type with no view in it,
/// for the reason `MacroFields` is one.
enum FillWeekInput {

    // MARK: - Words (the spec's, every build the same)

    static let title = String(localized: "Fill this week")
    static let mealsToFill = String(localized: "Meals to fill")
    static let recipesTitle = String(localized: "Recipes")
    static let rules = [
        String(localized: "Only empty meals are filled. A recipe is used at most once a day and twice a week."),
        String(localized: "A recipe tagged breakfast, lunch, dinner or snack is used only for that meal."),
    ]
    static let suggestTitle = String(localized: "Suggest")
    static let alreadyPlanned = String(localized: "Already planned:")
    static let changeTitle = String(localized: "Change")
    static let removeTitle = String(localized: "Remove")
    static let backTitle = String(localized: "Back")
    static let cancelTitle = String(localized: "Cancel")
    static let noMacrosLine = String(localized: "None of your recipes has macros yet.")

    /// "Picks from your recipes to come close to Jordan's goal each day.
    /// Nothing is planned until you add it."
    static func intro(clientName: String) -> String {
        String(localized: "Picks from your recipes to come close to \(clientName)'s goal each day. Nothing is planned until you add it.")
    }

    static func noGoalLine(clientName: String) -> String {
        String(localized: "\(clientName) hasn't sent a goal, so there is nothing to aim at.")
    }

    static func addTitle(_ count: Int) -> String {
        String(localized: "Add \(count) meals to the plan")
    }

    // MARK: - When it is offered

    enum Availability: Equatable {
        /// No plan client picked: the plan's own "Pick a client" state stands.
        case hidden
        /// Shown, disabled, with this line under it.
        case disabled(String)
        case enabled
    }

    static func availability(clientID: String, clients: [Client], recipes: [Recipe]) -> Availability {
        guard !clientID.isEmpty, let client = clients.first(where: { $0.id == clientID }) else { return .hidden }
        guard let goal = PlanDayFigures.goal(of: client), goal.calories.isFinite, goal.calories > 0 else {
            return .disabled(noGoalLine(clientName: client.name))
        }
        guard recipes.contains(where: { PlanDayTotals.hasNutrition(figures(of: $0)) }) else {
            return .disabled(noMacrosLine)
        }
        return .enabled
    }

    // MARK: - The meals to fill, remembered on the device

    /// A device preference, not per client and not in a backup: a list of
    /// meal words.
    static let slotsKey = "fillWeekSlots"
    static let defaultSlots: [MealType] = [.breakfast, .lunch, .dinner]

    static func slots(in defaults: UserDefaults) -> [MealType] {
        guard let words = defaults.array(forKey: slotsKey) as? [String] else { return defaultSlots }
        let chosen = Set(words.compactMap { MealType(rawValue: $0.lowercased()) })
        return MealType.allCases.filter(chosen.contains)
    }

    static func save(_ slots: [MealType], to defaults: UserDefaults) {
        let chosen = Set(slots)
        defaults.set(MealType.allCases.filter(chosen.contains).map(\.rawValue), forKey: slotsKey)
    }

    // MARK: - The search's input

    /// A recipe's per-serving figures, or nil when it has no macros.
    static func figures(of recipe: Recipe) -> PlanDayTotals.Figures? {
        recipe.nutritionPerServing.map { PlanDayTotals.Figures($0, scale: 1) }
    }

    /// The kit's request: the shown week's days, the chosen meals, the client's
    /// goal, the chip, every recipe with its tags, and this client's meals in
    /// the week (`mine`) with the figures day totals read.
    static func request(today: String, days: [String], slots: [MealType], goal: PlanDayTotals.Figures?,
                        chip: String?, recipes: [Recipe], tags: [UUID: [String]],
                        mine: [PlannedMeal]) -> FillWeek.Request {
        let byID = PlanDayFigures.byID(recipes)
        return FillWeek.Request(
            today: today, days: days, slots: slots.map(\.rawValue), goal: goal, chip: chip,
            recipes: recipes.map {
                FillWeek.Recipe(id: $0.id.uuidString, name: $0.name, perServing: figures(of: $0),
                                tags: tags[$0.id] ?? [])
            },
            planned: mine.filter { days.contains($0.dayKey) }.map {
                FillWeek.Planned(day: $0.dayKey, slot: $0.mealType.rawValue, recipeID: $0.recipeID.uuidString,
                                 figures: PlanDayFigures.figures(of: $0, recipes: byID))
            })
    }
}

/// The review: what the search picked, as the coach changes it, and the one
/// action that books it.
struct FillWeekReview: Equatable {

    struct Suggestion: Identifiable, Equatable {
        let id: UUID
        var day: String
        var slot: MealType
        var recipeID: UUID
        var servings: Double
    }

    var suggestions: [Suggestion]
    /// The kit's summary lines, as the search left them.
    let summary: [String]
    /// The days the search picked for, in the plan's order. A day stays shown
    /// when its suggestions are all removed, so the coach sees its totals.
    let days: [String]

    init(result: FillWeek.Result) {
        var suggestions: [Suggestion] = []
        var days: [String] = []
        for pick in result.picks {
            guard let recipeID = UUID(uuidString: pick.recipeID),
                  let slot = MealType(rawValue: pick.slot) else { continue }
            suggestions.append(Suggestion(id: UUID(), day: pick.day, slot: slot, recipeID: recipeID,
                                          servings: pick.servings))
            if !days.contains(pick.day) { days.append(pick.day) }
        }
        self.suggestions = suggestions
        self.summary = FillWeek.summary(result)
        self.days = days
    }

    /// "Add 18 meals to the plan", or nil when nothing is left to add.
    var addTitle: String? {
        suggestions.isEmpty ? nil : FillWeekInput.addTitle(suggestions.count)
    }

    func suggestions(on day: String) -> [Suggestion] {
        suggestions.filter { $0.day == day }.sorted { order($0.slot) < order($1.slot) }
    }

    /// The day's lines as they would read once added: the kit's
    /// `PlanDayTotals.lines` over the day's planned meals plus its suggestions
    /// as they stand, each from its recipe's current figures times servings.
    func lines(on day: String, mine: [PlannedMeal], recipes: [UUID: Recipe],
               goal: PlanDayTotals.Figures?) -> [String] {
        var meals: [(slot: MealType, figures: PlanDayTotals.Figures?)] = mine
            .filter { $0.dayKey == day }
            .map { ($0.mealType, PlanDayFigures.figures(of: $0, recipes: recipes)) }
        for suggestion in suggestions(on: day) {
            let figures = recipes[suggestion.recipeID]?.nutritionPerServing
                .map { PlanDayTotals.Figures($0, scale: suggestion.servings) }
            meals.append((suggestion.slot, figures))
        }
        let ordered = meals.enumerated()
            .sorted { (order($0.element.slot), $0.offset) < (order($1.element.slot), $1.offset) }
            .map(\.element.figures)
        return PlanDayTotals.lines(meals: ordered, goal: goal)
    }

    mutating func remove(_ id: UUID) {
        suggestions.removeAll { $0.id == id }
    }

    mutating func setServings(_ servings: Double, for id: UUID) {
        guard let i = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[i].servings = servings
    }

    /// Change: what the plan's own picker returns is what is booked.
    mutating func change(_ id: UUID, to recipeID: UUID) {
        guard let i = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[i].recipeID = recipeID
    }

    /// Books every suggestion left for `clientID`, in one save, and writes a
    /// `cookPlanOwners` entry for each new meal. Returns how many were booked.
    /// A suggestion whose recipe has gone since is skipped.
    @discardableResult
    func book(clientID: String, recipes: [UUID: Recipe], in context: ModelContext,
              defaults: UserDefaults) throws -> Int {
        guard !clientID.isEmpty else { return 0 }
        var booked: [PlannedMeal] = []
        for suggestion in suggestions {
            guard let recipe = recipes[suggestion.recipeID],
                  let date = DayKey.date(from: suggestion.day) else { continue }
            let meal = PlannedMeal(recipe: recipe, mealType: suggestion.slot, plannedFor: date,
                                   servings: suggestion.servings)
            context.insert(meal)
            booked.append(meal)
        }
        guard !booked.isEmpty else { return 0 }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        var owners = MealOwners.load(from: defaults)
        for meal in booked { owners[meal.id.uuidString] = clientID }
        MealOwners.save(owners, to: defaults)
        return booked.count
    }

    private func order(_ slot: MealType) -> Int { MealType.allCases.firstIndex(of: slot) ?? 0 }
}
