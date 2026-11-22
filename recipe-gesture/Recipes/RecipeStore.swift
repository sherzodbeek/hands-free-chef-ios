import Foundation
import Observation
import os

nonisolated enum RecipeStoreError: LocalizedError, Equatable {
    case invalid(String)
    case notEditable(title: String)
    case notFound(id: String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let reason):
            return "This recipe can't be saved: \(reason)."
        case .notEditable(let title):
            return "\"\(title)\" is a sample recipe and can't be changed. Duplicate it to make your own version."
        case .notFound(let id):
            return "Recipe '\(id)' no longer exists."
        case .writeFailed(let reason):
            return "Your recipes couldn't be saved to this iPhone: \(reason)"
        }
    }
}

/// All recipes the app shows: the bundled samples (read-only) plus recipes the user
/// wrote, which are stored as JSON in Application Support on this device.
@Observable
final class RecipeStore {
    static let userFileName = "user-recipes.json"
    static var defaultUserFileURL: URL {
        URL.applicationSupportDirectory.appending(path: userFileName)
    }

    private static let logger = Logger(subsystem: "aut.recipe-gesture", category: "RecipeStore")

    private(set) var bundledRecipes: [Recipe]
    private(set) var userRecipes: [Recipe] = []
    /// Set when the bundled `recipes.json` is missing or invalid.
    let bundledLoadError: RecipeLoaderError?
    /// Set when the saved-recipes file existed but couldn't be read.
    private(set) var userLoadError: String?

    @ObservationIgnored private let userFileURL: URL

    init(bundled: Result<[Recipe], RecipeLoaderError>, userFileURL: URL = RecipeStore.defaultUserFileURL) {
        switch bundled {
        case .success(let recipes):
            bundledRecipes = recipes
            bundledLoadError = nil
        case .failure(let error):
            bundledRecipes = []
            bundledLoadError = error
        }
        self.userFileURL = userFileURL
        loadUserRecipes()
    }

    // MARK: - Queries

    func recipe(id: Recipe.ID) -> Recipe? {
        userRecipes.first { $0.id == id } ?? bundledRecipes.first { $0.id == id }
    }

    func isUserRecipe(id: Recipe.ID) -> Bool {
        userRecipes.contains { $0.id == id }
    }

    /// A fresh id for a recipe the user creates.
    func makeUserRecipeID() -> Recipe.ID {
        "user-\(UUID().uuidString.lowercased())"
    }

    // MARK: - Changes

    /// Adds a new user recipe, or replaces the user recipe with the same id. Persists immediately;
    /// on failure nothing changes in memory either.
    func save(_ recipe: Recipe) throws {
        if let sample = bundledRecipes.first(where: { $0.id == recipe.id }) {
            throw RecipeStoreError.notEditable(title: sample.title)
        }
        if let problem = RecipeValidator.problem(with: recipe, allowedStepCount: RecipeValidator.userStepCount) {
            throw RecipeStoreError.invalid(problem)
        }

        var updated = userRecipes
        if let index = updated.firstIndex(where: { $0.id == recipe.id }) {
            updated[index] = recipe
        } else {
            updated.append(recipe)
        }
        try persist(updated)
        userRecipes = updated
    }

    func delete(id: Recipe.ID) throws {
        if let sample = bundledRecipes.first(where: { $0.id == id }) {
            throw RecipeStoreError.notEditable(title: sample.title)
        }
        guard userRecipes.contains(where: { $0.id == id }) else {
            throw RecipeStoreError.notFound(id: id)
        }
        let updated = userRecipes.filter { $0.id != id }
        try persist(updated)
        userRecipes = updated
    }

    // MARK: - Persistence

    private func loadUserRecipes() {
        guard FileManager.default.fileExists(atPath: userFileURL.path) else { return }
        do {
            let data = try Data(contentsOf: userFileURL)
            let file = try JSONDecoder().decode(RecipeFile.self, from: data)
            // Skip (and report) individual bad recipes rather than losing all of them.
            var valid: [Recipe] = []
            var skipped: [String] = []
            for recipe in file.recipes {
                if RecipeValidator.problem(with: recipe, allowedStepCount: RecipeValidator.userStepCount) == nil,
                   !valid.contains(where: { $0.id == recipe.id }) {
                    valid.append(recipe)
                } else {
                    skipped.append(recipe.title)
                }
            }
            userRecipes = valid
            if !skipped.isEmpty {
                userLoadError = "Some saved recipes were invalid and are hidden: \(skipped.joined(separator: ", "))."
            }
        } catch {
            let backupName = preserveUnreadableFile()
            userLoadError = "Your saved recipes couldn't be read (\(error.localizedDescription)). "
                + (backupName.map { "The file was kept as \($0)." } ?? "")
            Self.logger.error("Failed to load user recipes: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Renames an unreadable file so saving new recipes doesn't overwrite it. Returns the new name.
    private func preserveUnreadableFile() -> String? {
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = userFileURL.deletingLastPathComponent()
            .appending(path: "user-recipes-unreadable-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: userFileURL, to: backupURL)
            return backupURL.lastPathComponent
        } catch {
            Self.logger.error("Could not back up unreadable recipes file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func persist(_ recipes: [Recipe]) throws {
        do {
            try FileManager.default.createDirectory(
                at: userFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(RecipeFile(recipes: recipes))
            try data.write(to: userFileURL, options: .atomic)
        } catch {
            throw RecipeStoreError.writeFailed(error.localizedDescription)
        }
    }
}
