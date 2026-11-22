import Foundation

nonisolated enum RecipeLoaderError: LocalizedError, Equatable {
    case fileNotFound(name: String)
    case unreadable(name: String, reason: String)
    case decodingFailed(reason: String)
    case empty
    case duplicateID(String)
    case invalidRecipe(id: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let name):
            return "Recipe file '\(name)' is missing from the app bundle."
        case .unreadable(let name, let reason):
            return "Recipe file '\(name)' could not be read: \(reason)"
        case .decodingFailed(let reason):
            return "Recipe file is not valid recipe JSON: \(reason)"
        case .empty:
            return "Recipe file contains no recipes."
        case .duplicateID(let id):
            return "Recipe id '\(id)' is used more than once."
        case .invalidRecipe(let id, let reason):
            return "Recipe '\(id)' is invalid: \(reason)"
        }
    }
}

/// On-disk shape shared by the bundled `recipes.json` and the user's saved recipes.
nonisolated struct RecipeFile: Codable {
    let recipes: [Recipe]
}

/// Rules every recipe must satisfy, shared by the JSON loader and the recipe store.
nonisolated enum RecipeValidator {
    /// Bundled sample recipes: 4–10 steps.
    static let bundledStepCount = 4...10
    /// Recipes the user writes in the app.
    static let userStepCount = 1...20

    /// A short reason the recipe is invalid, or `nil` if it is fine.
    static func problem(with recipe: Recipe, allowedStepCount: ClosedRange<Int>) -> String? {
        if recipe.id.trimmingCharacters(in: .whitespaces).isEmpty {
            return "id is empty"
        }
        if recipe.title.trimmingCharacters(in: .whitespaces).isEmpty {
            return "title is empty"
        }
        if recipe.servings < 1 {
            return "servings must be at least 1, got \(recipe.servings)"
        }
        if recipe.ingredients.isEmpty {
            return "has no ingredients"
        }
        if !allowedStepCount.contains(recipe.steps.count) {
            return "has \(recipe.steps.count) steps, expected \(allowedStepCount.lowerBound)–\(allowedStepCount.upperBound)"
        }
        for (index, step) in recipe.steps.enumerated() {
            if step.text.trimmingCharacters(in: .whitespaces).isEmpty {
                return "step \(index + 1) has no text"
            }
            if let seconds = step.timerSeconds, seconds <= 0 {
                return "step \(index + 1) has a non-positive timer (\(seconds) s)"
            }
        }
        return nil
    }
}

/// Decodes and validates recipe JSON.
///
/// Expected shape: `{ "recipes": [ { "id", "title", "summary", "servings", "ingredients": [..],
/// "steps": [ { "text", "timerSeconds"? } ] } ] }`.
nonisolated struct RecipeLoader {
    static let bundledFileName = "recipes"

    /// Decodes recipes and checks them against `allowedStepCount` (4–10 for the bundled file).
    func load(from data: Data, allowedStepCount: ClosedRange<Int> = RecipeValidator.bundledStepCount) throws -> [Recipe] {
        let file: RecipeFile
        do {
            file = try JSONDecoder().decode(RecipeFile.self, from: data)
        } catch let error as DecodingError {
            throw RecipeLoaderError.decodingFailed(reason: Self.describe(error))
        }
        try validate(file.recipes, allowedStepCount: allowedStepCount)
        return file.recipes
    }

    func loadBundled(named name: String = RecipeLoader.bundledFileName, bundle: Bundle = .main) throws -> [Recipe] {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            throw RecipeLoaderError.fileNotFound(name: "\(name).json")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw RecipeLoaderError.unreadable(name: "\(name).json", reason: error.localizedDescription)
        }
        return try load(from: data)
    }

    private func validate(_ recipes: [Recipe], allowedStepCount: ClosedRange<Int>) throws {
        guard !recipes.isEmpty else { throw RecipeLoaderError.empty }

        var seenIDs = Set<String>()
        for recipe in recipes {
            if let problem = RecipeValidator.problem(with: recipe, allowedStepCount: allowedStepCount) {
                throw RecipeLoaderError.invalidRecipe(id: recipe.id.isEmpty ? recipe.title : recipe.id, reason: problem)
            }
            guard seenIDs.insert(recipe.id).inserted else {
                throw RecipeLoaderError.duplicateID(recipe.id)
            }
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            return "missing key '\(key.stringValue)' at \(path(context))"
        case .typeMismatch(let type, let context):
            return "expected \(type) at \(path(context))"
        case .valueNotFound(let type, let context):
            return "missing \(type) value at \(path(context))"
        case .dataCorrupted(let context):
            return "corrupted data at \(path(context)): \(context.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        let components = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
        return components.isEmpty ? "root" : components.joined(separator: ".")
    }
}
