import XCTest
@testable import recipe_gesture

final class RecipeLoaderTests: XCTestCase {
    private let loader = RecipeLoader()

    func testBundledRecipesLoadAndAreValid() throws {
        let recipes = try loader.loadBundled(bundle: .main)

        XCTAssertEqual(recipes.count, 5)
        for recipe in recipes {
            XCTAssertTrue((4...10).contains(recipe.steps.count), "\(recipe.id) has \(recipe.steps.count) steps")
            XCTAssertFalse(recipe.ingredients.isEmpty, "\(recipe.id) has no ingredients")
        }
        XCTAssertTrue(recipes.contains { $0.steps.contains { $0.timerSeconds != nil } })
    }

    func testDecodesOptionalTimer() throws {
        let recipes = try loader.load(from: Self.json(steps: Self.steps(count: 4, timerOnSecond: 90)))

        let steps = try XCTUnwrap(recipes.first).steps
        XCTAssertNil(steps[0].timerSeconds)
        XCTAssertEqual(steps[1].timerSeconds, 90)
        XCTAssertEqual(recipes.first?.totalTimerSeconds, 90)
    }

    func testMissingFileThrowsFileNotFound() {
        XCTAssertThrowsError(try loader.loadBundled(named: "does-not-exist", bundle: .main)) { error in
            XCTAssertEqual(error as? RecipeLoaderError, .fileNotFound(name: "does-not-exist.json"))
        }
    }

    func testMalformedJSONThrowsDecodingFailed() {
        let data = Data(#"{ "recipes": [ { "id": "x" } ] }"#.utf8)
        XCTAssertThrowsError(try loader.load(from: data)) { error in
            guard case .decodingFailed(let reason)? = error as? RecipeLoaderError else {
                return XCTFail("Expected decodingFailed, got \(error)")
            }
            XCTAssertTrue(reason.contains("title"), "Reason should name the missing key: \(reason)")
        }
    }

    func testTooFewStepsIsRejected() {
        XCTAssertThrowsError(try loader.load(from: Self.json(steps: Self.steps(count: 3)))) { error in
            guard case .invalidRecipe(let id, _)? = error as? RecipeLoaderError else {
                return XCTFail("Expected invalidRecipe, got \(error)")
            }
            XCTAssertEqual(id, "test")
        }
    }

    func testTooManyStepsIsRejected() {
        XCTAssertThrowsError(try loader.load(from: Self.json(steps: Self.steps(count: 11))))
    }

    func testNonPositiveTimerIsRejected() {
        XCTAssertThrowsError(try loader.load(from: Self.json(steps: Self.steps(count: 4, timerOnSecond: 0))))
    }

    func testEmptyRecipeListIsRejected() {
        XCTAssertThrowsError(try loader.load(from: Data(#"{ "recipes": [] }"#.utf8))) { error in
            XCTAssertEqual(error as? RecipeLoaderError, .empty)
        }
    }

    func testDuplicateIDsAreRejected() throws {
        let recipe = #"{ "id": "dup", "title": "T", "summary": "", "servings": 1, "ingredients": ["a"], "steps": \#(Self.steps(count: 4)) }"#
        let data = Data(#"{ "recipes": [\#(recipe), \#(recipe)] }"#.utf8)
        XCTAssertThrowsError(try loader.load(from: data)) { error in
            XCTAssertEqual(error as? RecipeLoaderError, .duplicateID("dup"))
        }
    }

    // MARK: - Helpers

    private static func steps(count: Int, timerOnSecond timer: Int? = nil) -> String {
        let items = (0..<count).map { index -> String in
            if index == 1, let timer {
                return #"{ "text": "Step \#(index)", "timerSeconds": \#(timer) }"#
            }
            return #"{ "text": "Step \#(index)" }"#
        }
        return "[" + items.joined(separator: ",") + "]"
    }

    private static func json(steps: String) -> Data {
        Data(#"""
        { "recipes": [ { "id": "test", "title": "Test", "summary": "S", "servings": 2,
                         "ingredients": ["flour"], "steps": \#(steps) } ] }
        """#.utf8)
    }
}
