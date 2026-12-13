import SwiftUI
import SwiftData
import LiftCore

/// "Fill this week": the settings, then the review, then one save (spec
/// section 19). The search is the kit's `FillWeek` over
/// `FillWeekInput.request`; the review is `FillWeekReview`. Nothing is booked
/// until "Add N meals to the plan"; Back and Cancel book nothing, and nothing
/// is sent.
struct FillWeekView: View {
    let clientID: String
    let clientName: String
    /// The plan's shown days, in order.
    let days: [String]
    let goal: PlanDayTotals.Figures?
    let recipes: [Recipe]
    /// This client's meals in the shown week.
    let mine: [PlannedMeal]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(RecipeTagStore.storageKey) private var tagsData = Data()
    @State private var slots: [MealType] = FillWeekInput.slots(in: .standard)
    /// The Recipes chip: All (nil) each time the sheet opens, never stored.
    @State private var chip: String?
    @State private var review: FillWeekReview?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    if let review {
                        reviewContent(review)
                    } else {
                        settings
                    }
                }
                .padding(16)
                .frame(maxWidth: AdaptiveLayout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle(FillWeekInput.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(FillWeekInput.cancelTitle) { dismiss() }
                }
            }
            .tint(Theme.accentText)
        }
        .liftAppearance()
    }

    // MARK: - Settings

    private var settings: some View {
        let tags = RecipeTagStore.decode(tagsData)
        let chips = RecipeTags.chips(recipes.map { tags[$0.id] ?? [] })
        return VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            Text(FillWeekInput.intro(clientName: clientName))
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            LiftCard(title: FillWeekInput.mealsToFill) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(MealType.allCases) { slot in
                        Toggle(slot.displayName, isOn: Binding(
                            get: { slots.contains(slot) },
                            set: { on in
                                slots = MealType.allCases.filter { $0 == slot ? on : slots.contains($0) }
                                FillWeekInput.save(slots, to: .standard)
                            }))
                        .tint(Theme.accent)
                    }
                }
            }

            if !chips.isEmpty {
                LiftCard(title: FillWeekInput.recipesTitle) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            LiftChip(label: RecipeTagStore.allTitle, isSelected: chip == nil) { chip = nil }
                            ForEach(chips, id: \.self) { tag in
                                LiftChip(label: tag, isSelected: chip == tag) { chip = tag }
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(FillWeekInput.recipesTitle)
                }
            }

            ForEach(FillWeekInput.rules, id: \.self) { line in
                Text(line)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LiftButton(FillWeekInput.suggestTitle, action: suggest)
                .disabled(slots.isEmpty)
        }
    }

    private func suggest() {
        let tags = RecipeTagStore.decode(tagsData)
        let result = FillWeek.suggest(FillWeekInput.request(
            today: DayKey.today, days: days, slots: slots, goal: goal, chip: chip,
            recipes: recipes, tags: tags, mine: mine))
        review = FillWeekReview(result: result)
    }

    // MARK: - Review

    @ViewBuilder
    private func reviewContent(_ review: FillWeekReview) -> some View {
        let byID = PlanDayFigures.byID(recipes)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(review.summary, id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)

        ForEach(review.days, id: \.self) { day in
            LiftCard(title: "\(CookFormat.dayLabel(dayKey: day)) · \(day)") {
                VStack(alignment: .leading, spacing: 8) {
                    let lines = review.lines(on: day, mine: mine, recipes: byID, goal: goal)
                    if !lines.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(lines, id: \.self) { line in
                                Text(line)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    ForEach(MealType.allCases) { slot in
                        ForEach(mine.filter { $0.dayKey == day && $0.mealType == slot }) { meal in
                            plannedRow(slot: slot, name: meal.recipeName)
                        }
                        ForEach(review.suggestions(on: day).filter { $0.slot == slot }) { suggestion in
                            suggestionRow(suggestion, recipes: byID)
                        }
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 14) {
            if let title = review.addTitle {
                LiftButton(title, action: add)
            }
            HStack(spacing: 24) {
                // Back drops the suggestions: Suggest runs again from the
                // plan as it is.
                Button(FillWeekInput.backTitle) { self.review = nil }
                Button(FillWeekInput.cancelTitle) { dismiss() }
            }
        }
    }

    private func plannedRow(slot: MealType, name: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(slot.displayName)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(minWidth: 70, alignment: .leading)
            Text("\(FillWeekInput.alreadyPlanned) \(name)")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func suggestionRow(_ suggestion: FillWeekReview.Suggestion, recipes byID: [UUID: Recipe]) -> some View {
        let name = byID[suggestion.recipeID]?.name ?? ""
        let place = "\(CookFormat.dayLabel(dayKey: suggestion.day)) \(suggestion.slot.displayName.lowercased())"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(suggestion.slot.displayName)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minWidth: 70, alignment: .leading)
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 18) {
                Menu(CookFormat.servingsLabel(suggestion.servings)) {
                    ForEach(CookPlanView.servingOptions, id: \.self) { count in
                        Button(CookFormat.servingsLabel(count)) {
                            review?.setServings(count, for: suggestion.id)
                        }
                    }
                }
                .minimumHitTarget()
                .accessibilityLabel("Servings of \(name)")
                .accessibilityValue(CookFormat.servingsLabel(suggestion.servings))
                // The plan's own picker: every recipe, as "Add" lists them.
                Menu(FillWeekInput.changeTitle) {
                    ForEach(recipes) { recipe in
                        Button(recipe.name) { review?.change(suggestion.id, to: recipe.id) }
                    }
                }
                .minimumHitTarget()
                .accessibilityLabel("\(FillWeekInput.changeTitle) \(place)")
                Button(FillWeekInput.removeTitle) { review?.remove(suggestion.id) }
                    .minimumHitTarget()
                    .accessibilityLabel("Remove \(name) from the suggestions")
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .padding(.leading, 82)
        }
    }

    private func add() {
        guard let review else { return }
        _ = try? review.book(clientID: clientID, recipes: PlanDayFigures.byID(recipes), in: context,
                             defaults: .standard)
        dismiss()
    }
}
