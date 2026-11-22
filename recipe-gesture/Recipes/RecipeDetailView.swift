import SwiftUI

struct RecipeDetailView: View {
    let recipe: Recipe
    /// `true` for the user's own recipes; samples can only be duplicated.
    var isEditable = false
    /// Called with the new recipe after "Duplicate" is saved, so the list can open it.
    var onDuplicated: (Recipe) -> Void = { _ in }

    @State private var isCooking = false
    @State private var isEditing = false
    @State private var isDuplicating = false

    var body: some View {
        List {
            Section {
                if !recipe.summary.isEmpty {
                    Text(recipe.summary)
                }
                Label("Serves \(recipe.servings)", systemImage: "person.2")
            }

            Section("Ingredients") {
                ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { _, ingredient in
                    Text(ingredient)
                }
            }

            Section("Steps") {
                ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1).")
                            .font(.body.monospacedDigit().bold())
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step.text)
                            if let seconds = step.timerSeconds {
                                Label(TimerFormatter.string(from: TimeInterval(seconds)), systemImage: "timer")
                                    .font(.caption)
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isEditable {
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                        Button("Duplicate", systemImage: "plus.square.on.square") { isDuplicating = true }
                    }
                } else {
                    Button("Duplicate", systemImage: "plus.square.on.square") { isDuplicating = true }
                        .help("Make an editable copy of this sample recipe")
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            RecipeEditorView(mode: .edit(recipe))
        }
        .sheet(isPresented: $isDuplicating) {
            RecipeEditorView(mode: .duplicate(recipe), onSaved: onDuplicated)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                isCooking = true
            } label: {
                Label("Start cooking", systemImage: "hand.raised")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .padding()
            .background(.bar)
        }
        .fullScreenCover(isPresented: $isCooking) {
            CookingView(recipe: recipe)
        }
        .onAppear {
            #if DEBUG
            // DEBUG only: `HFC_START_COOKING=1` jumps straight into cooking mode (simulator screenshots).
            if ProcessInfo.processInfo.environment["HFC_START_COOKING"] == "1" {
                isCooking = true
            }
            #endif
        }
    }
}
