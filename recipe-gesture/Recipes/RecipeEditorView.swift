import SwiftUI

enum RecipeEditorMode {
    case create
    case edit(Recipe)
    /// Start from a copy of an existing recipe (e.g. a sample) and save it as a new one.
    case duplicate(Recipe)
}

/// Form for writing a new recipe or changing one of the user's own recipes.
struct RecipeEditorView: View {
    let mode: RecipeEditorMode
    var onSaved: (Recipe) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @Environment(RecipeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draft: RecipeDraft
    @State private var showsProblems = false
    @State private var errorMessage: String?
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    private let initialDraft: RecipeDraft

    init(mode: RecipeEditorMode, onSaved: @escaping (Recipe) -> Void = { _ in }, onDeleted: @escaping () -> Void = {}) {
        self.mode = mode
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        let draft: RecipeDraft
        switch mode {
        case .create:
            draft = RecipeDraft()
        case .edit(let recipe):
            draft = RecipeDraft(recipe: recipe)
        case .duplicate(let recipe):
            var copy = RecipeDraft(recipe: recipe)
            copy.title = "\(recipe.title) (copy)"
            draft = copy
        }
        initialDraft = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showsProblems, !draft.problems.isEmpty {
                    Section {
                        ForEach(draft.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.red)
                        }
                    }
                }

                Section("Recipe") {
                    TextField("Title", text: $draft.title)
                        .font(.headline)
                    TextField("Short description (optional)", text: $draft.summary, axis: .vertical)
                        .lineLimit(1...3)
                    Stepper("Serves \(draft.servings)", value: $draft.servings, in: RecipeDraft.servingsRange)
                }

                ingredientsSection
                stepsSection

                if case .edit = mode {
                    Section {
                        Button("Delete recipe", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .bold()
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .confirmationDialog("Delete this recipe?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete recipe", role: .destructive, action: delete)
            } message: {
                Text("This can't be undone.")
            }
            .alert("Couldn't save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Sections

    private var ingredientsSection: some View {
        Section {
            ForEach($draft.ingredients) { $ingredient in
                TextField("e.g. 200 g flour", text: $ingredient.text)
            }
            .onDelete { draft.ingredients.remove(atOffsets: $0) }

            Button("Add ingredient", systemImage: "plus.circle.fill") {
                draft.addIngredient()
            }
        } header: {
            Text("Ingredients")
        } footer: {
            Text("Swipe left on a row to remove it. Empty rows are ignored.")
        }
    }

    private var stepsSection: some View {
        Section {
            ForEach($draft.steps) { $step in
                let index = draft.steps.firstIndex { $0.id == step.id } ?? 0
                StepEditorRow(number: index + 1, step: $step)
                    .contextMenu {
                        Button("Move up", systemImage: "arrow.up") { draft.moveStep(at: index, by: -1) }
                            .disabled(index == 0)
                        Button("Move down", systemImage: "arrow.down") { draft.moveStep(at: index, by: 1) }
                            .disabled(index == draft.steps.count - 1)
                        Button("Delete step", systemImage: "trash", role: .destructive) {
                            draft.steps.remove(at: index)
                        }
                    }
            }
            .onDelete { draft.steps.remove(atOffsets: $0) }

            Button("Add step", systemImage: "plus.circle.fill") {
                draft.addStep()
            }
        } header: {
            Text("Steps")
        } footer: {
            Text("Write one action per step, short enough to read from across the kitchen. Touch and hold a step to reorder it.")
        }
    }

    // MARK: - Actions

    private var navigationTitle: String {
        switch mode {
        case .create, .duplicate: return "New Recipe"
        case .edit: return "Edit Recipe"
        }
    }

    private var hasChanges: Bool { draft != initialDraft }

    private func cancel() {
        if hasChanges {
            isConfirmingDiscard = true
        } else {
            dismiss()
        }
    }

    private func save() {
        guard draft.problems.isEmpty else {
            withAnimation { showsProblems = true }
            return
        }
        let id: Recipe.ID
        if case .edit(let recipe) = mode {
            id = recipe.id
        } else {
            id = store.makeUserRecipeID()
        }
        let recipe = draft.makeRecipe(id: id)
        do {
            try store.save(recipe)
            onSaved(recipe)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() {
        guard case .edit(let recipe) = mode else { return }
        do {
            try store.delete(id: recipe.id)
            dismiss()
            onDeleted()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct StepEditorRow: View {
    let number: Int
    @Binding var step: RecipeDraft.Step

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Step \(number)")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            TextField("What to do", text: $step.text, axis: .vertical)
                .lineLimit(2...6)
            Toggle(isOn: $step.hasTimer.animation()) {
                Label("Timer", systemImage: "timer")
            }
            if step.hasTimer {
                Stepper("\(step.minutes) min", value: $step.minutes, in: 0...RecipeDraft.maxTimerMinutes)
                Stepper("\(step.seconds) sec", value: $step.seconds, in: 0...59, step: 5)
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    RecipeEditorView(mode: .create)
        .environment(RecipeStore(bundled: .success([]), userFileURL: URL.temporaryDirectory.appending(path: "preview.json")))
}
