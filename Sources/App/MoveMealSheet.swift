import SwiftUI
import LiftCore

/// "Move Turkey chili": a day of the shown week and a meal (spec section 20).
/// The way to move a meal by touch, keyboard, switch control or VoiceOver
/// with no drag at all. It starts on the meal's own day and meal, and Move is
/// disabled until one changes.
struct MoveMealSheet: View {
    let meal: PlannedMeal
    /// The plan's shown days, in order: moving across weeks is not offered.
    let days: [String]
    let onMove: (String, MealType) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var choice: MoveMealChoice

    init(meal: PlannedMeal, days: [String], onMove: @escaping (String, MealType) -> Void) {
        self.meal = meal
        self.days = days
        self.onMove = onMove
        _choice = State(initialValue: MoveMealChoice(meal))
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker(PlanMove.dayTitle, selection: $choice.day) {
                    ForEach(days, id: \.self) { day in
                        Text("\(CookFormat.dayLabel(dayKey: day)) · \(day)").tag(day)
                    }
                }
                Picker(PlanMove.mealTitle, selection: $choice.slot) {
                    ForEach(MealType.allCases) { Text($0.displayName).tag($0) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(PlanMove.moveTitle(meal.recipeName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PlanMove.title) {
                        onMove(choice.day, choice.slot)
                        dismiss()
                    }
                    .disabled(!choice.changed(from: meal))
                }
            }
            .tint(Theme.accentText)
        }
        .presentationDetents([.medium])
        .liftAppearance()
    }
}
