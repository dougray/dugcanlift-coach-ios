import SwiftUI
import SwiftData
import LiftCore

struct CookView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query(sort: \Client.name) private var clients: [Client]
    @State private var editing: Recipe?
    /// Set alongside `editing`, never independently -- see F2 in the final
    /// fix wave. `RecipeEditorView` needs to know whether the recipe it is
    /// presenting is new so Cancel can delete it instead of leaving a
    /// phantom row; `editing` alone (an `Identifiable` item) has no room for
    /// that second fact without changing its type.
    @State private var editingIsNew = false
    @State private var showingFromSafari = false
    @State private var showingBookmarklet = false
    @State private var browsingCatalogue = false
    @State private var pasting = false
    @State private var pastingFromPhotos = false
    @State private var section: Section = .recipes
    /// The recipe whose Delete was tapped, waiting on the alert. Delete used
    /// to be instant, and it also empties every week the recipe was planned
    /// into -- Train's Delete has always asked first, and so does Android's.
    @State private var confirmingDelete: Recipe?
    @Query private var plannedMeals: [PlannedMeal]


    // Owned here, not by the child screens: CookView's section switch gives
    // each branch its own subtree, so @State living below would be torn down
    // and rebuilt on every section change, losing the picked client.
    // Scene storage rather than @State: switching the top tabs tears this
    // whole view down, and @State went with it, so the picked client reset
    // every time the coach looked at another tab. Shared by Cook and Train, so
    // planning one client's meals and then their training keeps the same pick.
    @SceneStorage("planClientID") private var planClientID: String = ""
    @State private var planWeekStart: String = DayKey.today
    @State private var planShareLink: String = ""
    /// Owned here for the reason the plan's client is: a section switch tears
    /// `DoughView` down, and a coach checking the recipes and coming back
    /// should find the dough they were working out. In memory only.
    @State private var dough = DoughForm()
    /// The recipe list's search field. A filter for the moment, never stored,
    /// and cleared whenever the section changes.
    @State private var recipeQuery = ""
    /// The recipe whose "Add ingredients to the list" sheet is open.
    @State private var addingToList: Recipe?
    /// "Added 6 items to the list", under the card it came from, for a few
    /// seconds. Said on the card rather than in an alert, so nothing is
    /// presented over a recipe review waiting to open (`RecipeReviewQueue`).
    @State private var addedNotice: AddedNotice?
    /// The recipe open in Cook mode, and the one its no-steps Edit button
    /// asked for, opened once the cover has gone (one presentation at a time).
    @State private var cooking: Recipe?
    @State private var editAfterCooking: Recipe?
    /// Every recipe's tags (`RecipeTagStore`), observed so a save in the
    /// editor redraws the chips and the cards.
    @AppStorage(RecipeTagStore.storageKey) private var tagsData = Data()
    /// The selected tag chip; nil is All. One at a time, in memory only, and
    /// left alone by a section change -- unlike the search text.
    @State private var tagChip: String?
    /// The recipes "Add all to the list" was opened on: the ones shown when
    /// it was tapped, under the selected chip and the search text.
    @State private var addingAll: AddAllToListView.Request?
    /// "Added 9 items to the list", under the Add all button for a few seconds.
    @State private var addedAllNotice: AddedNotice?

    private struct AddedNotice: Equatable {
        let recipeID: UUID
        let message: String
        let stamp = UUID()
    }

    /// The PWA's five Cook chips, in its order. Road follows the week, as it
    /// does there, and Dough, a calculator that saves into Recipes, is last.
    private enum Section: String, CaseIterable, Identifiable {
        case recipes = "Recipes"
        case plan = "Plan"
        case shopping = "Shopping"
        case road = "Road"
        case dough = "Dough"
        var id: String { rawValue }

        /// The chip's word on screen; `rawValue` is only an identity.
        var title: String {
            switch self {
            case .recipes: return String(localized: "Recipes")
            case .plan: return String(localized: "Plan")
            case .shopping: return String(localized: "Shopping")
            case .road: return String(localized: "Road", comment: "Cook section: Road Food picks for a client")
            case .dough: return String(localized: "Dough", comment: "Cook section: the dough calculator")
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sectionPicker

                switch section {
                case .recipes: library
                case .plan: CookPlanView(clientID: $planClientID, weekStart: $planWeekStart,
                                         shareLink: $planShareLink)
                case .shopping: ShoppingView(clientID: $planClientID, weekStart: $planWeekStart)
                case .road: RoadPicksView(clientID: $planClientID)
                case .dough: DoughView(form: $dough) { saved in
                    // An ordinary recipe now: show it where recipes live and
                    // open it, so the coach can cost the flour.
                    section = .recipes
                    editingIsNew = false
                    editing = saved
                }
                }
            }
            .onChange(of: section) { recipeQuery = "" }
            .coachScreen()
            .background(Theme.background)
            // The tab row above already names this screen, and the browser build
            // goes straight from its tabs into the content.
            .navigationBarTitleDisplayMode(.inline)
            .regularWidthTitle(String(localized: "Cook"))
            .focusedSceneValue(\.coachNewItem, section == .recipes
                               ? CoachNewItem(title: String(localized: "New Recipe"), action: newRecipe) : nil)
            // `.liftAppearance()` on every sheet: a sheet is its own
            // presentation and does not inherit the app's Light/Dark choice.
            .sheet(item: $editing) { RecipeEditorView(recipe: $0, isNew: editingIsNew).liftAppearance() }
            .fullScreenCover(item: $cooking, onDismiss: {
                // The no-steps Edit button: the editor opens once Cook mode
                // has gone, never on top of it.
                if let recipe = editAfterCooking {
                    editAfterCooking = nil
                    editingIsNew = false
                    editing = recipe
                }
            }) { recipe in
                CookModeView(recipe: recipe) {
                    editAfterCooking = recipe
                    cooking = nil
                }
                .liftAppearance()
            }
            .sheet(isPresented: $browsingCatalogue) { RecipeCatalogView().liftAppearance() }
            .sheet(isPresented: $pasting) { RecipePasteImportView().liftAppearance() }
            .sheet(isPresented: $pastingFromPhotos) {
                RecipePasteImportView(startWithPhotos: true).liftAppearance()
            }
            .sheet(isPresented: $showingFromSafari) { FromSafariView().liftAppearance() }
            .sheet(isPresented: $showingBookmarklet) { BrowserBookmarkletView().liftAppearance() }
            .sheet(item: $addingAll) { request in
                AddAllToListView(request: request, clients: clients, clientID: $planClientID) { count in
                    announceAddedAll(count)
                }
            }
            .sheet(item: $addingToList) { recipe in
                AddIngredientsView(recipe: recipe, clients: clients, clientID: $planClientID) { count in
                    announceAdded(count, from: recipe)
                }
            }
            .alert(confirmingDelete.map { String(localized: "Delete \($0.name)?") } ?? "",
                   isPresented: Binding(get: { confirmingDelete != nil },
                                        set: { if !$0 { confirmingDelete = nil } }),
                   presenting: confirmingDelete) { recipe in
                Button("Delete", role: .destructive) {
                    delete(recipe)
                    confirmingDelete = nil
                }
                Button("Keep", role: .cancel) { confirmingDelete = nil }
            } message: { recipe in
                Text(Self.deleteWarning(planned: plannedMeals.filter { $0.recipeID == recipe.id }.count))
            }
        }
    }

    /// Five segments, as long as all five labels fit whole in the width there
    /// is; otherwise -- a narrow window, or a large text size -- a row of chips
    /// that scrolls sideways. `ViewThatFits` measures the segmented control at
    /// its ideal width, every label untruncated, so the switch follows the
    /// space and the text size rather than a device or a guessed number.
    private var sectionPicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker("Section", selection: $section) {
                ForEach(Section.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Section.allCases) { item in
                            LiftChip(label: item.title, isSelected: section == item) { section = item }
                                .id(item)
                        }
                    }
                }
                // The picked chip stays in view: Dough is off the edge of a
                // phone, and the row is rebuilt when the section changes.
                .onAppear { reader.scrollTo(section, anchor: .center) }
                .onChange(of: section) { _, now in
                    withAnimation { reader.scrollTo(now, anchor: .center) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Section")
        }
        // Capped so the segments do not spread across an iPad;
        // narrower than any iPhone, so no change there.
        .frame(maxWidth: AdaptiveLayout.readableWidth)
        .padding()
        .tint(Theme.accentText)
    }

    private var library: some View {
        AdaptiveScrollPage { width in
            let columns = AdaptiveLayout.columns(for: width, minColumnWidth: 280, maxColumns: 4)
            let tagsByID = RecipeTagStore.decode(tagsData)
            let chips = RecipeTags.chips(recipes.map { tagsByID[$0.id] ?? [] })
            // The search text AND the chip: both narrow the same list. A chip
            // whose last recipe has gone reads as All (`selection(after:)`).
            let chip = RecipeTags.selection(after: tagChip, chips: chips)
            let shown = RecipeSearch.shown(recipes, query: recipeQuery, chip: chip, tags: tagsByID)
            if recipes.isEmpty {
                LiftCard(title: String(localized: "Recipes")) {
                    Text("No recipes yet. Write the ones you actually give clients — the plan and their shopping list build themselves from here.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            // Below the cards on a phone, where they are the first thing to
            // read; above them in a grid, where a long library would push them
            // off the bottom of the screen.
            if columns > 1 { libraryActions(wide: true) }

            if !recipes.isEmpty {
                searchField
                if !chips.isEmpty { tagChips(chips, selected: chip) }
                // A collection is a tag: with one picked, its recipes can go
                // on a list together (spec section 30).
                if let chip { addAllRow(tag: chip, shown: shown) }
                if shown.isEmpty {
                    Text(noMatchLine(chip: chip))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                AdaptiveGrid(shown, columns: columns) { recipe in
                    LiftCard(title: recipe.name) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(CookFormat.servingsLabel(recipe.servings))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Text(macroLine(recipe))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            if let tags = tagsByID[recipe.id], !tags.isEmpty {
                                Text(tags.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(Theme.accentText)
                                    .accessibilityLabel("\(RecipeTagStore.tagsTitle): \(tags.joined(separator: ", "))")
                            }
                            Spacer(minLength: 0)
                            cardActions(recipe)
                                .tint(Theme.accentText)
                            addToListRow(recipe)
                        }
                        .fillsGridCell()
                    }
                }
            }

            if columns == 1 { libraryActions(wide: false) }
        }
    }

    /// Cook, Edit, Duplicate, Share, Print and Delete. One line when they fit
    /// whole, two on a phone's card, the order kept: Duplicate after Edit.
    private func cardActions(_ recipe: Recipe) -> some View {
        let cook = Button(CookModeView.cookTitle) { cooking = recipe }
            .fontWeight(.semibold)
            .accessibilityLabel("Cook \(recipe.name)")
        let edit = Button("Edit") { editingIsNew = false; editing = recipe }
        let copy = Button(Duplication.title) { duplicate(recipe) }
            .accessibilityLabel(Duplication.accessibilityLabel(recipe.name))
        // The recipe as plain text, for the share sheet or paper. Neither is
        // a send; neither records.
        let share = ShareLink(item: RecipeText.text(for: recipe)) { Text("Share") }
            .accessibilityLabel("Share \(recipe.name)")
        let print = Button("Print") {
            TextPrinting.present(title: recipe.name, text: RecipeText.text(for: recipe))
        }
        .accessibilityLabel("Print \(recipe.name)")
        let delete = Button("Delete", role: .destructive) { confirmingDelete = recipe }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                cook; edit; copy; share; print
                Spacer(minLength: 0)
                delete
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 18) { cook; edit; copy; Spacer(minLength: 0) }
                HStack(spacing: 18) { share; print; Spacer(minLength: 0); delete }
            }
        }
    }

    /// Duplicate: the copy is saved at once and its editor opens on it, as
    /// "New recipe" opens one. Not new, so Cancel keeps the copy and Delete
    /// on its card removes it.
    private func duplicate(_ recipe: Recipe) {
        guard let copy = try? Duplication.duplicate(recipe, in: context, defaults: .standard) else { return }
        editingIsNew = false
        editing = copy
    }

    /// "Add all to the list" under the chips, for the recipes shown. Disabled
    /// with no clients, saying why, as "Add ingredients" is.
    @ViewBuilder
    private func addAllRow(tag: String, shown: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(ClientShoppingList.addAllTitle) {
                addingAll = AddAllToListView.Request(tag: tag, recipes: shown)
            }
            .tint(Theme.accentText)
            .disabled(clients.isEmpty || shown.isEmpty)
            if clients.isEmpty {
                Text(ClientShoppingList.noClientsLine)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else if let notice = addedAllNotice {
                Text(notice.message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
    }

    private func announceAddedAll(_ count: Int) {
        let notice = AddedNotice(recipeID: UUID(), message: ClientShoppingList.addedMessage(count))
        withAnimation { addedAllNotice = notice }
        UIAccessibility.post(notification: .announcement, argument: notice.message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            if addedAllNotice == notice { withAnimation { addedAllNotice = nil } }
        }
    }

    /// "Add ingredients to the list", for the Cook client. A list is one
    /// client's, so with no clients at all there is nowhere for the lines to go
    /// and the action says so rather than opening.
    @ViewBuilder
    private func addToListRow(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(ClientShoppingList.addIngredientsTitle) { addingToList = recipe }
                .tint(Theme.accentText)
                .disabled(clients.isEmpty)
            if clients.isEmpty {
                Text(ClientShoppingList.noClientsLine)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else if let notice = addedNotice, notice.recipeID == recipe.id {
                Text(notice.message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .transition(.opacity)
            }
        }
    }

    private func announceAdded(_ count: Int, from recipe: Recipe) {
        let notice = AddedNotice(recipeID: recipe.id, message: ClientShoppingList.addedMessage(count))
        withAnimation { addedNotice = notice }
        UIAccessibility.post(notification: .announcement, argument: notice.message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            if addedNotice == notice { withAnimation { addedNotice = nil } }
        }
    }

    /// All, then one chip per tag in use, most-used first (`RecipeTags.chips`).
    /// Scrolls sideways when the tags outgrow the line.
    private func tagChips(_ chips: [String], selected: String?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                LiftChip(label: RecipeTagStore.allTitle, isSelected: selected == nil) { tagChip = nil }
                ForEach(chips, id: \.self) { tag in
                    LiftChip(label: tag, isSelected: selected == tag) { tagChip = tag }
                }
            }
        }
        .tint(Theme.accentText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecipeTagStore.tagsTitle)
    }

    private func noMatchLine(chip: String?) -> String {
        let query = recipeQuery.trimmingCharacters(in: .whitespaces)
        switch (query.isEmpty, chip) {
        case (false, nil): return String(localized: "No recipe matches \"\(query)\".")
        case (false, let tag?): return String(localized: "No recipe tagged \(tag) matches \"\(query)\".")
        case (true, let tag?): return String(localized: "No recipe is tagged \(tag).")
        case (true, nil): return ""
        }
    }

    /// Title or any ingredient as written, case-insensitive (`RecipeSearch`).
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            TextField("Search recipes", text: $recipeQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !recipeQuery.isEmpty {
                Button {
                    recipeQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        // As tall as the clear button's 44 pt target, so the field does not
        // grow when the first letter brings that button in.
        .frame(minHeight: 44)
        .liftCardBackground()
        .frame(maxWidth: AdaptiveLayout.readableWidth)
    }

    /// On a phone, New and Import share a line with Send beneath, as they
    /// always have. Wide, the three sit together on one line at the left: the
    /// phone's `Spacer` put Import a whole iPad's width away from New.
    @ViewBuilder
    private func libraryActions(wide: Bool) -> some View {
        if wide {
            HStack(spacing: 28) {
                newRecipeButton
                importMenu
                sendRecipesMenu
                Spacer(minLength: 0)
            }
        } else {
            HStack {
                newRecipeButton
                Spacer()
                importMenu
            }
            sendRecipesMenu
        }
    }

    private var newRecipeButton: some View {
        Button("New recipe", action: newRecipe)
            .tint(Theme.accentText)
    }

    // A Menu rather than a row of buttons: the import sources would not fit
    // the line at iPhone width, and "Send recipes" below is the same shape.
    private var importMenu: some View {
        Menu("Import") {
            // First: it needs no connection and no typing.
            Button("From the catalog") { browsingCatalogue = true }
            // A recipe found on the web arrives from Safari's share sheet;
            // this says how. Pasting the text is what is left when a page has
            // no recipe card -- a caption, an email, a photo retyped.
            Button("From Safari") { showingFromSafari = true }
            // Every other browser: the "Send to Coach" bookmarklet, which
            // hands over what Safari's share sheet does.
            Button("Send recipes from your browser") { showingBookmarklet = true }
            Button("Paste a recipe") { pasting = true }
            // Read on the device by Vision, into the same caption editor.
            Button(PhotoImport.title) { pastingFromPhotos = true }
        }
        .tint(Theme.accentText)
    }

    @ViewBuilder
    private var sendRecipesMenu: some View {
        if !recipes.isEmpty {
            // "Here is the recipe", with nothing booked into a day --
            // PLAN-FORMAT's library send. Scheduling is a separate
            // claim from possession.
            Menu("Send recipes") {
                if clients.isEmpty {
                    Text("No clients yet")
                } else {
                    ForEach(clients) { client in
                        ShareLink(item: libraryLink(for: client)) { Text(client.name) }
                    }
                }
            }
            .tint(Theme.accentText)
        }
    }

    private func newRecipe() {
        section = .recipes
        let recipe = Recipe(name: String(localized: "New recipe"))
        context.insert(recipe)
        editingIsNew = true
        editing = recipe
    }

    private func macroLine(_ recipe: Recipe) -> String {
        // A recipe with only saturated fat, sugar or sodium entered carries
        // zeros in the four macros -- "not entered", as `PlanLinkEncoder`
        // reads it, never a zero-calorie dish.
        guard let n = recipe.nutritionPerServing,
              n.calories != 0 || n.proteinG != 0 || n.carbsG != 0 || n.fatG != 0
        else { return String(localized: "Macros not set") }
        let kcal = CookFormat.trimmed(n.calories.rounded())
        let protein = CookFormat.trimmed(n.proteinG.rounded())
        let carbs = CookFormat.trimmed(n.carbsG.rounded())
        let fat = CookFormat.trimmed(n.fatG.rounded())
        let line = String(localized: "\(kcal) kcal  P \(protein)  C \(carbs)  F \(fat)",
                          comment: "A recipe card's macros: calories, then protein, carbs and fat by initial")
        return recipe.nutritionIsEstimated ? line + " · " + String(localized: "estimated") : line
    }

    private func libraryLink(for client: Client) -> String {
        let fragment = PlanLinkEncoder.fragment(
            recipes: recipes, lifterID: client.id,
            coachName: PlanLinkEncoder.coachName(UserDefaults.standard.string(forKey: "coachName")))
        return "https://www.dugcanlift.com/lift/#" + fragment
    }

    /// Deleting a recipe orphans the meals planned from it, the same way
    /// deleting a Routine orphans its sessions -- so sweep them here, where
    /// the planned meals are still reachable. Also sweeps their entries out
    /// of `cookPlanOwners`: leaving them behind doesn't break anything --
    /// the deleted meal's UUID matches nothing once the meal itself is
    /// gone -- but it violates the ownership contract this key is, and the
    /// fix is a few lines.
    private func delete(_ recipe: Recipe) {
        Self.delete(recipe, in: context, defaults: .standard)
    }

    /// The delete itself, static so a test can run it against an isolated
    /// `UserDefaults` suite: the recipe, the meals planned from it, their
    /// `cookPlanOwners` entries and the recipe's tags (`RecipeTagStore`), so
    /// no side-car entry outlives the recipe it names.
    static func delete(_ recipe: Recipe, in context: ModelContext, defaults: UserDefaults) {
        let orphans = ((try? context.fetch(FetchDescriptor<PlannedMeal>())) ?? [])
            .filter { $0.recipeID == recipe.id }
        for meal in orphans { context.delete(meal) }
        if !orphans.isEmpty {
            let owners = defaults.data(forKey: MealOwners.key) ?? Data()
            defaults.set(sweepOwners(owners, removing: orphans.map(\.id)), forKey: MealOwners.key)
        }
        RecipeTagStore(defaults: defaults).remove(recipe.id)
        context.delete(recipe)
        try? context.save()
    }

    /// What the delete alert says: how many planned meals go with the recipe.
    /// Static and pure so `CookViewOwnershipTests` can pin it, as Train's
    /// `ScheduledSession.deleteWarning` is pinned.
    static func deleteWarning(planned: Int) -> String {
        guard planned > 0 else { return String(localized: "This cannot be undone.") }
        let meals = String(localized: "\(planned) planned meals")
        return String(localized: "This also removes \(meals) built from it. A week already sent to a client is unaffected — it left as a link.")
    }

    /// Removes the given meal IDs' entries from a `cookPlanOwners`-shaped
    /// blob. A static, pure function -- rather than inline in `delete(_:)` --
    /// so `CookViewOwnershipTests` can pin the sweep without standing up a
    /// live `@Query`/`@Environment` view instance.
    static func sweepOwners(_ data: Data, removing mealIDs: [UUID]) -> Data {
        var mapping = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        for id in mealIDs { mapping.removeValue(forKey: id.uuidString) }
        return (try? JSONEncoder().encode(mapping)) ?? Data()
    }
}
