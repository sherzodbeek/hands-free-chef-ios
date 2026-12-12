import XCTest
@testable import recipe_gesture

final class KitchenContextRulesTests: XCTestCase {
    private func input(
        time: TimeInterval, brightness: Double? = 3, step: Int = 0, text: String = "Stir the sauce.",
        light: Bool? = false, oven: Bool? = false
    ) -> KitchenContextRules.Input {
        .init(time: time, sceneBrightness: brightness, stepIndex: step, stepText: text, lightIsOn: light, ovenIsOn: oven)
    }

    func testDarkRoomForThreeSecondsSuggestsLight() {
        var rules = KitchenContextRules()
        XCTAssertNil(rules.suggestion(for: input(time: 0, brightness: -1.5)))
        XCTAssertNil(rules.suggestion(for: input(time: 2.9, brightness: -1.5)))
        XCTAssertEqual(rules.suggestion(for: input(time: 3.0, brightness: -1.5)), .turnOnLight)
    }

    func testBrightMomentRestartsTheDarkTimer() {
        var rules = KitchenContextRules()
        _ = rules.suggestion(for: input(time: 0, brightness: -1))
        _ = rules.suggestion(for: input(time: 2, brightness: 4))
        XCTAssertNil(rules.suggestion(for: input(time: 4, brightness: -1)))
        XCTAssertEqual(rules.suggestion(for: input(time: 7, brightness: -1)), .turnOnLight)
    }

    func testNoLightSuggestionWhenLightIsOnOfflineOrBrightnessUnknown() {
        var rules = KitchenContextRules()
        for time in stride(from: 0.0, through: 10, by: 1) {
            XCTAssertNil(rules.suggestion(for: input(time: time, brightness: -2, light: true)))
            XCTAssertNil(rules.suggestion(for: input(time: time, brightness: -2, light: nil)))
            XCTAssertNil(rules.suggestion(for: input(time: time, brightness: nil)))
        }
    }

    func testDismissedLightSuggestionIsSnoozedForFiveMinutes() {
        var rules = KitchenContextRules()
        _ = rules.suggestion(for: input(time: 0, brightness: -1))
        XCTAssertEqual(rules.suggestion(for: input(time: 3, brightness: -1)), .turnOnLight)
        rules.dismiss(.turnOnLight, at: 3)
        XCTAssertNil(rules.suggestion(for: input(time: 200, brightness: -1)))
        XCTAssertEqual(rules.suggestion(for: input(time: 303, brightness: -1)), .turnOnLight)
    }

    func testOvenStepSuggestsOvenUntilDismissed() {
        var rules = KitchenContextRules()
        let text = "Heat the oven to 175 °C and line a loaf tin."
        XCTAssertEqual(rules.suggestion(for: input(time: 0, step: 0, text: text)), .turnOnOven(stepIndex: 0))
        rules.dismiss(.turnOnOven(stepIndex: 0), at: 1)
        XCTAssertNil(rules.suggestion(for: input(time: 2, step: 0, text: text)))
        XCTAssertEqual(rules.suggestion(for: input(time: 3, step: 6, text: "Bake until golden.")), .turnOnOven(stepIndex: 6))
    }

    func testNoOvenSuggestionWhenAlreadyOnOrOffline() {
        var rules = KitchenContextRules()
        XCTAssertNil(rules.suggestion(for: input(time: 0, text: "Preheat the oven.", oven: true)))
        XCTAssertNil(rules.suggestion(for: input(time: 0, text: "Preheat the oven.", oven: nil)))
    }

    func testOvenKeywordsMatchTheBundledBananaBread() throws {
        let recipe = try XCTUnwrap(try RecipeLoader().loadBundled().first { $0.id == "banana-bread" })
        XCTAssertTrue(KitchenContextRules.mentionsOven(recipe.steps[0].text), recipe.steps[0].text)
        XCTAssertTrue(KitchenContextRules.mentionsOven(recipe.steps[6].text), recipe.steps[6].text)
        XCTAssertFalse(KitchenContextRules.mentionsOven(recipe.steps[1].text))
    }
}
