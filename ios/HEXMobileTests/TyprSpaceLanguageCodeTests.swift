import UIKit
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
        XCTAssertEqual(TyprSpaceLanguageCode.label("fil"), "FIL")
        XCTAssertEqual(TyprSpaceLanguageCode.label("zh-Hans"), "ZH")
    }

    func testRegionOnlyWhenTwoActiveLanguagesShareTheCode() {
        let two = ["en_US", "en_GB"]
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_US", active: two), "EN-US")
        XCTAssertEqual(TyprSpaceLanguageCode.label("en_GB", active: two), "EN-GB")
        let three = ["en_US", "en_GB", "en_AU"]
        XCTAssertEqual(three.map { TyprSpaceLanguageCode.label($0, active: three) }, ["EN-US", "EN-GB", "EN-AU"])
        XCTAssertEqual(TyprSpaceLanguageCode.label("en-US", active: ["en_US", "en-US"]), "EN", "one language spelled twice")
        XCTAssertEqual(TyprSpaceLanguageCode.label("fil", active: ["fil", "en_US"]), "FIL")
    }

    func testScriptWhereTheTwinsDifferInIt() {
        let chinese = ["zh-Hans", "zh-Hant"]
        XCTAssertEqual(TyprSpaceLanguageCode.label("zh-Hans", active: chinese), "ZH-HANS")
        XCTAssertEqual(TyprSpaceLanguageCode.label("zh-Hant", active: chinese), "ZH-HANT")
        let serbian = ["sr-Latn", "sr-Cyrl"]
        XCTAssertEqual(TyprSpaceLanguageCode.label("sr-Cyrl", active: serbian), "SR-CYRL")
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
        model.hasFullAccess = true
        XCTAssertEqual(TyprSpaceLanguageCode.spaceLabel(one, model: model), "DE")
    }

    // MARK: - Fitting the space bar

    func testLongLabelsShrinkToFitANarrowSpaceBar() {
        let font = UIFont.systemFont(ofSize: 14.5)
        for text in ["FR-CA", "ZH-HANT", "DE → EN", "EN-US → FR-CA"] {
            for barWidth: CGFloat in [31, 35, 39] {
                let width = barWidth - 2 * TyprSpaceLanguageCode.labelInset
                let fitted = TyprSpaceLanguageCode.fittedFont(text, font: font, width: width)
                XCTAssertGreaterThanOrEqual(fitted.pointSize, font.pointSize * TyprSpaceLanguageCode.minimumLabelScale - 0.01)
                let drawn = (text as NSString).size(withAttributes: [.font: fitted]).width
                XCTAssertTrue(drawn <= width || fitted.pointSize <= font.pointSize * TyprSpaceLanguageCode.minimumLabelScale + 0.01,
                              "\(text) in \(barWidth) pt: \(drawn) pt at \(fitted.pointSize) pt")
            }
        }
        XCTAssertEqual(TyprSpaceLanguageCode.fittedFont("DE", font: font, width: 100).pointSize, font.pointSize, "a label that fits keeps its size")
        let fr = TyprSpaceLanguageCode.fittedFont("FR-CA", font: font, width: 35 - 2 * TyprSpaceLanguageCode.labelInset)
        XCTAssertLessThan(fr.pointSize, font.pointSize, "FR-CA shrinks in a 35 pt bar")
        for (text, barWidth) in [("FR-CA", 31), ("DE → EN", 39), ("ZH-HANT", 45)] as [(String, CGFloat)] {
            let width = barWidth - 2 * TyprSpaceLanguageCode.labelInset
            let fitted = TyprSpaceLanguageCode.fittedFont(text, font: font, width: width)
            XCTAssertLessThanOrEqual((text as NSString).size(withAttributes: [.font: fitted]).width, width,
                                     "\(text) fits a \(barWidth) pt bar whole, no ellipsis")
        }
    }

    func testDrawingALongLabelStaysOnTheSpaceBar() throws {
        let plane = FullKeyboardView(model: KeyboardViewModel(), target: FixtureTextTarget()).plane
        let bar = CGRect(x: 10, y: 0, width: 31, height: 42)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 42))
        let image = renderer.image { _ in
            plane.drawTyprSpaceLabel("EN-US → FR-CA", in: bar, font: .systemFont(ofSize: 14.5), color: .black)
        }
        let cg = try XCTUnwrap(image.cgImage)
        let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
        let scale = Int(image.scale), bytesPerRow = cg.bytesPerRow
        var inkOutside = 0, inkInside = 0
        for y in 0..<cg.height {
            for x in 0..<cg.width where data[y * bytesPerRow + x * 4 + 3] > 0 {
                let pt = CGFloat(x) / CGFloat(scale)
                if pt < bar.minX - 1 || pt > bar.maxX + 1 { inkOutside += 1 } else { inkInside += 1 }
            }
        }
        XCTAssertGreaterThan(inkInside, 0)
        XCTAssertEqual(inkOutside, 0, "one line inside the bar, nothing spilling past it")
    }

    // MARK: - The keyboard's plane

    func testThePlaneShowsTheCodeOnTheJoinedKey() throws {
        let settings = TyprSettings.shared
        let wasJoined = settings.joinedSpaceKey
        settings.joinedSpaceKey = true
        defer { settings.joinedSpaceKey = wasJoined }
        for type in [UIKeyboardType.default, .URL, .emailAddress, .webSearch] {
            let model = KeyboardViewModel()
            let target = FixtureTextTarget(text: "")
            target.keyboardType = type
            let view = FullKeyboardView(model: model, target: target)
            view.languageSettings = LanguageSettings(defaults: UserDefaults(suiteName: "TyprSpaceLanguageCodeTests-\(UUID().uuidString)"))
            view.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
            view.prepareForField()
            view.layoutIfNeeded()
            model.hasFullAccess = true
            model.dictationLanguage = "de-DE"
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(view.plane.typrSpaceCode, "DE", "\(type.rawValue)")
            XCTAssertEqual(view.plane.spaceLabel, model.languageSummary, "\(type.rawValue): upstream's label is unchanged")
            XCTAssertNotNil(TyprJoinedSpaceKey(layout: view.engine.layout, enabled: true), "\(type.rawValue): drawn on the joined key")
        }
    }
}
