import XCTest
@testable import recipe_gesture

final class RecipeDraftTests: XCTestCase {
    func testBlankDraftListsWhatIsMissing() {
        XCTAssertEqual(RecipeDraft().problems, [
            "Add a title.",
            "Add at least one ingredient.",
            "Add at least one step.",
        ])
    }

    func testMakeRecipeTrimsTextAndDropsBlankRows() {
        var draft = RecipeDraft()
        draft.title = "  Toast \n"
        draft.summary = " Crunchy "
        draft.servings = 3
        draft.ingredients = [.init(text: " bread "), .init(text: "   "), .init(text: "butter")]
        draft.steps = [
            .init(text: " Toast the bread ", hasTimer: true, minutes: 2, seconds: 30),
            .init(text: ""),
            .init(text: "Butter it"),
        ]

        XCTAssertEqual(draft.problems, [])
        let recipe = draft.makeRecipe(id: "user-1")

        XCTAssertEqual(recipe.id, "user-1")
        XCTAssertEqual(recipe.title, "Toast")
        XCTAssertEqual(recipe.summary, "Crunchy")
        XCTAssertEqual(recipe.servings, 3)
        XCTAssertEqual(recipe.ingredients, ["bread", "butter"])
        XCTAssertEqual(recipe.steps, [
            RecipeStep(text: "Toast the bread", timerSeconds: 150),
            RecipeStep(text: "Butter it", timerSeconds: nil),
        ])
        XCTAssertNil(RecipeValidator.problem(with: recipe, allowedStepCount: RecipeValidator.userStepCount))
    }

    func testTimerWithZeroLengthIsAProblem() {
        var draft = validDraft()
        draft.steps[0].hasTimer = true
        XCTAssertEqual(draft.problems, ["Step 1: set the timer length or turn the timer off."])
    }

    func testTimerOnBlankStepIsAProblem() {
        var draft = validDraft()
        draft.steps.append(.init(text: "  ", hasTimer: true, minutes: 1))
        XCTAssertEqual(draft.problems, ["Step 2 has a timer but no instructions."])
    }

    func testTurnedOffTimerIsIgnored() {
        var draft = validDraft()
        draft.steps[0].minutes = 5
        draft.steps[0].hasTimer = false
        XCTAssertNil(draft.makeRecipe(id: "x").steps[0].timerSeconds)
    }

    func testTooManyStepsIsAProblem() {
        var draft = validDraft()
        draft.steps = (1...21).map { .init(text: "Step \($0)") }
        XCTAssertEqual(draft.problems, ["A recipe can have at most 20 steps."])
    }

    func testRoundTripFromRecipe() {
        let recipe = Recipe(
            id: "r", title: "Eggs", summary: "Soft", servings: 2, ingredients: ["eggs"],
            steps: [RecipeStep(text: "Boil", timerSeconds: 390), RecipeStep(text: "Peel")]
        )
        let draft = RecipeDraft(recipe: recipe)

        XCTAssertEqual(draft.steps[0].minutes, 6)
        XCTAssertEqual(draft.steps[0].seconds, 30)
        XCTAssertTrue(draft.steps[0].hasTimer)
        XCTAssertFalse(draft.steps[1].hasTimer)
        XCTAssertEqual(draft.makeRecipe(id: "r"), recipe)
    }

    func testMoveStep() {
        var draft = validDraft()
        draft.steps = [.init(text: "a"), .init(text: "b"), .init(text: "c")]
        draft.moveStep(at: 0, by: 1)
        XCTAssertEqual(draft.steps.map(\.text), ["b", "a", "c"])
        draft.moveStep(at: 2, by: 1) // out of range: no change
        XCTAssertEqual(draft.steps.map(\.text), ["b", "a", "c"])
    }

    private func validDraft() -> RecipeDraft {
        var draft = RecipeDraft()
        draft.title = "Toast"
        draft.ingredients = [.init(text: "bread")]
        draft.steps = [.init(text: "Toast it")]
        return draft
    }
}
