import UIKit
import XCTest
@testable import HEX

@MainActor
final class TyprWideSplitSuggestionsTests: XCTestCase {
    override func tearDown() async throws {
        TyprWideSplitSuggestions.enabledOverride = nil
        TyprWideSplitSuggestions.shrinksWords = false
    }

    /// A split keyboard with halves 250 pt wide and 300 pt apart in an 800 pt bar.
    private let split = SplitGeometry(leftEdge: 250, rightEdge: 550)
    private let barMinX: CGFloat = 0
    private let barMaxX: CGFloat = 800

    func testOffByDefaultAndPersists() throws {
        let suite = "TyprWideSplitSuggestionsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(TyprSettings(defaults: defaults).wideSplitSuggestions)
        XCTAssertFalse(TyprSettings(defaults: nil).wideSplitSuggestions)
        TyprSettings(defaults: defaults).wideSplitSuggestions = true
        XCTAssertTrue(TyprSettings(defaults: defaults).wideSplitSuggestions)
    }

    func testOffKeepsUpstreamsEdges() {
        XCTAssertEqual(
            TyprWideSplitSuggestions.rightBarMinX(split: split, barMaxX: barMaxX, enabled: false),
            split.rightEdge - SplitGeometry.stripLead
        )
        XCTAssertEqual(
            TyprWideSplitSuggestions.leftBarMaxX(split: split, barMinX: barMinX, enabled: false),
            split.leftEdge + SplitGeometry.stripLead
        )
    }

    func testOnWidensTowardTheMiddleUpToTheCap() {
        let minX = TyprWideSplitSuggestions.rightBarMinX(split: split, barMaxX: barMaxX, enabled: true)
        XCTAssertLessThan(minX, split.rightEdge - SplitGeometry.stripLead, "wider than upstream")
        XCTAssertEqual(barMaxX - minX, 250 * TyprWideSplitSuggestions.maxHalfWidths, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(minX, split.middle, "never over the left half")

        let maxX = TyprWideSplitSuggestions.leftBarMaxX(split: split, barMinX: barMinX, enabled: true)
        XCTAssertEqual(maxX - barMinX, 250 * TyprWideSplitSuggestions.maxHalfWidths, accuracy: 0.001)
        XCTAssertLessThanOrEqual(maxX, split.middle)
    }

    func testANarrowMiddleCapsTheBarAtIt() {
        let close = SplitGeometry(leftEdge: 380, rightEdge: 420)
        XCTAssertEqual(TyprWideSplitSuggestions.rightBarMinX(split: close, barMaxX: barMaxX, enabled: true), close.rightEdge - SplitGeometry.stripLead)
        let mid = SplitGeometry(leftEdge: 320, rightEdge: 480)
        XCTAssertEqual(TyprWideSplitSuggestions.rightBarMinX(split: mid, barMaxX: barMaxX, enabled: true), mid.middle)
    }

    func testWordsShrinkToFitButNeverGrowOrGoBelowTheFloor() {
        XCTAssertEqual(TyprWideSplitSuggestions.fittingSize(widthAtSmall: 80, maxWidth: 100), 15)
        XCTAssertEqual(TyprWideSplitSuggestions.fittingSize(widthAtSmall: 120, maxWidth: 100), 12.5)
        XCTAssertEqual(TyprWideSplitSuggestions.fittingSize(widthAtSmall: 400, maxWidth: 100), TyprWideSplitSuggestions.minFontSize)
    }

    func testSmallFontIsUpstreamsUnlessTheBarIsWidened() {
        let long = "Donaudampfschifffahrtsgesellschaft"
        TyprWideSplitSuggestions.shrinksWords = false
        XCTAssertEqual(TyprWideSplitSuggestions.smallFont(for: long, fitting: 60).pointSize, 15)
        TyprWideSplitSuggestions.shrinksWords = true
        XCTAssertLessThan(TyprWideSplitSuggestions.smallFont(for: long, fitting: 60).pointSize, 15)
        XCTAssertEqual(TyprWideSplitSuggestions.smallFont(for: "ok", fitting: 60).pointSize, 15)
    }
}

extension FullKeyboardEngineTests {
    /// On the Duo's split keyboard the bar grows left from the right half but stays clear of
    /// the left one; off, and on the joined keyboard, it is upstream's.
    func testTyprWideSplitSuggestionsWidensOnlyTheSplitBar() throws {
        defer { TyprWideSplitSuggestions.enabledOverride = nil }
        engine.posture = .unfoldedWide
        engine.windowInset = 75
        engine.width = 801
        let layout = engine.layout
        let split = try XCTUnwrap(layout.split)

        TyprWideSplitSuggestions.enabledOverride = false
        let upstream = layout.stripBarFrame
        XCTAssertEqual(upstream.minX, split.rightEdge - SplitGeometry.stripLead, accuracy: 0.001)
        XCTAssertFalse(TyprWideSplitSuggestions.widens(layout))

        TyprWideSplitSuggestions.enabledOverride = true
        let wide = layout.stripBarFrame
        XCTAssertTrue(TyprWideSplitSuggestions.widens(layout))
        XCTAssertEqual(wide.maxX, upstream.maxX, accuracy: 0.001, "anchored to the right half")
        XCTAssertGreaterThan(wide.width, upstream.width)
        XCTAssertGreaterThanOrEqual(wide.minX, split.middle)
        XCTAssertLessThan(wide.width, layout.width - 2 * layout.horizontalInset, "never the whole width")
        XCTAssertEqual(layout.stripSlotFrames.count, 3)
        XCTAssertTrue(layout.stripSlotFrames.allSatisfy { $0.minX >= split.middle })

        engine.posture = .phone
        engine.windowInset = 0
        engine.width = 393
        TyprWideSplitSuggestions.enabledOverride = true
        let joinedOn = engine.layout.stripBarFrame
        TyprWideSplitSuggestions.enabledOverride = false
        XCTAssertEqual(joinedOn, engine.layout.stripBarFrame)
        XCTAssertFalse(TyprWideSplitSuggestions.widens(engine.layout))
    }
}
