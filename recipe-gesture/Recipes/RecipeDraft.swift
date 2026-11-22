import Foundation

/// Editable form state for creating or changing a recipe. Kept free of SwiftUI so the
/// clean-up and validation rules can be unit tested.
nonisolated struct RecipeDraft: Equatable {
    struct Ingredient: Identifiable, Equatable {
        let id = UUID()
        var text: String
    }

    struct Step: Identifiable, Equatable {
        let id = UUID()
        var text: String = ""
        var hasTimer = false
        var minutes = 0
        var seconds = 0

        /// Timer length in seconds, or `nil` when the step has no timer.
        var timerSeconds: Int? {
            hasTimer ? minutes * 60 + seconds : nil
        }
    }

    static let servingsRange = 1...50
    static let maxTimerMinutes = 12 * 60

    var title = ""
    var summary = ""
    var servings = 2
    var ingredients: [Ingredient] = [Ingredient(text: "")]
    var steps: [Step] = [Step()]

    init() {}

    init(recipe: Recipe) {
        title = recipe.title
        summary = recipe.summary
        servings = recipe.servings
        ingredients = recipe.ingredients.map { Ingredient(text: $0) }
        steps = recipe.steps.map { step in
            let total = step.timerSeconds ?? 0
            return Step(text: step.text, hasTimer: step.timerSeconds != nil, minutes: total / 60, seconds: total % 60)
        }
    }

    /// Everything that stops the draft from being saved, phrased for the cook.
    var problems: [String] {
        var problems: [String] = []
        if trimmed(title).isEmpty {
            problems.append("Add a title.")
        }
        if cleanIngredients.isEmpty {
            problems.append("Add at least one ingredient.")
        }
        for (index, step) in steps.enumerated() {
            let isBlank = trimmed(step.text).isEmpty
            if isBlank && step.hasTimer {
                problems.append("Step \(index + 1) has a timer but no instructions.")
            } else if !isBlank, let seconds = step.timerSeconds, seconds <= 0 {
                problems.append("Step \(index + 1): set the timer length or turn the timer off.")
            }
        }
        let stepCount = cleanSteps.count
        if stepCount < RecipeValidator.userStepCount.lowerBound {
            problems.append("Add at least one step.")
        } else if stepCount > RecipeValidator.userStepCount.upperBound {
            problems.append("A recipe can have at most \(RecipeValidator.userStepCount.upperBound) steps.")
        }
        return problems
    }

    /// Builds the recipe, dropping blank ingredient and step rows and trimming whitespace.
    /// Call only when `problems` is empty.
    func makeRecipe(id: Recipe.ID) -> Recipe {
        Recipe(
            id: id,
            title: trimmed(title),
            summary: trimmed(summary),
            servings: servings,
            ingredients: cleanIngredients,
            steps: cleanSteps
        )
    }

    // MARK: - Editing helpers

    mutating func addIngredient() {
        ingredients.append(Ingredient(text: ""))
    }

    mutating func addStep() {
        steps.append(Step())
    }

    mutating func moveStep(at index: Int, by offset: Int) {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    // MARK: - Private

    private var cleanIngredients: [String] {
        ingredients.map { trimmed($0.text) }.filter { !$0.isEmpty }
    }

    private var cleanSteps: [RecipeStep] {
        steps
            .filter { !trimmed($0.text).isEmpty }
            .map { RecipeStep(text: trimmed($0.text), timerSeconds: $0.timerSeconds) }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
