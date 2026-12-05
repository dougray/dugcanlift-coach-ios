import SwiftUI
import UIKit
import LiftCore

/// Cook mode: one recipe, one step at a time, in large type, with the screen
/// held on.
///
/// The rules -- blank steps dropped, "Step 3 of 8", Next stopping at the last
/// step, the servings stepper and the scaled ingredient lines -- are the kit's
/// `CookMode`, shared by all six Cook builds and tested there. This is the
/// screen. A coach reading a recipe aloud to a client, or cooking one to try
/// it, is the use; nothing here writes to the recipe or sends anything.
///
/// **The screen is held directly.** Coach has no other screen hold (no live
/// session, no recording), so unlike LIFT iPhone there is no `ScreenHold` to
/// share an owner with: this view sets `isIdleTimerDisabled` while it is open
/// and the app is active, and clears it on close and whenever the app leaves
/// the foreground. `holdsScreen` is that rule, testable without a view.
struct CookModeView: View {
    let recipe: Recipe
    /// The no-steps state's Edit button: close Cook mode and open the editor.
    var onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var mode: CookMode
    @State private var showingIngredients = false

    init(recipe: Recipe, onEdit: @escaping () -> Void) {
        self.recipe = recipe
        self.onEdit = onEdit
        _mode = State(initialValue: CookMode(steps: recipe.steps, recipeServings: recipe.servings))
    }

    // MARK: - Words (approved 2026-11-30; every build says the same)

    static let cookTitle = String(localized: "Cook")
    static let backTitle = String(localized: "Back")
    static let nextTitle = String(localized: "Next")
    static let ingredientsTitle = String(localized: "Ingredients")
    static let editTitle = String(localized: "Edit")
    static let doneTitle = String(localized: "Done")

    /// Whether Cook mode holds the screen on: while it is open and the app is
    /// in the foreground, and never otherwise.
    static func holdsScreen(open: Bool, phase: ScenePhase) -> Bool {
        open && phase == .active
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if mode.hasSteps {
                steps
                controls
            } else {
                noSteps
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .onAppear { hold(Self.holdsScreen(open: true, phase: scenePhase)) }
        .onDisappear { hold(false) }
        .onChange(of: scenePhase) { _, phase in hold(Self.holdsScreen(open: true, phase: phase)) }
        .sheet(isPresented: $showingIngredients) {
            ingredientsSheet.liftAppearance()
        }
    }

    private func hold(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if mode.hasSteps {
                    Text(mode.stepLabel)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Button(Self.ingredientsTitle) { showingIngredients = true }
                .minimumHitTarget()
            Button(Self.doneTitle) { dismiss() }
                .fontWeight(.semibold)
                .minimumHitTarget()
        }
        .tint(Theme.accentText)
        .padding()
        .clearsWindowControls()
    }

    // MARK: - Steps

    /// A page per step, swiped or stepped with Back and Next. A long step
    /// scrolls inside its own page rather than being cut off.
    private var steps: some View {
        TabView(selection: Binding(get: { mode.index }, set: { mode.go(to: $0) })) {
            ForEach(Array(mode.steps.enumerated()), id: \.offset) { index, text in
                ScrollView {
                    Text(text)
                        .font(.system(.title, design: .default).weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.vertical, 24)
                        .textSelection(.enabled)
                }
                .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .animation(.default, value: mode.index)
    }

    private var controls: some View {
        HStack(spacing: 16) {
            Button {
                mode.back()
            } label: {
                Label(Self.backTitle, systemImage: "chevron.left")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(!mode.canGoBack)

            Button {
                mode.next()
            } label: {
                Label(Self.nextTitle, systemImage: "chevron.right")
                    .labelStyle(TrailingIconLabelStyle())
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!mode.canGoNext)
        }
        .font(.headline)
        .tint(Theme.accent)
        .frame(maxWidth: AdaptiveLayout.readableWidth)
        .padding()
    }

    private var noSteps: some View {
        VStack(spacing: 16) {
            Spacer()
            Text(CookMode.noSteps)
                .font(.title3)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            Button(Self.editTitle, action: onEdit)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity)
    }

    // MARK: - Ingredients

    private var ingredientsSheet: some View {
        NavigationStack {
            List {
                Section {
                    // By one, through the kit's own step, which holds the
                    // floor of one serving.
                    Stepper(onIncrement: { mode.stepServings(by: 1) },
                            onDecrement: { mode.stepServings(by: -1) }) {
                        Text(CookFormat.servingsLabel(mode.servings))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
                Section {
                    ForEach(Array(mode.ingredientLines(orderedIngredients).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.body)
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
            .navigationTitle(Self.ingredientsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Self.doneTitle) { showingIngredients = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var orderedIngredients: [RecipeIngredient] {
        (recipe.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
    }
}

/// "Next ›": the chevron after the word, the way a forward button reads.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
    }
}
