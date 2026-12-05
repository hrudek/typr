import XCTest
@testable import HEX

@MainActor
final class TyprSpaceLanguageCodeTests: XCTestCase {
    func testTwoLetterCodes() {
        XCTAssertEqual(TyprSpaceLanguageCode.label("de"), "DE")
        XCTAssertEqual(TyprSpaceLanguageCode.label("fr"), "FR")
        XCTAssertEqual(TyprSpaceLanguageCode.label("es"), "ES")
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_US", active: ["en_US"]), "EN")
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_US", active: ["en_US", "de_DE"]), "EN")
        XCTAssertEqual(TyprSpaceLanguageCode.label("sr-Latn"), "SR")
    }

    func testRegionOnlyWhenTwoActiveLanguagesShareTheCode() {
        let active = ["en_US", "en_GB"]
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_US", active: active), "EN-US")
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_GB", active: active), "EN-GB")
        XCTAssertEqual(TyprSpaceLanguageCode.label("en-US", active: ["en_US", "en-US"]), "EN", "one language spelled twice")
    }

    func testUnknownLanguageIsItsCodeUppercased() {
        XCTAssertEqual(TyprSpaceLanguageCode.label("xx"), "XX")
        XCTAssertEqual(TyprSpaceLanguageCode.label("qaa_ZZ"), "QAA")
    }

    func testKeyboardLanguagesOnTheSpaceBar() {
        let model = KeyboardViewModel()
        func label(_ languages: [KeyboardLanguage], current: KeyboardLanguage) -> String? {
            TyprSpaceLanguageCode.spaceLabel(KeyboardLanguageList(languages: languages, current: current), model: model)
        }
        XCTAssertEqual(label([.german, .english], current: .german), "DE")
        XCTAssertEqual(label([.german, .english], current: .english), "EN")
        XCTAssertEqual(label([.french, .frenchCanadian], current: .frenchCanadian), "FR-CA")
        XCTAssertEqual(label([.french, .frenchCanadian], current: .french), "FR-FR")
        XCTAssertEqual(label([.korean, .greek], current: .greek), "EL")
    }

    func testDictationLanguageOnTheSpaceBar() {
        let model = KeyboardViewModel()
        let one = KeyboardLanguageList(languages: [.german], current: .german)
        model.dictationLanguage = "de-DE"
        model.hasFullAccess = false
        XCTAssertNil(TyprSpaceLanguageCode.spaceLabel(one, model: model), "without Full Access, as upstream")
        let t0 = 40_000.0
        model.applyBridgeState(
            hasFullAccess: true,
            snapshot: KeyboardSnapshot(state: .failed, heartbeat: t0, expiresAt: t0 + 900, message: "", messageAt: t0),
            isModelInstalled: true, style: .polished, now: t0 + 1, animated: false
        )
        model.dictationLanguage = "de-DE"
        XCTAssertEqual(TyprSpaceLanguageCode.spaceLabel(one, model: model), "DE")
    }
}
