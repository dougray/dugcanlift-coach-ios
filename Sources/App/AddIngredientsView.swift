import SwiftUI
import SwiftData
import LiftCore

/// "Add ingredients to the list": a recipe's ingredients, at a number of
/// servings, onto one client's shopping list.
///
/// The lines are the kit's `ShoppingList.build(recipe:servings:)`, the
/// aggregate the plan's list goes through, so a recipe added at two servings
/// gives exactly the lines a meal planned at two servings does
/// (`ClientShoppingList.ingredientTexts`). They go to the Cook client
/// (`planClientID`): picking a different one here moves that pick, so the
/// Shopping section then shows the list they went on.
struct AddIngredientsView: View {
    let recipe: Recipe
    let clients: [Client]
    @Binding var clientID: String
    /// Told how many lines were added, once they are saved.
    let onAdded: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var servings: Double
    @State private var chosen: String

    init(recipe: Recipe, clients: [Client], clientID: Binding<String>, onAdded: @escaping (Int) -> Void) {
        self.recipe = recipe
        self.clients = clients
        self._clientID = clientID
        self.onAdded = onAdded
        _servings = State(initialValue: max(recipe.servings, 0.5))
        let current = clientID.wrappedValue
        _chosen = State(initialValue: clients.contains { $0.id == current } ? current : "")
    }

    var body: some View {
        let texts = ClientShoppingList.ingredientTexts(of: recipe, servings: servings)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    LiftCard(title: recipe.name) {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Client", selection: $chosen) {
                                Text("Pick a client").tag("")
                                ForEach(clients) { Text($0.name).tag($0.id) }
                            }
                            .tint(Theme.accentText)
                            Stepper(value: $servings, in: 0.5...100, step: 0.5) {
                                Text(CookFormat.servingsLabel(servings))
                                    .font(Theme.body)
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                    }

                    LiftCard(title: String(localized: "Goes on the list")) {
                        VStack(alignment: .leading, spacing: 4) {
                            if texts.isEmpty {
                                Text("This recipe has no ingredients to add.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                                Text(text)
                                    .font(Theme.detail)
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                    }

                    Text("Each line is added as it reads here. Adding a recipe twice adds its lines twice.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(16)
                .frame(maxWidth: AdaptiveLayout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle(ClientShoppingList.addIngredientsTitle)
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

    private func add() {
        let count = ClientShoppingList.addIngredients(of: recipe, servings: servings, clientID: chosen,
                                                      in: context)
        try? context.save()
        clientID = chosen
        onAdded(count)
        dismiss()
    }
}
