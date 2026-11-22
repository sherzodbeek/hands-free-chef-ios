import SwiftUI

@main
struct HandsFreeChefApp: App {
    @State private var settings = AppSettings()
    @State private var evaluationLogger = EvaluationLogger()
    @State private var recipeStore: RecipeStore

    init() {
        let bundled: Result<[Recipe], RecipeLoaderError>
        do {
            bundled = .success(try RecipeLoader().loadBundled())
        } catch let error as RecipeLoaderError {
            bundled = .failure(error)
        } catch {
            bundled = .failure(.unreadable(name: RecipeLoader.bundledFileName, reason: error.localizedDescription))
        }
        _recipeStore = State(initialValue: RecipeStore(bundled: bundled))
    }

    var body: some Scene {
        WindowGroup {
            RecipeListView()
                .environment(recipeStore)
                .environment(settings)
                .environment(evaluationLogger)
        }
    }
}
