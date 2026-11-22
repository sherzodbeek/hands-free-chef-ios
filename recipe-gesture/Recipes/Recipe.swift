import Foundation

/// A single recipe as stored in the bundled `recipes.json`.
nonisolated struct Recipe: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let servings: Int
    let ingredients: [String]
    let steps: [RecipeStep]

    /// Sum of all step timers, used for the "≈ 25 min of timers" hint in the list.
    var totalTimerSeconds: Int {
        steps.compactMap(\.timerSeconds).reduce(0, +)
    }
}

/// One instruction. `timerSeconds` is present only for steps that need a countdown.
nonisolated struct RecipeStep: Codable, Hashable, Sendable {
    let text: String
    let timerSeconds: Int?

    init(text: String, timerSeconds: Int? = nil) {
        self.text = text
        self.timerSeconds = timerSeconds
    }
}
