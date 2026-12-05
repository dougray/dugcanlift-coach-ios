import Foundation
import SwiftData
import LiftCore

/// Something a coach added to one client's shopping list by hand, or with "Add
/// ingredients to the list" on a recipe.
///
/// The derived list is built from the planned meals and never stored; this is
/// the part of the list the plan does not produce, so it stays until the coach
/// removes it, whatever the plan does. It carries no quantity and no nutrition:
/// "2 lb chicken" is just the text, and nothing parses it.
///
/// Named so it cannot collide with a `LiftCore` entity, the rule
/// `ClientShoppingCheck` follows: SwiftData identifies an entity by its class's
/// simple name, and LIFT iPhone keeps an `AddedShoppingItem` of its own that a
/// kit release could one day share (see CLAUDE.md, "`ClientFoodEntry`, and why
/// it is not `FoodEntry`"). `clientID` is `Client.id`, a plain value like
/// `ScheduledSession.clientID`, so no cascade reaches it: `ClientRemoval` and
/// the backup restore sweep it by hand.
@Model
final class ClientShoppingItem {
    var id: UUID = UUID()
    var clientID: String = ""
    var text: String = ""
    /// Part of the line, not a `ClientShoppingNote`: an added line has no
    /// derived key to hang a note on.
    var note: String?
    var addedAt: Date = Date.now

    init(id: UUID = UUID(), clientID: String, text: String, note: String? = nil, addedAt: Date = .now) {
        self.id = id
        self.clientID = clientID
        self.text = text
        self.note = note
        self.addedAt = addedAt
    }
}

/// A note on a derived line of one client's list.
///
/// Keyed by `ShoppingListLine.key`, stored exactly as the kit derived it, as a
/// tick is: the note follows the line while the plan still produces it, and is
/// not shown -- and not deleted -- while it does not. Named for the reason
/// `ClientShoppingItem` is.
@Model
final class ClientShoppingNote {
    var id: UUID = UUID()
    var clientID: String = ""
    var itemKey: String = ""
    var text: String = ""

    init(clientID: String, itemKey: String, text: String) {
        self.id = UUID()
        self.clientID = clientID
        self.itemKey = itemKey
        self.text = text
    }
}

/// One line of the list a coach reads, ticks, shares and prints: a derived line
/// or an added one, with its note and its tick resolved for one client.
struct ShoppingRow: Identifiable, Equatable {
    enum Source: Equatable {
        case derived
        case added(UUID)
    }

    let source: Source
    /// The key this line's tick is stored under: the derived line's own key, or
    /// `added:<lowercase id>`. Two lines named "Spinach" never share one.
    let tickKey: String
    let name: String
    let amounts: [String: Double]
    let unparsed: [String]
    let note: String?
    /// nil for a derived line, which sorts ahead of added lines of its name.
    let addedAt: Date?
    let checked: Bool
    /// The aisle the line files under when the list is grouped. Derived each
    /// time the list is built and never stored: a derived line's comes from
    /// the kit's `ShoppingList.build`, an added line's from its own text
    /// (`ShoppingAisle.aisle(forAddedText:)`). It changes no number and no
    /// tick, only where the line is drawn.
    var aisle: ShoppingAisle = .other

    var id: String {
        if case .added = source { return tickKey }
        return "derived:" + tickKey
    }

    var addedID: UUID? {
        if case .added(let id) = source { return id }
        return nil
    }

