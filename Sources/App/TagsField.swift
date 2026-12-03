import SwiftUI
import LiftCore

/// The recipe editor's tags, as a value with no view in it, for the reason
/// `MacroFields` is one: the editor holds this in `@State` and writes it to
/// `RecipeTagStore` on Done only, so Cancel changes nothing, and a test can
/// read every rule without a view.
struct TagsDraft: Equatable {
    private(set) var tags: [String]
    /// What is typed in "Add tag", never longer than `RecipeTagStore.editorLimit`.
    var typed = "" {
        didSet {
            if typed.count > RecipeTagStore.editorLimit {
                typed = String(typed.prefix(RecipeTagStore.editorLimit))
            }
        }
    }

    init(_ tags: [String] = []) {
        self.tags = RecipeTags.normalize(tags)
    }

    /// Adds what is typed (or a suggestion), through the kit's rule: a blank
    /// is nothing and a spelling already there ignoring case is not added
    /// again. Clears the field either way.
    mutating func add(_ text: String? = nil) {
        tags = RecipeTags.normalize(tags + [text ?? typed])
        typed = ""
    }

    mutating func remove(_ tag: String) {
        tags.removeAll { $0 == tag }
    }

    /// Tags already used on other recipes that contain what is typed, minus
    /// those on this one, in chip order.
    func suggestions(chips: [String]) -> [String] {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        return RecipeTags.suggestions(typed: text, existing: tags, chips: chips)
    }

    /// Done: the one write. Anything still typed in the field counts, as it
    /// would on a web form.
    func save(for id: UUID, in store: RecipeTagStore) {
        var finished = self
        finished.add()
        store.set(finished.tags, for: id)
    }
}

/// The Tags section of the recipe editor: the recipe's tags as chips with a
/// remove control, an "Add tag" field, and tags used elsewhere as suggestions.
struct TagsField: View {
    @Binding var draft: TagsDraft
    /// Every tag in the library, most-used first, for the suggestions.
    let chips: [String]

    var body: some View {
        Section(RecipeTagStore.tagsTitle) {
            if !draft.tags.isEmpty {
                WrappingStack(spacing: 8) {
                    ForEach(draft.tags, id: \.self) { tag in
                        Button {
                            draft.remove(tag)
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag)
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.accentMuted, in: Capsule())
                            .foregroundStyle(Theme.textPrimary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tag)
                        .accessibilityHint("Remove this tag")
                    }
                }
                .padding(.vertical, 4)
            }
            HStack {
                TextField(RecipeTagStore.addTagTitle, text: $draft.typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { draft.add() }
                Button(RecipeTagStore.addTagTitle) { draft.add() }
                    .tint(Theme.accentText)
                    .disabled(draft.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach(draft.suggestions(chips: chips), id: \.self) { tag in
                Button {
                    draft.add(tag)
                } label: {
                    Label(tag, systemImage: "plus")
                }
                .tint(Theme.accentText)
            }
        }
    }
}

/// Lays its children out in rows, wrapping to a new row when the next one does
/// not fit -- tag chips, which have no fixed count.
struct WrappingStack: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
