import SwiftUI
import SwiftData
import LiftCore

/// Cook → Dough: pizza and bread dough from baker's percentages and a piece
/// count. A calculator that never touches the library until Save as recipe.
///
/// The maths and every word it prints are the kit's (`DoughFormula`,
/// `DoughStyles`), pinned by the shared `dough-cases.json` all six Cook builds
/// check against; the input rules are `DoughForm`'s. This is the screen.
///
/// The form is owned by `CookView`, so moving to another Cook section and back
/// keeps it; nothing is stored beyond that.
struct DoughView: View {
    @Binding var form: DoughForm
    /// The recipe Save as recipe just wrote, for `CookView` to open.
    let onSaved: (Recipe) -> Void

    @Environment(\.modelContext) private var context

    /// The same preference as the recipe editor's "Weigh in", so a coach
    /// reads dough and dishes in one unit.
    @AppStorage("recipeWeightUnit") private var weightUnitRaw = ServingUnit.grams.rawValue
    private var unit: DoughUnit { DoughUnit(ServingUnit(rawValue: weightUnitRaw) ?? .grams) }

    @State private var weightText = ""
    @State private var percentText = DoughForm.PercentFields()
    /// What this view last wrote into each field. `onChange` fires on a
    /// programmatic write as well as on typing, and reading back a weight it
    /// had just rounded for display would unpick the diameter and move the
    /// dough -- the trap `MacroFields.userEdited` exists for. One-shot: the
    /// change a write causes is skipped once, then forgotten, so typing the
    /// same text back later is still read as typing.
    @State private var writtenWeight: String?
    @State private var writtenPercents: DoughForm.PercentFields?
    @State private var showingPercents = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case weight, water, salt, oil, sugar, yeast }

    var body: some View {
        AdaptiveScrollPage { width in
            if AdaptiveLayout.columns(for: width, maxColumns: 2) > 1 {
                Grid(alignment: .topLeading, horizontalSpacing: AdaptiveLayout.gutter) {
                    GridRow {
                        inputs
                        result
                    }
                }
            } else {
                inputs
                result
            }
        }
        .coachScreen()
        .background(Theme.background)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
                    .tint(Theme.accentText)
            }
        }
        .onAppear(perform: refreshFields)
        .onChange(of: weightUnitRaw) { refreshWeight() }
        .onChange(of: weightText) { _, typed in
            if typed == writtenWeight { writtenWeight = nil; return }
            form.typePieceWeight(typed, unit: unit)
        }
        .onChange(of: percentText) { _, typed in
            if typed == writtenPercents { writtenPercents = nil; return }
            form.typePercents(typed)
        }
        // A field left blank or holding junk shows what the table is using
        // once the coach moves on, rather than a number the dough is not.
        .onChange(of: focus) { old, _ in
            switch old {
            case .weight: refreshWeight()
            case .water, .salt, .oil, .sugar, .yeast: refreshPercents()
            case nil: break
            }
        }
    }

    // MARK: - Inputs

    private var inputs: some View {
        LiftCard(title: String(localized: "Dough")) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Worked out from baker's percentages: the flour is 100%, and every other ingredient is a share of its weight. Nothing is kept until you save it as a recipe.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)

                row("Style") {
                    Picker("Style", selection: Binding(
                        get: { form.style.id },
                        set: { id in
                            guard let style = DoughStyles.style(id: id) else { return }
                            form.pick(style: style)
                            refreshFields()
                        })) {
                        ForEach(DoughStyles.all) { Text($0.name).tag($0.id) }
                    }
                }

                Stepper(value: Binding(get: { form.input.pieces }, set: { form.setPieces($0) }),
                        in: DoughForm.pieces) {
                    HStack {
                        Text("Pieces").foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(verbatim: "\(form.input.pieces)")
                            .monospacedDigit()
                            .foregroundStyle(Theme.textPrimary)
                    }
                }

                if form.style.isPizza { diameters }

                pieceWeight

                row("Yeast") {
                    Picker("Yeast", selection: Binding(
                        get: { form.input.yeastType },
                        set: { form.pick(yeastType: $0); refreshPercents() })) {
                        ForEach(DoughYeastType.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                }

                row("Fermentation") {
                    Picker("Fermentation", selection: Binding(
                        get: { form.input.fermentation },
                        set: { form.pick(fermentation: $0); refreshPercents() })) {
                        ForEach(DoughFermentation.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                }

                DisclosureGroup("Edit percentages", isExpanded: $showingPercents) {
                    percentFields
                }
                .tint(Theme.accentText)
            }
            .fillsGridCell()
        }
    }

    /// Diameter is an offer, for the three pizza styles: a size sets the
    /// suggested piece weight, and typing a weight unpicks it.
    private var diameters: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diameter").foregroundStyle(Theme.textPrimary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DoughStyles.diameters, id: \.self) { inches in
                        LiftChip(label: "\(inches) in", isSelected: form.diameter == inches) {
                            form.pick(diameter: inches)
                            refreshWeight()
                        }
                    }
                }
            }
            Text("A size sets a suggested piece weight. You can change it.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var pieceWeight: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Piece weight").foregroundStyle(Theme.textPrimary)
                Spacer()
                TextField("249", text: $weightText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focus, equals: .weight)
                    .frame(maxWidth: 120)
                    .accessibilityLabel(unit == .ounces ? "Piece weight, ounces" : "Piece weight, grams")
                Text(unit.rawValue)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Picker("Weigh in", selection: $weightUnitRaw) {
                Text("Grams").tag(ServingUnit.grams.rawValue)
                Text("Ounces").tag(ServingUnit.ounces.rawValue)
            }
            .pickerStyle(.segmented)
        }
    }

    private var percentFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Each is a share of the flour's weight, which is 100%. A blank field counts as 0.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 4)
            percentField("Water %", text: $percentText.hydration, field: .water)
            percentField("Salt %", text: $percentText.salt, field: .salt)
            percentField("Olive oil %", text: $percentText.oil, field: .oil)
            percentField("Sugar %", text: $percentText.sugar, field: .sugar)
            percentField("Yeast %", text: $percentText.yeast, field: .yeast)
            if form.hasEditedPercents {
                Button("Use the style's percentages") {
                    form.useStylePercents()
                    refreshPercents()
                }
                .tint(Theme.accentText)
            }
        }
    }

    private func percentField(_ label: LocalizedStringKey, text: Binding<String>, field: Field) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.textPrimary)
            Spacer()
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focus, equals: field)
                .frame(maxWidth: 120)
                .accessibilityLabel(label)
        }
    }

    private func row<Control: View>(_ label: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.textPrimary)
            Spacer()
            control()
                .labelsHidden()
                .tint(Theme.accentText)
                // The choice on one line ("Instant dry yeast"); the short
                // label beside it is what gives way.
                .fixedSize()
        }
    }

    // MARK: - Result

    private var result: some View {
        let rows = DoughFormula.rows(form.input)
        let text = DoughFormula.text(form.input, unit: unit)
        let title = DoughFormula.recipeTitle(form.input, unit: unit)
        return LiftCard(title: title) {
            VStack(alignment: .leading, spacing: 12) {
                Text(DoughFormula.summary(form.input, unit: unit))
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text("Ingredient")
                        Text(unit == .ounces ? "Ounces" : "Grams").gridColumnAlignment(.trailing)
                        Text("Baker's %").gridColumnAlignment(.trailing)
                    }
                    .font(Theme.sectionLabel)
                    .foregroundStyle(Theme.textSecondary)
                    Divider().overlay(Theme.hairline)
                    ForEach(rows, id: \.name) { row in
                        GridRow {
                            Text(row.name)
                            Text(DoughFormula.amountText(row.grams, unit: unit, isYeast: row.isYeast))
                            Text(DoughFormula.percentText(row.percent, isYeast: row.isYeast))
                        }
                        .font(Theme.body)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    }
                }

                Text(form.input.fermentation.line)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)

                Spacer(minLength: 0)

                LiftButton(String(localized: "Save as recipe")) {
                    onSaved(DoughSave.recipe(from: form.input, unit: unit, context: context))
                }
                // Share and Print are not sends: nothing is recorded.
                HStack(spacing: 28) {
                    ShareLink(item: text) { Text("Share") }
                    Button("Print") { TextPrinting.present(title: title, text: text) }
                    Spacer(minLength: 0)
                }
                .tint(Theme.accentText)
            }
            .fillsGridCell()
        }
    }

    // MARK: - Writing the fields from the form

    private func refreshFields() {
        refreshWeight()
        refreshPercents()
    }

    private func refreshWeight() {
        let text = form.pieceWeightText(unit: unit)
        // No change, no `onChange`: recording it anyway would swallow the
        // coach's next edit that happens to land on this text.
        guard text != weightText else { return }
        writtenWeight = text
        weightText = text
    }

    private func refreshPercents() {
        let fields = form.percentFields()
        guard fields != percentText else { return }
        writtenPercents = fields
        percentText = fields
    }
}
