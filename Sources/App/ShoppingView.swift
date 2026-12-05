import SwiftUI
import SwiftData
import LiftCore

/// One client's shopping list: what the week that was planned needs, and
/// whatever the coach wrote on it.
///
/// The planned lines are derived from the planned meals and never stored. The
/// coach's own lines (`ClientShoppingItem`), the notes on planned lines
/// (`ClientShoppingNote`) and the ticks (`ClientShoppingCheck`) are stored, each
/// keyed by client, so re-deriving the list loses nothing and one client's
/// basket never shows in another's. The rules are `ClientShoppingList`, where
/// they are tested; this is the screen.
struct ShoppingView: View {
    @Environment(\.modelContext) private var context
    @Query private var meals: [PlannedMeal]
    @Query private var recipes: [Recipe]
    @Query private var checks: [ClientShoppingCheck]
    @Query private var items: [ClientShoppingItem]
    @Query private var notes: [ClientShoppingNote]
    @Query(sort: \Client.name) private var clients: [Client]

    @Binding var clientID: String
    @Binding var weekStart: String

    @AppStorage("cookPlanOwners") private var ownersData = Data()
    /// "Group by aisle": on by default, per device, never in a backup. It
    /// changes where a line is drawn and how Share and Print head it, and no
    /// number, tick or amount.
    @AppStorage(ClientShoppingList.groupByAisleKey) private var groupByAisle = true

