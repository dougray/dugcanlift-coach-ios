import Foundation
import CoreTransferable
import UniformTypeIdentifiers
import LiftCore

/// Moving a planned meal to another day or meal of the shown week, by the
/// Move sheet or by a drag (LIFT superproject,
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 20).
///
/// A move changes only the meal's day and meal: its id, recipe, servings and
/// snapshot stay, so its `cookPlanOwners` entry (keyed by id) is untouched and
/// the plan link and day totals rebuild from it as from any edit. `dayKey` and
/// `plannedFor` are set together, as `CookPlanView.book` sets them. Dropping
/// on an occupied slot adds the meal beside what is there; dropping on its own
/// slot does nothing. The caller saves.
///
/// A value type with no view in it, for the reason `MacroFields` is one.
enum PlanMove {

    // MARK: - Words

    static let title = String(localized: "Move")
    static let dayTitle = String(localized: "Day")
    static let mealTitle = String(localized: "Meal")

    /// "Move Turkey chili": the sheet's title and the button's spoken name.
    static func moveTitle(_ name: String) -> String { String(localized: "Move \(name)") }

    /// "Moved Turkey chili to Tuesday, dinner.": what VoiceOver hears after a
    /// move. The day as the plan shows it, the meal lowercased.
    static func announcement(_ name: String, day: String, slot: MealType) -> String {
        let dayText = CookFormat.dayLabel(dayKey: day)
        return String(localized: "Moved \(name) to \(dayText), \(slot.displayName.lowercased()).")
    }

    // MARK: - The move

    /// Moves `meal` to `day` and `slot` when it is this client's and the
    /// place is a different one. Returns whether anything changed.
    @discardableResult
    static func move(_ meal: PlannedMeal, to day: String, slot: MealType,
                     clientID: String, owners: [String: String]) -> Bool {
        guard !clientID.isEmpty, owners[meal.id.uuidString] == clientID else { return false }
        guard meal.dayKey != day || meal.mealType != slot else { return false }
        guard let date = DayKey.date(from: day) else { return false }
        meal.plannedFor = date
        meal.dayKey = day
        meal.mealType = slot
        return true
    }
}

/// The Move sheet's two pickers. It starts on the meal's own day and meal,
/// and Move is disabled until one changes.
struct MoveMealChoice: Equatable {
    var day: String
    var slot: MealType

    init(day: String, slot: MealType) {
        self.day = day
        self.slot = slot
    }

    init(_ meal: PlannedMeal) {
        self.init(day: meal.dayKey, slot: meal.mealType)
    }

    func changed(from meal: PlannedMeal) -> Bool {
        day != meal.dayKey || slot != meal.mealType
    }
}

/// What a dragged meal carries: its id and nothing else, as a type private to
/// Coach (`com.dugcanlift.coach.planned-meal`, exported in `project.yml`), so
/// no other app reads it and nothing leaves the app.
struct PlannedMealDrag: Codable, Transferable, Equatable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .coachPlannedMeal)
    }
}

extension UTType {
    static let coachPlannedMeal = UTType(exportedAs: "com.dugcanlift.coach.planned-meal")
}