    /// Lowercased name: what the list sorts by. A derived key already is one.
    fileprivate var sortName: String {
        switch source {
        case .derived: return tickKey
        case .added: return name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// The rules of one client's shopping list, with no view in them, for the reason
/// `MacroFields` is a value type: a rule in a view's `@State` cannot be tested.
///
/// The derived lines come from the kit's `ShoppingList.build`; this adds the
/// coach's own lines and notes, puts them in one order, and says what Clear
/// ticks, Remove, a client's removal and a restore do to them. Every read and
/// write is scoped to one client: one client's basket is never another's.
enum ClientShoppingList {

    // MARK: - Words (the six builds' shared wording)

    static let addPlaceholder = String(localized: "Add an item")
    static let notePlaceholder = String(localized: "Add a note")
    static let addIngredientsTitle = String(localized: "Add ingredients to the list")
    static let noClientsLine = String(localized: "Add a client first.")
    static let clearTicksFootnote = String(localized: "Ticked items you added are removed.")
    static let shareTitle = String(localized: "Shopping list")

    static func addedMessage(_ count: Int) -> String {
        String(localized: "Added \(count) items to the list")
    }

    // MARK: - Reading

    /// The tick key of an added line. Lowercase, as every build writes it.
    static func tickKey(_ id: UUID) -> String { "added:" + id.uuidString.lowercased() }

    static func isAddedTick(_ key: String) -> Bool { key.hasPrefix("added:") }

    /// The client's list as it is shown, shared and printed: derived and added
    /// lines in one list, sorted by lowercased name; for equal names the derived
    /// line comes first, then added lines by when they were added.
    static func rows(derived: [ShoppingListLine], items: [ClientShoppingItem], notes: [ClientShoppingNote],
                     checks: [ClientShoppingCheck], clientID: String) -> [ShoppingRow] {
        let ticked = Set(checks.filter { $0.clientID == clientID }.map(\.itemKey))
        var noteByKey: [String: String] = [:]
        for note in notes where note.clientID == clientID && noteByKey[note.itemKey] == nil {
            noteByKey[note.itemKey] = note.text
        }

        let fromPlan = derived.map { line in
            ShoppingRow(source: .derived, tickKey: line.key, name: line.displayName,
                        amounts: line.amounts, unparsed: line.unparsed, note: noteByKey[line.key],
                        addedAt: nil, checked: ticked.contains(line.key), aisle: line.aisle)
        }
        let added = items.filter { $0.clientID == clientID }.map { item in
            let key = tickKey(item.id)
            return ShoppingRow(source: .added(item.id), tickKey: key, name: item.text, amounts: [:],
                               unparsed: [], note: item.note, addedAt: item.addedAt,
                               checked: ticked.contains(key),
                               aisle: ShoppingAisle.aisle(forAddedText: item.text))
        }
        return (fromPlan + added).sorted(by: inListOrder)
    }

    private static func inListOrder(_ a: ShoppingRow, _ b: ShoppingRow) -> Bool {
        if a.sortName != b.sortName { return a.sortName < b.sortName }
        switch (a.addedAt, b.addedAt) {
        case (nil, nil): return a.tickKey < b.tickKey
        case (nil, _): return true
        case (_, nil): return false
        case let (x?, y?): return x != y ? x < y : a.tickKey < b.tickKey
        }
    }

    /// The `@AppStorage` key for "Group by aisle": per device, on by default,
    /// never in a backup. The same spelling LIFT iPhone uses.
    static let groupByAisleKey = "shoppingGroupByAisle"
    static let groupByAisleTitle = String(localized: "Group by aisle")

    /// The list as it is drawn, shared and printed. Grouped: one section per
    /// aisle that has a line, in the kit's aisle order, each keeping the list's
    /// own order within it -- so a derived line still comes before an added
    /// line of the same name, and a note stays with its line. Not grouped: one
    /// section with no heading, exactly the list as it was before aisles.
    static func sections(_ rows: [ShoppingRow], grouped: Bool) -> [(aisle: ShoppingAisle?, rows: [ShoppingRow])] {
        guard grouped else { return rows.isEmpty ? [] : [(nil, rows)] }
        return ShoppingAisle.grouped(rows, by: \.aisle).map { (aisle: $0.aisle, rows: $0.items) }
    }

    /// Share and Print: the kit's `ShoppingListText`, following the switch --
    /// headed by aisle when grouped, flat when not -- in the order the screen
    /// shows. Notes are in it; nothing here ever reaches the plan link.
    static func text(_ rows: [ShoppingRow], grouped: Bool = false) -> String {
        ShoppingListText.text(sections(rows, grouped: grouped).map { section in
            ShoppingListText.Section(aisle: section.aisle?.title, lines: section.rows.map {
                ShoppingListText.Line(name: $0.name, amounts: $0.amounts, unparsed: $0.unparsed,
                                      checked: $0.checked, note: $0.note)
            })
        }, grouped: grouped)
    }

    /// The plan's lines for these meals: the kit's `ShoppingList.build`.
    ///
    /// A count read back from the store is the kit's to recognise: the count
    /// unit `"\u{0000}count"` does not survive SwiftData's SQLite store, and
    /// since LiftKit 1.20.0 the kit reads that empty unit as a count itself
    /// (`IngredientParser.isCount`), so Coach no longer repairs it here.
    static func planLines(from meals: [PlannedMeal], recipes: [UUID: Recipe]) -> [ShoppingListLine] {
        ShoppingList.build(from: meals, recipes: recipes)
    }

    /// What "Add ingredients to the list" adds for a recipe at a number of
    /// servings: one line per line of the kit's `ShoppingList.build(recipe:
    /// servings:)`, the aggregate the plan's list goes through, so the two
    /// cannot disagree.
    static func ingredientTexts(of recipe: Recipe, servings: Double) -> [String] {
        ShoppingList.build(recipe: recipe, servings: servings).map(ShoppingList.addedItemText)
    }

    // MARK: - Add all to the list (a tag's recipes at once)

    static let addAllTitle = String(localized: "Add all to the list")
    static let noIngredientsLine = String(localized: "No ingredients")

    /// "Thanksgiving · 5 recipes", under the sheet's title.
    static func addAllSubtitle(tag: String, count: Int) -> String {
        "\(tag) · " + String(localized: "\(count) recipes")
    }

    /// What "Add all to the list" adds: the recipes shown, each at its own
    /// servings, as **one** set of lines through the kit's
    /// `ShoppingList.build(portions:)` -- the aggregate the plan's list and
    /// "Add ingredients" use -- so a recipe here gives exactly the lines it
    /// would there, and two recipes needing onions give one onion line.
    static func addAllTexts(_ portions: [(recipe: Recipe, servings: Double)]) -> [String] {
        ShoppingList.build(portions: portions).map(ShoppingList.addedItemText)
    }

    // MARK: - Writing (the caller saves)

    /// Adds a typed line. An empty field adds nothing.
    @discardableResult
    static func add(_ text: String, clientID: String, at date: Date = .now,
                    in context: ModelContext) -> ClientShoppingItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !clientID.isEmpty else { return nil }
        let item = ClientShoppingItem(clientID: clientID, text: trimmed, addedAt: date)
        context.insert(item)
        return item
    }

    /// Adds a recipe's ingredients for one client, and returns how many lines
    /// went in. Adding the same recipe twice adds them twice: the list never
    /// merges added lines (spec decision 4).
    @discardableResult
    static func addIngredients(of recipe: Recipe, servings: Double, clientID: String,
                               at date: Date = .now, in context: ModelContext) -> Int {
        guard !clientID.isEmpty else { return 0 }
        var count = 0
        for text in ingredientTexts(of: recipe, servings: servings) {
            if add(text, clientID: clientID, at: date, in: context) != nil { count += 1 }
        }
        return count
    }

    /// Adds the aggregate of several recipes for one client, as added lines,
    /// and returns how many went in. Like "Add ingredients", the lines never
    /// merge with what the list already holds.
    @discardableResult
    static func addAll(_ portions: [(recipe: Recipe, servings: Double)], clientID: String,
                       at date: Date = .now, in context: ModelContext) -> Int {
        guard !clientID.isEmpty else { return 0 }
        var count = 0
        for text in addAllTexts(portions) {
            if add(text, clientID: clientID, at: date, in: context) != nil { count += 1 }
        }
        return count
    }

    /// Ticks or unticks a line for its client.
    static func toggle(_ row: ShoppingRow, clientID: String, in context: ModelContext) {
        ClientShoppingCheck.toggle(key: row.tickKey, clientID: clientID,
                                   in: checks(for: clientID, in: context), context: context)
    }

    /// Writes a note. On an added line it is part of the item; on a derived line
    /// it is keyed by the line's key. Empty removes it.
    static func setNote(_ text: String, on row: ShoppingRow, clientID: String, in context: ModelContext) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = row.addedID {
            guard let item = item(id, clientID: clientID, in: context) else { return }
            item.note = trimmed.isEmpty ? nil : trimmed
            return
        }
        let key = row.tickKey
        let existing = (try? context.fetch(FetchDescriptor<ClientShoppingNote>(
            predicate: #Predicate { $0.clientID == clientID && $0.itemKey == key }))) ?? []
        if trimmed.isEmpty {
            for note in existing { context.delete(note) }
        } else if let first = existing.first {
            first.text = trimmed
            for extra in existing.dropFirst() { context.delete(extra) }
        } else {
            context.insert(ClientShoppingNote(clientID: clientID, itemKey: key, text: trimmed))
        }
    }

    /// Removes an added line and its tick.
    static func remove(_ id: UUID, clientID: String, in context: ModelContext) {
        if let item = item(id, clientID: clientID, in: context) { context.delete(item) }
        let key = tickKey(id)
        for check in checks(for: clientID, in: context) where check.itemKey == key {
            context.delete(check)
        }
    }

    /// "Clear ticks" for one client: unticks every line, and deletes the added
    /// lines that were ticked -- they are bought, and there is nothing to come
    /// back to. Derived lines are only unticked, because the plan makes them.
    /// Another client's list is untouched.
    static func clearTicks(clientID: String, in context: ModelContext) {
        let ticks = checks(for: clientID, in: context)
        let ticked = Set(ticks.map(\.itemKey))
        for item in items(for: clientID, in: context) where ticked.contains(tickKey(item.id)) {
            context.delete(item)
        }
        for check in ticks { context.delete(check) }
    }

    /// Everything a removed client's list held beyond their ticks, which
    /// `ClientRemoval` deletes itself. Inside the removal's one save.
    static func removeAll(clientID: String, in context: ModelContext) {
        for item in items(for: clientID, in: context) { context.delete(item) }
        for note in notes(for: clientID, in: context) { context.delete(note) }
    }

    /// After a restore has replaced the roster: items, notes and `added:` ticks
    /// whose client is not on the device go. Derived ticks are left as the
    /// restore always left them.
    static func sweep(keeping clientIDs: Set<String>, in context: ModelContext) throws {
        for item in try context.fetch(FetchDescriptor<ClientShoppingItem>())
        where !clientIDs.contains(item.clientID) {
            context.delete(item)
        }
        for note in try context.fetch(FetchDescriptor<ClientShoppingNote>())
        where !clientIDs.contains(note.clientID) {
            context.delete(note)
        }
        for check in try context.fetch(FetchDescriptor<ClientShoppingCheck>())
        where isAddedTick(check.itemKey) && !clientIDs.contains(check.clientID) {
            context.delete(check)
        }
    }

    // MARK: - Fetching one client's rows

    static func items(for clientID: String, in context: ModelContext) -> [ClientShoppingItem] {
        (try? context.fetch(FetchDescriptor<ClientShoppingItem>(
            predicate: #Predicate { $0.clientID == clientID }))) ?? []
    }

    static func notes(for clientID: String, in context: ModelContext) -> [ClientShoppingNote] {
        (try? context.fetch(FetchDescriptor<ClientShoppingNote>(
            predicate: #Predicate { $0.clientID == clientID }))) ?? []
    }

    private static func checks(for clientID: String, in context: ModelContext) -> [ClientShoppingCheck] {
        (try? context.fetch(FetchDescriptor<ClientShoppingCheck>(
            predicate: #Predicate { $0.clientID == clientID }))) ?? []
    }

    private static func item(_ id: UUID, clientID: String, in context: ModelContext) -> ClientShoppingItem? {
        items(for: clientID, in: context).first { $0.id == id }
    }
}