    @State private var newItem = ""
    @FocusState private var addFocused: Bool
    /// The line whose note is open for typing, and what is typed so far.
    @State private var editingNote: ShoppingRow?
    @State private var noteDraft = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        // Computed once per body pass: `lines` re-derives the whole plan list.
        let rows = hasClient ? ClientShoppingList.rows(derived: lines, items: items, notes: notes,
                                                       checks: checks, clientID: clientID) : []
        let derivedCount = rows.filter { $0.source == .derived }.count
        return AdaptiveScrollPage { width in
            // Two columns at most: a shopping list is read down, and three
            // narrow ones read as a table rather than a list.
            let columns = AdaptiveLayout.columns(for: width, maxColumns: 2)

            PlanClientCard(clientID: $clientID, weekStart: $weekStart,
                           clients: clients, wide: columns > 1)

            if !hasClient {
                LiftCard(title: String(localized: "Shopping")) {
                    Text(clients.isEmpty
                         ? "No clients yet. A list is made for one person, so add a client first."
                         : "A list is made for one person. Choose the client you are shopping for.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                LiftCard(title: String(localized: "Shopping")) {
                    Text(intro(derivedCount: derivedCount))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }

                addField

                if !rows.isEmpty {
                    Toggle(ClientShoppingList.groupByAisleTitle, isOn: $groupByAisle)
                        .foregroundStyle(Theme.textPrimary)
                        .tint(Theme.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .liftCardBackground()
                        .frame(maxWidth: AdaptiveLayout.readableWidth)
                    ForEach(ClientShoppingList.sections(rows, grouped: groupByAisle), id: \.aisle) { section in
                        if let aisle = section.aisle {
                            Text(aisle.title)
                                .font(Theme.cardTitle)
                                .foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        AdaptiveGrid(section.rows, columns: columns) { row in
                            itemRow(row)
                        }
                    }
                    listActions(rows)
                }

                // This client's ticks only -- another client's basket is not
                // this one's to clear.
                if !ClientShoppingCheck.checks(for: clientID, in: checks).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Clear ticks") {
                            ClientShoppingList.clearTicks(clientID: clientID, in: context)
                            try? context.save()
                        }
                        .tint(Theme.accentText)
                        Text(ClientShoppingList.clearTicksFootnote)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .coachScreen()
        .background(Theme.background)
        // A note being typed is kept when the field loses focus, as Done
        // keeps it, rather than thrown away by a tap elsewhere.
        .onChange(of: noteFocused) { _, focused in
            if !focused, editingNote != nil { commitNote() }
        }
        .onChange(of: clientID) { editingNote = nil }
    }

    private func intro(derivedCount: Int) -> String {
        if derivedCount == 0 {
            return String(localized: "Nothing is planned for \(clientName)'s week. Anything you add stays on this list until you remove it.")
        }
        return String(localized: "What \(clientName) needs for the week you planned, which goes with the plan link. Items and notes you add stay on this device: Share sends the whole list.")
    }

    // MARK: - Adding

    private var addField: some View {
        HStack(spacing: 8) {
            TextField(ClientShoppingList.addPlaceholder, text: $newItem)
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(addTyped)
            Button("Add", action: addTyped)
                .tint(Theme.accentText)
                .disabled(newItem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .minimumHitTarget()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .liftCardBackground()
        .frame(maxWidth: AdaptiveLayout.readableWidth)
    }

    private func addTyped() {
        guard ClientShoppingList.add(newItem, clientID: clientID, in: context) != nil else { return }
        try? context.save()
        newItem = ""
        // Kept in the field, so a coach can type the next one straight away.
        addFocused = true
    }

    // MARK: - A line

    @ViewBuilder
    private func itemRow(_ row: ShoppingRow) -> some View {
        let card = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                tickButton(row)
                Button("Note") { startNote(row) }
                    .font(Theme.detail)
                    .tint(Theme.accentText)
                    .minimumHitTarget()
                    .accessibilityLabel("Note on \(row.name)")
            }
            if editingNote?.id == row.id {
                HStack(spacing: 8) {
                    TextField(ClientShoppingList.notePlaceholder, text: $noteDraft)
                        .focused($noteFocused)
                        .submitLabel(.done)
                        .onSubmit(commitNote)
                        .task { noteFocused = true }
                    Button("Done", action: commitNote)
                        .tint(Theme.accentText)
                        .minimumHitTarget()
                }
                .padding(.leading, 30)
                .padding(.bottom, 4)
            }
        }
        .fillsGridCell()
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 4)
        .liftCardBackground()

        if let id = row.addedID {
            card
                .contextMenu {
                    Button("Note") { startNote(row) }
                    Button("Remove", role: .destructive) { remove(id) }
                }
                .swipeToRemove { remove(id) }
        } else {
            card
        }
    }

    private func tickButton(_ row: ShoppingRow) -> some View {
        Button {
            ClientShoppingList.toggle(row, clientID: clientID, in: context)
            try? context.save()
        } label: {
            HStack(alignment: .top) {
                Image(systemName: row.checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .foregroundStyle(Theme.textPrimary)
                        .strikethrough(row.checked)
                    if !row.amounts.isEmpty {
                        Text(Self.amountsText(row.amounts))
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    // Ingredients that never parsed. Shown verbatim
                    // so nothing silently drops off the list.
                    ForEach(row.unparsed, id: \.self) { raw in
                        Text(raw)
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let note = row.note, editingNote?.id != row.id {
                        Text(note)
                            .font(Theme.detail.italic())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Road Picks' pattern: the tick is spoken, not just drawn. The
        // strikethrough and the filled circle were visual only.
        .accessibilityElement(children: .combine)
        .accessibilityValue(row.checked ? "Ticked" : "Not ticked")
        .accessibilityHint(row.checked ? "Untick" : "Tick off")
    }

    private func startNote(_ row: ShoppingRow) {
        if editingNote != nil { commitNote() }
        noteDraft = row.note ?? ""
        editingNote = row
    }

    /// Writes the open note; an empty one removes it.
    private func commitNote() {
        guard let row = editingNote else { return }
        editingNote = nil
        ClientShoppingList.setNote(noteDraft, on: row, clientID: clientID, in: context)
        try? context.save()
        noteDraft = ""
    }

    private func remove(_ id: UUID) {
        if editingNote?.addedID == id { editingNote = nil }
        ClientShoppingList.remove(id, clientID: clientID, in: context)
        try? context.save()
    }

    // MARK: - Share and Print

    /// The list as plain text, exactly as the screen shows it -- headed by
    /// aisle when "Group by aisle" is on. Neither is a send, and neither
    /// records anything.
    private func listActions(_ rows: [ShoppingRow]) -> some View {
        let text = ClientShoppingList.text(rows, grouped: groupByAisle)
        return HStack(spacing: 24) {
            ShareLink(item: text) { Text("Share") }
                .accessibilityLabel("Share \(clientName)'s shopping list")
            Button("Print") {
                TextPrinting.present(title: String(localized: "Shopping list for \(clientName)"), text: text)
            }
            .accessibilityLabel("Print \(clientName)'s shopping list")
            Spacer(minLength: 0)
        }
        .tint(Theme.accentText)
    }

    /// The kit's one shopping amount formatter, which Share and Print and the
    /// other five builds use too: two decimals at most, half-up on the shortest
    /// decimal, so a third of 1250 g reads "416.67 g" where `%g` gave
    /// "416.667 g". Display only; nothing here is parsed back.
    static func amountsText(_ amounts: [String: Double]) -> String {
        ShoppingAmountFormat.label(amounts)
    }

    // MARK: - Reading

    private var hasClient: Bool {
        !clientID.isEmpty && clients.contains { $0.id == clientID }
    }

    private var owners: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: ownersData)) ?? [:]
    }

    private var lines: [ShoppingListLine] {
        let days = PlanWeek(startDayKey: weekStart).days
        let mapping = owners
        let mine = meals.filter {
            days.contains($0.dayKey) && mapping[$0.id.uuidString] == clientID
        }
        let byID = Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })
        return ClientShoppingList.planLines(from: mine, recipes: byID)
    }

    private var clientName: String {
        clients.first { $0.id == clientID }?.name ?? String(localized: "this client")
    }
}
