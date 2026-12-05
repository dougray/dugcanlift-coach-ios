import SwiftUI
import SwiftData
import PhotosUI
import ImageIO
import LiftCore
import LiftPhotoText

/// Import a recipe by pasting the text of one — a social caption, an email, a
/// card retyped.
///
/// The fourth import, and the only one that reads prose. `RecipeLinkImportView`
/// can be a *review* screen because JSON-LD is labelled: the publisher already
/// said which strings are ingredients. A caption is not labelled, so this is an
/// **editor**. `LiftCore.CaptionRecipe` proposes a split and the coach corrects
/// it before anything is saved.
///
/// That is the whole safety argument for the screen. A wrong split costs an
/// edit, never a number: quantities are still `IngredientParser`'s job, on
/// save, from the text finally approved here.
///
/// Two plain text boxes rather than a per-line Ingredient/Step picker. The
/// picker is a day of UI to solve what cut-and-paste solves, and the boxes
/// match the rule `WebLibraryImporter` already follows — the raw text is the
/// contract, and reparsing it on save is how that stays true.
///
/// Macros work exactly as they do for a page that published none: nothing is
/// stated, so `LinkImportMacros` costs the ingredients and records how much of
/// the dish that covered. The rule needed no change to accept this source.
///
/// **What a coach sends on is someone else's writing.** A creator's method is
/// their prose, and `PlanLinkEncoder.planRecipe` has no field to say whose —
/// the same wire-format gap `RecipeCatalogView` records for CC BY-SA. Adding a
/// pasted recipe to the library is unaffected; sending one onward is the open
/// question.
struct RecipePasteImportView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var pasted = ""
    @State private var parsed: ParsedCaption?

    @State private var name = ""
    @State private var ingredientsText = ""
    @State private var methodText = ""
    @State private var servings: Double = 1
    @State private var yieldWasStated = false

    @State private var note = ""
    @State private var busy = false

    /// Opened from "Import from a photo": the picker comes up at once.
    let startWithPhotos: Bool
    @State private var photo = PhotoImport()
    @State private var choosingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var openedPicker = false

    init(startWithPhotos: Bool = false) {
        self.startWithPhotos = startWithPhotos
    }

    var body: some View {
        NavigationStack {
            Form {
                if parsed == nil { entry } else { editor }
            }
            .navigationTitle(parsed != nil ? String(localized: "Check it over")
                             : startWithPhotos ? PhotoImport.title : String(localized: "Paste a recipe"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if parsed != nil {
                        Button("Save") { Task { await save() } }
                            .disabled(busy || !canSave)
                    }
                }
            }
            // No permission string: the system picker runs out of process and
            // hands over only the pictures chosen. No camera button.
            .photosPicker(isPresented: $choosingPhotos, selection: $photoItems,
                          maxSelectionCount: PhotoRecipeText.maxPictures,
                          selectionBehavior: .ordered, matching: .images)
            .onChange(of: photoItems) { _, items in readPhotos(items) }
            .onAppear {
                guard startWithPhotos, !openedPicker else { return }
                openedPicker = true
                choosingPhotos = true
            }
        }
    }

    // MARK: - Entry

    private var entry: some View {
        Section {
            TextEditor(text: $pasted)
                .frame(minHeight: 180)
                .font(.callout)
                .foregroundStyle(Theme.textPrimary)

            // `PasteButton`, not a plain Button reading `UIPasteboard.general`.
            // Reading the pasteboard in code raises iOS's "Allow Paste?" alert
            // every single time; tapping the system button *is* the consent,
            // so the coach gets one tap instead of two and no alert at all.
            PasteButton(payloadType: String.self) { strings in
                guard let text = strings.first, !text.isEmpty else { return }
                pasted = text
            }
            .labelStyle(.titleAndIcon)
            .tint(Theme.accentText)

            Button {
                choosingPhotos = true
            } label: {
                Label(PhotoImport.title, systemImage: "text.viewfinder")
            }
            .tint(Theme.accentText)
            .disabled(!photo.canPick)

            if let photoNote = photo.note {
                HStack(spacing: 8) {
                    if photo.isReading { ProgressView() }
                    Text(photoNote).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }

            Button("Read it") { read() }
                .tint(Theme.accentText)
                .disabled(photo.isReading || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } footer: {
            // Says plainly where this works, because sharing from Safari is the
            // better way in whenever a page has a recipe card and the coach
            // should not paste a URL in here and wonder why it read as one
            // ingredient.
            Text("For a recipe written out as text — a video caption, an email, a handwritten card. No connection needed. A recipe website's address will not work here. Use Send recipes from your browser for a website instead.")
                .font(.caption)
        }
    }

    // MARK: - Editor

    @ViewBuilder
    private var editor: some View {
        Section("Recipe") {
            TextField("Name", text: $name)
                .foregroundStyle(Theme.textPrimary)
            Stepper(value: $servings, in: 1...48, step: 1) {
                Text(CookFormat.servingsLabel(servings)).foregroundStyle(Theme.textPrimary)
            }
            if !yieldWasStated {
                // The same rule the Safari import follows: a
                // guessed yield silently divides every macro by a number
                // nobody chose.
                Text("The text didn't say how many this serves. Set it before saving.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }

        Section {
            TextEditor(text: $ingredientsText)
                .frame(minHeight: 150)
                .font(.callout)
                .foregroundStyle(Theme.textPrimary)
        } header: {
            Text("Ingredients (\(ingredientCount))")
        } footer: {
            Text(splitAdvice).font(.caption)
        }

        Section {
            TextEditor(text: $methodText)
                .frame(minHeight: 110)
                .font(.callout)
                .foregroundStyle(Theme.textPrimary)
        } header: {
            Text("Method")
        } footer: {
            Text("One step per line. Optional.").font(.caption)
        }

        Section("Macros") {
            Text("The text states none. The ingredients will be costed against the food database on save, and the recipe will record how much of the dish that covered.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }

        Section {
            Button("Start over") { reset() }
                .tint(Theme.accentText)
        }
    }

    /// What to say about the split, which is the one thing the coach has to
    /// check and the one thing the parser is honest about not knowing.
    private var splitAdvice: String {
        switch parsed?.split {
        case .labelled:
            return String(localized: "One per line. Split on the headings in the text — check it read them right.")
        case .inferred:
            return String(localized: "One per line. The text labeled one section and this worked out the rest, so check the division before saving.")
        case .unsorted, .none:
            return String(localized: "One per line. The text had no headings, so everything landed here — cut any method steps out and paste them below.")
        }
    }

    private var ingredientCount: Int { CaptionRecipe.lines(from: ingredientsText).count }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ingredientCount > 0
    }

    // MARK: - Reading a photo

    /// Reads the chosen pictures on the device, in the order they were picked,
    /// and puts their text in the box. The pictures are held only for the
    /// read: the picker's items are let go as soon as it returns.
    private func readPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photo.picked(count: items.count)
        guard photo.isReading else { return }
        Task { @MainActor in
            var images: [(CGImage, CGImagePropertyOrientation)] = []
            for item in items.prefix(PhotoRecipeText.maxPictures) {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = Self.image(from: data) {
                    images.append(image)
                }
            }
            let text = (try? await VisionRecipeReader.text(from: images)) ?? ""
            photo.finished(text: text)
            if let box = photo.boxText { pasted = box }
            note = ""
            photoItems = []
        }
    }

    /// A picked picture as Vision reads it: decoded once, at most 4096 px on
    /// its long side, with its EXIF orientation passed along rather than
    /// applied, so a sideways camera photo reads upright. Not the kit's
    /// `VisionRecipeReader.image(from:)`, which decodes at full size: four
    /// 48-megapixel photos held at once is most of a phone's memory.
    static func image(from data: Data) -> (CGImage, CGImagePropertyOrientation)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (properties?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailWithTransform: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return (image, CGImagePropertyOrientation(rawValue: raw) ?? .up)
    }

    // MARK: - Reading

    private func read() {
        let found = CaptionRecipe.parse(pasted)
        guard !found.isEmpty else {
            note = String(localized: "Nothing in that reads as a recipe. Paste the ingredients and steps as text.")
            return
        }

        name = found.name ?? ""
        ingredientsText = found.ingredientLines.joined(separator: "\n")
        methodText = found.steps.joined(separator: "\n")
        servings = found.servings ?? 1
        yieldWasStated = found.servings != nil
        note = ""
        parsed = found
    }

    private func reset() {
        parsed = nil
        name = ""
        ingredientsText = ""
        methodText = ""
        servings = 1
        note = ""
    }

    // MARK: - Save

    /// Writes what the coach approved, costing the ingredients as it goes.
    ///
    /// The boxes are reparsed here rather than tracked as arrays while they
    /// were edited: the text is the contract, and reading it back once at the
    /// end is what keeps an edit and a parse from disagreeing.
    ///
    /// `busy` guards the whole await for the reason `RecipeLinkImportView`'s
    /// `take` does — a second tap during a slow costing pass inserts twice.
    private func save() async {
        guard !busy, let parsed else { return }
        busy = true
        defer { busy = false }

        let ingredientLines = CaptionRecipe.lines(from: ingredientsText)
        let steps = CaptionRecipe.lines(from: methodText)
        guard !ingredientLines.isEmpty else { return }

        let imported = parsed.imported(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            ingredientLines: ingredientLines,
            steps: steps,
            servings: servings)

        // No source URL: a caption has no address, and inventing one would put
        // a link in the recipe that goes nowhere.
        let (recipe, ingredients) = imported.makeRecipe(sourceURL: nil)
        context.insert(recipe)
        for ingredient in ingredients {
            ingredient.recipe = recipe
            context.insert(ingredient)
        }

        note = String(localized: "Costing the ingredients\u{2026}")
        let costed = await RecipeCosting.cost(lines: ingredientLines,
                                             lookup: RecipeCosting.databaseLookup)

        // The same decision the Safari import makes, unchanged: a pasted recipe
        // states no macros, so this is always the costing branch.
        let outcome = LinkImportMacros.resolve(imported: imported,
                                               servings: servings,
                                               costed: costed)
        recipe.nutritionPerServing = outcome.nutritionPerServing
        recipe.nutritionIsEstimated = outcome.isEstimated
        recipe.sourceTranscript = outcome.transcript

        try? context.save()
        dismiss()
    }
}
