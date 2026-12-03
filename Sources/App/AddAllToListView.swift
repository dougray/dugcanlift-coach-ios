import SwiftUI
import SwiftData
import LiftCore

/// "Add all to the list": every recipe the library shows under a tag chip (the
/// chip and the search text both apply), each at its own servings, onto one
/// client's shopping list as one aggregated set of added lines (spec section
/// 30). A collection is a tag; this is the one thing a tag did not give.
///
/// The lines are `ClientShoppingList.addAll`, the kit's
/// `ShoppingList.build(portions:)` -- the aggregate the plan's list and "Add
/// ingredients" use -- written as added items, which never merge with what the
/// list already holds. They go to the Cook client, as "Add ingredients" does.
struct AddAllToListView: View {
    struct Request: Identifiable {
        let id = UUID()
        let tag: String
        let recipes: [Recipe]
    }

    let request: Request
    let clients: [Client]
    @Binding var clientID: String
    /// Told how many lines were added, once they are saved.
    let onAdded: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var servings: [UUID: Double]
    @State private var chosen: String

    init(request: Request, clients: [Client], clientID: Binding<String>, onAdded: @escaping (Int) -> Void) {
        self.request = request
        self.clients = clients
        self._clientID = clientID
        self.onAdded = onAdded
        _servings = State(initialValue: Dictionary(
            request.recipes.map { ($0.id, max($0.servings, 0.5)) }, uniquingKeysWith: { first, _ in first }))
        let current = clientID.wrappedValue
        _chosen = State(initialValue: clients.contains { $0.id == current } ? current : "")
    }

    private var portions: [(recipe: Recipe, servings: Double)] {
        request.recipes.map { ($0, servings[$0.id] ?? max($0.servings, 0.5)) }
    }

    var body: some View {
        let texts = ClientShoppingList.addAllTexts(portions)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    Text(ClientShoppingList.addAllSubtitle(tag: request.tag, count: request.recipes.count))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)

                    LiftCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Client", selection: $chosen) {
                                Text("Pick a client").tag("")
                                ForEach(clients) { Text($0.name).tag($0.id) }
                            }
                            .tint(Theme.accentText)
                            ForEach(request.recipes) { recipe in
                                row(recipe)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: AdaptiveLayout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle(ClientShoppingList.addAllTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(chosen.isEmpty || texts.isEmpty)
                }
            }
            .tint(Theme.accentText)
        }
        .liftAppearance()
    }

    /// The recipe's name over the stepper "Add ingredients" has: by 0.5,
    /// starting at the recipe's own servings, never below 0.5.
    private func row(_ recipe: Recipe) -> some View {
        let value = Binding(get: { servings[recipe.id] ?? max(recipe.servings, 0.5) },
                            set: { servings[recipe.id] = $0 })
        return VStack(alignment: .leading, spacing: 2) {
            Text(recipe.name)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
            if (recipe.ingredients ?? []).isEmpty {
                Text(ClientShoppingList.noIngredientsLine)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Stepper(value: value, in: 0.5...100, step: 0.5) {
                Text(CookFormat.servingsLabel(value.wrappedValue))
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textPrimary)
            }
            .accessibilityLabel("Servings of \(recipe.name)")
            .accessibilityValue(CookFormat.servingsLabel(value.wrappedValue))
        }
    }

    private func add() {
        let count = ClientShoppingList.addAll(portions, clientID: chosen, in: context)
        try? context.save()
        clientID = chosen
        onAdded(count)
        dismiss()
    }
}
