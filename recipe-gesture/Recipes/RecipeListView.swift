import SwiftUI

struct RecipeListView: View {
    @Environment(RecipeStore.self) private var store
    @State private var isShowingSettings = false
    @State private var isAddingRecipe = false
    @State private var deleteError: String?
    @State private var path: [Recipe.ID] = []

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle("HandsFree Chef")
                .navigationDestination(for: Recipe.ID.self) { id in
                    RecipeDestination(id: id) { copy in
                        path.append(copy.id)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") {
                            isShowingSettings = true
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New recipe", systemImage: "plus") {
                            isAddingRecipe = true
                        }
                    }
                }
                .sheet(isPresented: $isShowingSettings) {
                    SettingsView()
                }
                .sheet(isPresented: $isAddingRecipe) {
                    RecipeEditorView(mode: .create) { recipe in
                        path.append(recipe.id)
                    }
                }
                .alert("Couldn't delete", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(deleteError ?? "")
                }
        }
        .onChange(of: store.userRecipes.map(\.id)) {
            // Leave a recipe's screen once it has been deleted.
            path.removeAll { store.recipe(id: $0) == nil }
        }
        .onAppear(perform: openRecipeFromLaunchEnvironment)
    }

    private var list: some View {
        List {
            if let message = store.userLoadError {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                ForEach(store.userRecipes) { recipe in
                    NavigationLink(value: recipe.id) {
                        RecipeRow(recipe: recipe)
                    }
                }
                .onDelete(perform: deleteUserRecipes)

                Button {
                    isAddingRecipe = true
                } label: {
                    Label("Add a recipe", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("My recipes")
            } footer: {
                if store.userRecipes.isEmpty {
                    Text("Write your own recipes and cook them hands-free. They're saved only on this iPhone.")
                }
            }

            Section("Sample recipes") {
                if let error = store.bundledLoadError {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                ForEach(store.bundledRecipes) { recipe in
                    NavigationLink(value: recipe.id) {
                        RecipeRow(recipe: recipe)
                    }
                }
            }
        }
    }

    private func deleteUserRecipes(at offsets: IndexSet) {
        let ids = offsets.map { store.userRecipes[$0].id }
        do {
            for id in ids {
                try store.delete(id: id)
            }
        } catch {
            deleteError = error.localizedDescription
        }
    }

    /// DEBUG only, for simulator screenshots: `HFC_OPEN_RECIPE=<recipe id>` opens that recipe on launch,
    /// `HFC_NEW_RECIPE=1` opens the recipe editor.
    private func openRecipeFromLaunchEnvironment() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HFC_NEW_RECIPE"] == "1" {
            isAddingRecipe = true
        }
        guard path.isEmpty,
              let id = ProcessInfo.processInfo.environment["HFC_OPEN_RECIPE"],
              store.recipe(id: id) != nil else { return }
        path = [id]
        #endif
    }
}

/// Looks the recipe up in its own body so the detail screen refreshes after an edit.
private struct RecipeDestination: View {
    let id: Recipe.ID
    let onDuplicated: (Recipe) -> Void
    @Environment(RecipeStore.self) private var store

    var body: some View {
        if let recipe = store.recipe(id: id) {
            RecipeDetailView(recipe: recipe, isEditable: store.isUserRecipe(id: id), onDuplicated: onDuplicated)
        } else {
            ContentUnavailableView("Recipe deleted", systemImage: "trash")
        }
    }
}

private struct RecipeRow: View {
    let recipe: Recipe

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(recipe.title)
                .font(.headline)
            if !recipe.summary.isEmpty {
                Text(recipe.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 12) {
                Label("\(recipe.steps.count) \(recipe.steps.count == 1 ? "step" : "steps")", systemImage: "list.number")
                if recipe.totalTimerSeconds > 0 {
                    Label("\(Self.minutes(recipe.totalTimerSeconds)) min", systemImage: "timer")
                }
                Label("Serves \(recipe.servings)", systemImage: "person.2")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private static func minutes(_ seconds: Int) -> Int {
        Int((Double(seconds) / 60).rounded(.up))
    }
}
