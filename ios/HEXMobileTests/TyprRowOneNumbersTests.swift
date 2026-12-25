import UIKit
import XCTest
@testable import HEX

@MainActor
final class TyprRowOneNumbersTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "TyprRowOneNumbersTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        KeyboardFlicks.onPhone = true
    }

    override func tearDown() async throws {
        KeyboardFlicks.onPhone = false
        TyprKeycaps.designOverride = nil
        defaults.removePersistentDomain(forName: suiteName)
    }

    private struct Stage {
        let name: String
        let width: CGFloat
        var posture: KeyboardPosture = .phone
        var windowInset: CGFloat = 0
        var joined = false
    }

    private let stages = [
        Stage(name: "iPhone SE", width: 320),
        Stage(name: "iPhone", width: 402),
        Stage(name: "iPhone mini", width: 375),
        Stage(name: "Duo folded", width: 452, posture: .cover, windowInset: 7),
        Stage(name: "Duo split", width: 801, posture: .unfoldedWide, windowInset: 75),
        Stage(name: "Duo unfolded, joined", width: 801, posture: .unfoldedWide, windowInset: 75, joined: true),
        Stage(name: "Duo unfolded and turned", width: 655, posture: .unfoldedTall, windowInset: 7),
    ]

    private func layout(_ stage: Stage, _ language: KeyboardLanguage, layer: KeyboardLayer = .letters) -> KeyboardLayout {
        KeyboardLayout(
            width: stage.width, layer: layer, language: language, posture: stage.posture,
            windowInset: stage.windowInset, joinsUnfoldedKeyboard: stage.joined
        )
    }

    private func flicks(_ layout: KeyboardLayout, row: Int = 0) -> [String] {
        layout.keys.filter { $0.row == row && $0.character != nil }
            .sorted { $0.frame.minX < $1.frame.minX }
            .map { ($0.character ?? "") + ($0.flick ?? "") }
    }

    private func keyboard(_ stage: Stage, _ language: KeyboardLanguage = .german, swipes: Bool = false) throws -> (FixtureTextTarget, KeyboardKeyPlaneView) {
        let field = FixtureTextTarget(text: "")
        field.autocapitalizationType = UITextAutocapitalizationType.none
        let engine = FullKeyboardEngine(
            suggestionExecution: .immediate, target: field,
            autocorrect: AutocorrectEngine(learnedWords: LearnedWordsStore(defaults: defaults))
        )
        engine.width = stage.width
        engine.posture = stage.posture
        engine.windowInset = stage.windowInset
        engine.joinsUnfoldedKeyboard = stage.joined
        engine.language = language
        engine.configureForField()
        let plane = KeyboardKeyPlaneView(engine: engine)
        plane.frame = CGRect(x: 0, y: 0, width: stage.width, height: engine.layout.totalHeight)
        if swipes {
            plane.swipe = SwipeTyping(engine: engine, model: try XCTUnwrap(TypingDecoderModel.bundled(language.rawValue)))
        }
        return (field, plane)
    }

    private func touch(_ points: [CGPoint], liftAt lift: CGPoint? = nil, on plane: KeyboardKeyPlaneView) {
        var time: TimeInterval = 0
        func sample(_ point: CGPoint) -> TypingLogTouchSample {
            time += 0.008
            return TypingLogTouchSample(point: point, timestamp: time)
        }
        plane.began(id: 1, sample: sample(points[0]))
        for point in points.dropFirst() { plane.moved(id: 1, sample: sample(point)) }
        plane.ended(id: 1, sample: sample(lift ?? points[points.count - 1]))
    }

    private func clear(_ field: FixtureTextTarget, _ plane: KeyboardKeyPlaneView) {
        while field.hasText { field.deleteBackward() }
        plane.engine.textDidChange()
    }

    private func pull(_ key: KeyboardKey, by dy: CGFloat, dx: CGFloat = 0) -> [CGPoint] {
        (0...8).map { CGPoint(x: key.frame.midX + dx * CGFloat($0) / 8, y: key.frame.midY + dy * CGFloat($0) / 8) }
    }

    // MARK: - Layout

    func testLongerRowsCarryDigitsOnTheirFirstTenLetters() {
        let german = ["q1", "w2", "e3", "r4", "t5", "z6", "u7", "i8", "o9", "p0", "ü"]
        XCTAssertEqual(flicks(layout(stages[1], .german)), german)
        for language in [KeyboardLanguage.norwegian, .swedish] {
            XCTAssertEqual(flicks(layout(stages[1], language)).suffix(2), ["p0", "å"], "\(language)")
        }
        XCTAssertEqual(flicks(layout(stages[1], .russian)), ["й1", "ц2", "у3", "к4", "е5", "н6", "г7", "ш8", "щ9", "з0", "х"])
        XCTAssertEqual(flicks(layout(stages[1], .ukrainian)).prefix(11), ["й1", "ц2", "у3", "к4", "е5", "н6", "г7", "ш8", "щ9", "з0", "х"])
        XCTAssertEqual(flicks(layout(stages[1], .greek)), ["ε", "ρ", "τ", "υ", "θ", "ι", "ο", "π", "\u{00B4}"], "too few letters")
        let dvorak = KeyboardLayout(width: 402, letters: .dvorak)
        XCTAssertTrue(dvorak.keys.allSatisfy { $0.flick == nil })
    }

    func testEveryUprightPostureCarriesTheDigits() {
        for stage in stages {
            let english = layout(stage, .english)
            XCTAssertTrue(english.flicksHere, stage.name)
            XCTAssertEqual(flicks(english), ["q1", "w2", "e3", "r4", "t5", "y6", "u7", "i8", "o9", "p0"], stage.name)
            let german = layout(stage, .german)
            XCTAssertEqual(german.isSplit, stage.posture == .unfoldedWide && !stage.joined)
            let expected = german.isSplit
                ? ["q1", "w2", "e3", "r4", "t5", "z6", "z6", "u7", "i8", "o9", "p0", "ü"]
                : ["q1", "w2", "e3", "r4", "t5", "z6", "u7", "i8", "o9", "p0", "ü"]
            XCTAssertEqual(flicks(german), expected, stage.name)
            XCTAssertTrue(german.keys.allSatisfy { $0.row == 0 || $0.flick == nil }, stage.name)
            XCTAssertTrue(layout(stage, .german, layer: .numbers).keys.allSatisfy { $0.flick == nil }, stage.name)
        }
    }

    func testLandscapeAndTheDockedIPadStayAsTheyAre() {
        for posture in [KeyboardPosture.phone, .cover, .unfoldedWide, .unfoldedTall] {
            let turned = KeyboardLayout(width: 874, orientation: .landscape, language: .german, posture: posture)
            XCTAssertFalse(turned.flicksHere)
            XCTAssertTrue(turned.keys.allSatisfy { $0.flick == nil })
        }
        let pad = KeyboardLayout(width: 744, language: .german, pad: .docked(.mini))
        KeyboardFlicks.onPhone = false
        XCTAssertEqual(pad.keys, KeyboardLayout(width: 744, language: .german, pad: .docked(.mini)).keys)
        XCTAssertTrue(layout(stages[4], .german).keys.allSatisfy { $0.flick == nil }, "off")
    }

    func testAKeyboardViewBuiltBeforeAnotherOneTurnedTheSettingOnCatchesUp() throws {
        let settings = FullKeyboardSettings()
        let stored = settings.rowOneNumbers
        defer { settings.rowOneNumbers = stored }
        settings.rowOneNumbers = false
        func makeView() -> FullKeyboardView {
            let view = FullKeyboardView(model: KeyboardViewModel(), target: FixtureTextTarget())
            view.frame = CGRect(x: 0, y: 0, width: 402, height: view.preferredHeight)
            view.layoutIfNeeded()
            view.syncRowOneNumbers()
            return view
        }
        let first = makeView()
        let second = makeView()
        settings.rowOneNumbers = true
        second.syncRowOneNumbers()
        first.syncRowOneNumbers()
        XCTAssertEqual(second.engine.layout.key(.character("e"))?.flick, "3")
        XCTAssertEqual(first.engine.layout.key(.character("e"))?.flick, "3")
    }

    // MARK: - Typing

    func testAShortPullTypesTheDigitAndATapTheLetter() throws {
        for stage in stages {
            for swipes in [false, true] {
                let (field, plane) = try keyboard(stage, swipes: swipes)
                let row = plane.engine.layout.keys.filter { $0.row == 0 && $0.flick != nil }
                XCTAssertGreaterThanOrEqual(row.count, 10, stage.name)
                for key in row {
                    let digit = try XCTUnwrap(key.flick)
                    clear(field, plane)
                    touch(pull(key, by: 20, dx: 5), on: plane)
                    XCTAssertEqual(field.text, digit, "\(stage.name), swipes \(swipes)")
                    clear(field, plane)
                    touch(pull(key, by: 0), on: plane)
                    XCTAssertEqual(field.text, key.character, "\(stage.name), swipes \(swipes)")
                }
            }
        }
    }

    func testAPullCountsToWhereTheFingerLifts() throws {
        let (field, plane) = try keyboard(stages[1])
        let e = try XCTUnwrap(plane.engine.layout.key(.character("e")))
        let start = CGPoint(x: e.frame.midX, y: e.frame.midY)
        touch([start, CGPoint(x: start.x, y: start.y + 10)], liftAt: CGPoint(x: start.x, y: start.y + 24), on: plane)
        XCTAssertEqual(field.text, "3")
        clear(field, plane)
        touch([start], liftAt: CGPoint(x: start.x, y: start.y + 24), on: plane)
        XCTAssertEqual(field.text, "3")
        clear(field, plane)
        touch(pull(e, by: 24), liftAt: CGPoint(x: start.x, y: start.y + 6), on: plane)
        XCTAssertEqual(field.text, "e", "pulled back up")
    }

    func testAFastPullIsNotASwipe() throws {
        for stage in stages {
            let (field, plane) = try keyboard(stage, swipes: true)
            let e = try XCTUnwrap(plane.engine.layout.key(.character("e")))
            let start = CGPoint(x: e.frame.midX, y: e.frame.midY)
            touch([start, CGPoint(x: start.x + 4, y: start.y + 58), CGPoint(x: start.x + 4, y: start.y + 62)], on: plane)
            XCTAssertEqual(field.text, "3", stage.name)
        }
    }

    private static let words: [KeyboardLanguage: [String]] = [
        .german: """
        es er ist in im ihr ich ihm ihn und um uns unter unser immer oder ob ohne oft wir was wer wie wo wenn \
        warum war waren wird werden will tag tun tut teil rot rede reden reise ruf erde erst etwas essen \
        eine einen zu zum zur zeit zehn zwei zug quer platz post ok wasser weg weil welt wetter ende eis uhu
        """.split(separator: " ").map(String.init),
        .english: """
        it is in i'm if into its the to that this they then time too two we was were with what when who why \
        will want red read real right run rest ride ok on one or our of off old only open up us use used \
        under until you your yes yet eat easy each even ever end every put play people place point quite uh
        """.split(separator: " ").map(String.init),
    ]

    /// On the narrowest keys these are a straight line down to the next row, or down and back up.
    private static let pulledWords = ["iPhone SE english": ["ok", "uh"], "iPhone SE german": ["uhu"]]

    private func swiped(_ stage: Stage, _ language: KeyboardLanguage, digits: Bool) throws -> [String] {
        KeyboardFlicks.onPhone = digits
        let (field, plane) = try keyboard(stage, language, swipes: true)
        return try XCTUnwrap(Self.words[language]).map { word in
            clear(field, plane)
            touch(SwipePath.through(word, keys: plane.engine.swipeKeys), on: plane)
            return field.text
        }
    }

    func testSwipesFromRowOneStillTypeTheirWord() throws {
        for stage in stages {
            for language in [KeyboardLanguage.german, .english] {
                let words = try XCTUnwrap(Self.words[language])
                let off = try swiped(stage, language, digits: false)
                let on = try swiped(stage, language, digits: true)
                let lost = words.indices.filter {
                    let right = on[$0].lowercased() == words[$0]
                    return !right && (off[$0].lowercased() == words[$0] || on[$0].contains(where: \.isNumber))
                }
                XCTAssertEqual(lost.map { words[$0] }, Self.pulledWords["\(stage.name) \(language)"] ?? [], "\(stage.name), \(language): \(lost.map { on[$0] })")
            }
        }
    }

    func testSlantedAndCurvedPullsTypeTheDigit() throws {
        for stage in stages {
            for language in [KeyboardLanguage.german, .english] {
                let (field, plane) = try keyboard(stage, language, swipes: true)
                var missed: [String] = []
                for key in plane.engine.layout.keys where key.row == 0 && key.flick != nil {
                    for length: CGFloat in [20, 45, 75] {
                        for degrees: CGFloat in [-15, 0, 15] {
                            for bend: CGFloat in [-0.08, 0, 0.08] {
                                for steps in [2, 6] {
                                    let points = (0...steps).map { step -> CGPoint in
                                        let t = CGFloat(step) / CGFloat(steps)
                                        let dx = length * (tan(degrees * .pi / 180) * t + 4 * bend * t * (1 - t))
                                        return CGPoint(x: key.frame.midX + dx, y: key.frame.midY + length * t)
                                    }
                                    clear(field, plane)
                                    touch(points, on: plane)
                                    if field.text != key.flick {
                                        missed.append("\(key.label) \(length) pt, \(degrees)°, bend \(bend), \(steps) steps: \(field.text)")
                                    }
                                }
                            }
                        }
                    }
                }
                XCTAssertEqual(missed, [], "\(stage.name), \(language)")
            }
        }
    }

    // MARK: - Drawing

    private struct Bitmap: Equatable {
        static let scale = 3
        let width: Int
        let bytes: [UInt8]

        @MainActor init(_ view: UIView) throws {
            let format = UIGraphicsImageRendererFormat()
            format.scale = CGFloat(Self.scale)
            format.preferredRange = .standard
            let image = try XCTUnwrap(
                UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in view.draw(view.bounds) }.cgImage
            )
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            width = image.width
            self.bytes = bytes
        }

        func changes(from other: Bitmap, in rect: CGRect) -> CGRect {
            let scale = CGFloat(Self.scale)
            let columns = Int(rect.minX * scale)..<Int(rect.maxX * scale)
            let unchanged = (Int(rect.minY * scale)..<Int(rect.maxY * scale)).allSatisfy { y in
                let row = offset(columns.lowerBound, y)..<offset(columns.upperBound, y)
                return bytes[row] == other.bytes[row]
            }
            return unchanged ? .null : pixels(in: rect) { x, y in differ(offset(x, y), other, offset(x, y)) }
        }

        /// The pixels in the mechanical labels' own colour, which no part of a keycap comes near.
        func ink(in rect: CGRect, dark: Bool) -> CGRect {
            let label = dark ? 0x92 : 0x6A
            return pixels(in: rect) { x, y in abs(Int(bytes[offset(x, y)]) - label) < 40 }
        }

        private func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

        private func differ(_ i: Int, _ other: Bitmap, _ j: Int) -> Bool {
            (0..<3).contains { abs(Int(bytes[i + $0]) - Int(other.bytes[j + $0])) > 24 }
        }

        private func pixels(in rect: CGRect, where matches: (Int, Int) -> Bool) -> CGRect {
            let scale = CGFloat(Self.scale)
            var found = CGRect.null
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) where matches(x, y) {
                    found = found.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1 / scale, height: 1 / scale))
                }
            }
            return found
        }
    }

    private func bitmap(_ stage: Stage, dark: Bool, capitals: Bool, digits: Bool) throws -> (Bitmap, KeyboardLayout) {
        KeyboardFlicks.onPhone = digits
        let (_, plane) = try keyboard(stage)
        plane.palette = FullKeyboardPalette(isDark: dark)
        if capitals {
            let shift = try XCTUnwrap(plane.engine.layout.key(.shift)).frame
            plane.engine.touchBegan(id: 2, at: CGPoint(x: shift.midX, y: shift.midY))
            plane.engine.touchEnded(id: 2, at: CGPoint(x: shift.midX, y: shift.midY))
        }
        return (try Bitmap(plane), plane.engine.layout)
    }

    func testMechanicalDigitsSitInTheKeycapsUpperRightCorner() throws {
        TyprKeycaps.designOverride = true
        for stage in stages {
            for (dark, capitals) in [(false, false), (true, false), (false, true)] {
                let (off, _) = try bitmap(stage, dark: dark, capitals: capitals, digits: false)
                let (on, layout) = try bitmap(stage, dark: dark, capitals: capitals, digits: true)
                for key in layout.keys where key.row >= 0 && key.kind != .hex {
                    let context = "\(stage.name), dark \(dark), capitals \(capitals), \(key.label)"
                    let changed = on.changes(from: off, in: key.frame)
                    guard key.flick != nil else {
                        XCTAssertTrue(changed.isNull, context)
                        continue
                    }
                    let face = TyprMechanicalKeycap(isDark: dark).faceRect(key.frame)
                    XCTAssertFalse(changed.isNull, context)
                    XCTAssertTrue(face.contains(changed), "\(context): \(changed) on \(face)")
                    XCTAssertTrue(off.ink(in: changed, dark: dark).isNull, "\(context): on the letter")
                    XCTAssertGreaterThan(changed.minX, face.midX, context)
                    XCTAssertLessThan(changed.maxY, face.minY + face.height * 0.3, context)
                    XCTAssertGreaterThan(changed.height, 4.5, context)
                }
            }
        }
    }

    func testAPulledMechanicalDigitTravelsToTheMiddle() throws {
        TyprKeycaps.designOverride = true
        let (_, plane) = try keyboard(stages[1])
        let r = try XCTUnwrap(plane.engine.layout.key(.character("r")))
        let face = TyprMechanicalKeycap(isDark: false).faceRect(r.frame)
        func ink(pulledBy dy: CGFloat) throws -> CGRect {
            let start = CGPoint(x: r.frame.midX, y: r.frame.midY)
            plane.engine.touchBegan(id: 1, at: start)
            plane.engine.touchMoved(id: 1, to: CGPoint(x: start.x, y: start.y + dy))
            defer { plane.engine.cancelAllTouches() }
            return try Bitmap(plane).ink(in: face, dark: false)
        }
        let half = try ink(pulledBy: KeyboardFlicks.start + KeyboardFlicks.travel / 2)
        let full = try ink(pulledBy: KeyboardFlicks.start + KeyboardFlicks.travel)
        XCTAssertGreaterThan(half.midX, face.midX + 1)
        XCTAssertLessThan(half.midY, face.midY - 2)
        XCTAssertGreaterThan(full.height, half.height)
        XCTAssertEqual(full.midX, face.midX, accuracy: 2)
        XCTAssertEqual(full.midY, face.midY, accuracy: 3)
    }
}
