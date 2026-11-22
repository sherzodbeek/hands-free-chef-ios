import XCTest
@testable import recipe_gesture

@MainActor
final class RecipeStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appending(path: RecipeStore.userFileName) }

    private let sample = Recipe(
        id: "sample", title: "Sample", summary: "", servings: 2, ingredients: ["x"],
        steps: (1...4).map { RecipeStep(text: "Step \($0)") }
    )

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> RecipeStore {
        RecipeStore(bundled: .success([sample]), userFileURL: fileURL)
    }

    private func userRecipe(id: String = "user-1", title: String = "Toast", timer: Int? = 120) -> Recipe {
        Recipe(id: id, title: title, summary: "", servings: 1, ingredients: ["bread"],
               steps: [RecipeStep(text: "Toast the bread", timerSeconds: timer)])
    }

    func testStartsWithOnlySamplesWhenNothingSaved() {
        let store = makeStore()
        XCTAssertEqual(store.bundledRecipes, [sample])
        XCTAssertTrue(store.userRecipes.isEmpty)
        XCTAssertNil(store.userLoadError)
    }

    func testSavedRecipeIsPersistedAndReloaded() throws {
        let store = makeStore()
        try store.save(userRecipe())

        XCTAssertEqual(store.userRecipes.map(\.id), ["user-1"])
        XCTAssertTrue(store.isUserRecipe(id: "user-1"))
        XCTAssertFalse(store.isUserRecipe(id: "sample"))

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.userRecipes, [userRecipe()])
        XCTAssertEqual(reloaded.recipe(id: "user-1")?.steps.first?.timerSeconds, 120)
    }

    func testSavingSameIDReplacesRecipe() throws {
        let store = makeStore()
        try store.save(userRecipe(title: "Toast"))
        try store.save(userRecipe(title: "Better toast"))

        XCTAssertEqual(store.userRecipes.map(\.title), ["Better toast"])
        XCTAssertEqual(makeStore().userRecipes.map(\.title), ["Better toast"])
    }

    func testDeleteRemovesAndPersists() throws {
        let store = makeStore()
        try store.save(userRecipe(id: "a"))
        try store.save(userRecipe(id: "b"))
        try store.delete(id: "a")

        XCTAssertEqual(store.userRecipes.map(\.id), ["b"])
        XCTAssertEqual(makeStore().userRecipes.map(\.id), ["b"])
        XCTAssertNil(store.recipe(id: "a"))
    }

    func testDeletingUnknownRecipeThrows() {
        XCTAssertThrowsError(try makeStore().delete(id: "missing")) { error in
            XCTAssertEqual(error as? RecipeStoreError, .notFound(id: "missing"))
        }
    }

    func testSamplesCannotBeChangedOrDeleted() {
        let store = makeStore()
        var changed = sample
        changed = Recipe(id: changed.id, title: "Hacked", summary: "", servings: 1, ingredients: ["x"], steps: [RecipeStep(text: "a")])

        XCTAssertThrowsError(try store.save(changed)) { error in
            XCTAssertEqual(error as? RecipeStoreError, .notEditable(title: "Sample"))
        }
        XCTAssertThrowsError(try store.delete(id: "sample"))
        XCTAssertEqual(store.bundledRecipes, [sample])
    }

    func testInvalidRecipeIsRejectedAndNotPersisted() {
        let store = makeStore()
        XCTAssertThrowsError(try store.save(userRecipe(timer: 0))) { error in
            guard case .invalid? = error as? RecipeStoreError else {
                return XCTFail("Expected invalid, got \(error)")
            }
        }
        XCTAssertTrue(store.userRecipes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testUserRecipesMayHaveFewerStepsThanSamples() throws {
        let store = makeStore()
        try store.save(userRecipe()) // 1 step: allowed for user recipes, samples need 4–10
        XCTAssertEqual(store.userRecipes.count, 1)
    }

    func testUnreadableFileIsKeptAsBackupAndReported() throws {
        try Data("not json".utf8).write(to: fileURL)

        let store = makeStore()

        XCTAssertTrue(store.userRecipes.isEmpty)
        XCTAssertNotNil(store.userLoadError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path), "Bad file must be moved aside, not overwritten")
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("user-recipes-unreadable-") }
        XCTAssertEqual(backups.count, 1)

        try store.save(userRecipe())
        XCTAssertEqual(makeStore().userRecipes.count, 1)
    }

    func testGeneratedIDsAreUnique() {
        let store = makeStore()
        XCTAssertNotEqual(store.makeUserRecipeID(), store.makeUserRecipeID())
        XCTAssertTrue(store.makeUserRecipeID().hasPrefix("user-"))
    }

    func testBundledLoadFailureIsReportedButUserRecipesStillWork() throws {
        let store = RecipeStore(bundled: .failure(.empty), userFileURL: fileURL)
        XCTAssertEqual(store.bundledLoadError, .empty)
        try store.save(userRecipe())
        XCTAssertEqual(store.userRecipes.count, 1)
    }
}
