import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

struct SmartRedactionTests {
    private let crop = CGRect(x: 40, y: 100, width: 400, height: 200)

    @Test func keepsTheJapanesePostcodeAndMapsFullWidthEmailBackToTheOriginalRange() throws {
        let detector = try PersonalInfoDetector()
        let address = "住所〒100-0001 東京都千代田区千代田1-1"
        let email = "✉️ 連絡先：info＠example.com、電話：090-1234-5678"
        #expect(detector.ranges(in: address).map { String(address[$0]) } == ["〒100-0001 東京都千代田区千代田1-1"])
        #expect(detector.ranges(in: email).map { String(email[$0]) } == ["info＠example.com", "090-1234-5678"])
    }

    @Test(arguments: ["東京都千代田区千代田1-1", "東京都 千代田区 千代田1-1"], ["／電話：", "｜TEL：", " TEL ", "電話"])
    func keepsThePhoneSeparateFromTheJapaneseAddress(street: String, separator: String) throws {
        let detector = try PersonalInfoDetector()
        let address = "〒100-0001 " + street
        let phone = "090-1234-5678"
        let text = address + separator + phone
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address, phone])
    }

    @Test(arguments: ["メール：", "メール ", "メールアドレス：", "メール"])
    func keepsMailInBuildingNamesAndSeparatesTheNextEmail(label: String) throws {
        let detector = try PersonalInfoDetector()
        let address = "〒100-0001 東京都千代田区千代田1-1 グランメール205号室"
        let email = "info@example.com"
        let text = address + label + email
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address, email])
    }

    @Test(arguments: [
        "〒100-0001 東京都千代田区千代田1-1",
        "〒105-0011 東京都港区芝公園 4-2-8",
        "〒100-0001 東京都千代田区千代田 1丁目2番3号",
        "〒100-0001 東京都千代田区千代田1-1 123号室",
        "〒100-0001 東京都千代田区千代田1-1 千代田マンション205号室",
        "〒100-0001 東京都千代田区千代田1-1 千代田マンション 205号室",
        "〒100-0001 東京都千代田区千代田1-1 グランメール　205 号室",
        "〒100-0001 東京都千代田区千代田1-1 グランメール205号室",
    ], ["（090-1234-5678）", "・090-1234-5678"])
    func includesTheHouseAndRoomNumberButNotThePhone(address: String, phone: String) throws {
        let detector = try PersonalInfoDetector()
        let text = address + phone
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address, "090-1234-5678"])
    }

    @Test func includesTheRoomWhenVisionSplitsItFromTheBuildingName() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("〒100-0001 東京都千代田区千代田1-1", CGRect(x: 0, y: 0.5, width: 0.46, height: 0.1)),
            .init("千代田マンション", CGRect(x: 0.48, y: 0.5, width: 0.22, height: 0.1)),
            .init("205号室", CGRect(x: 0.72, y: 0.5, width: 0.15, height: 0.1)),
        ]
        let boxes = try SmartRedaction.personalInfo.boxes(in: fragments, visibleRect: crop, excluding: [])
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 50, y: 190)))
        #expect(match.contains(CGPoint(x: 380, y: 190)))
    }

    @Test(arguments: ["james.o'brien @ example.com", "james.o'brien＠example.com", "o’connor　＠example.co.jp"])
    func keepsTheWholeEmailWhenItContainsAnApostrophe(email: String) throws {
        let detector = try PersonalInfoDetector()
        let text = "✉️ 連絡先：" + email + "、電話：090-1234-5678"
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [email, "090-1234-5678"])
    }

    @Test func joinsNearbyEmailFragmentsWithoutCrossingColumnsOrRows() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("@example.com", CGRect(x: 0.3, y: 0.8, width: 0.4, height: 0.1)),
            .init("info", CGRect(x: 0.1, y: 0.8, width: 0.1, height: 0.1)),
            .init("info", CGRect(x: 0, y: 0.5, width: 0.1, height: 0.1)),
            .init("@example.com", CGRect(x: 0.7, y: 0.5, width: 0.3, height: 0.1)),
            .init("info", CGRect(x: 0.1, y: 0.3, width: 0.1, height: 0.1)),
            .init("@example.com", CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.1)),
        ]
        let boxes = try SmartRedaction.personalInfo.boxes(in: fragments, visibleRect: crop, excluding: [])
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 85, y: 130)))
        #expect(match.contains(CGPoint(x: 310, y: 130)))
    }

    @Test(arguments: [true, false], ["@", "＠"])
    func findsTheSameEmailAcrossSplitFragments(splitSource: Bool, atSign: String) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("info@example.com", CGRect(x: 0.1, y: 0.8, width: 0.6, height: 0.1)),
            .init("info", CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.1)),
            .init(atSign, CGRect(x: 0.22, y: 0.5, width: 0.06, height: 0.1)),
            .init("example.com", CGRect(x: 0.3, y: 0.5, width: 0.4, height: 0.1)),
            .init("info ＠ example.com", CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: splitSource ? 175 : 115, width: 250, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 2)
        for y in [splitSource ? 130 : 190, 250] {
            #expect(boxes.contains { $0.contains(CGPoint(x: 85, y: y)) && $0.contains(CGPoint(x: 315, y: y)) })
        }
    }

    @Test func aSingleNameDoesNotMatchAcrossWordsOrColumns() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("ANN", CGRect(x: 0, y: 0.8, width: 0.1, height: 0.1)),
            .init("AN", CGRect(x: 0, y: 0.6, width: 0.1, height: 0.1)),
            .init("N", CGRect(x: 0.9, y: 0.6, width: 0.1, height: 0.1)),
            .init("AN N", CGRect(x: 0, y: 0.4, width: 0.2, height: 0.1)),
            .init("ANN", CGRect(x: 0, y: 0.2, width: 0.1, height: 0.1)),
        ]
        let source = CGRect(x: 40, y: 115, width: 50, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        #expect(boxes.first?.contains(CGPoint(x: 50, y: 250)) == true)
    }

    @Test(arguments: [true, false])
    func readsOnlyTheCoveredPrefixOfAWord(hasCharacterBoxes: Bool) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Annabelle", CGRect(x: 0.1, y: 0.8, width: 0.45, height: 0.1)),
            .init("Ann", CGRect(x: 0.7, y: 0.8, width: 0.15, height: 0.1)),
            .init("Ann", CGRect(x: 0.1, y: 0.5, width: 0.15, height: 0.1)),
            .init("Belle", CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.1)),
        ]
        // A proportionally spaced prefix can extend past the word's midpoint.
        let source = CGRect(x: 75, y: 115, width: hasCharacterBoxes ? 100 : 65, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        ) { fragment in
            #expect(fragment.text == "Annabelle")
            return hasCharacterBoxes ? annabelleBoxes(in: fragment.bounds) : nil
        }
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: 350, y: 130)) == true)
        #expect(boxes.last?.contains(CGPoint(x: 110, y: 190)) == true)
    }

    @Test(arguments: [true, false])
    func limitsTheDestinationToTheMatchingPrefix(hasCharacterBoxes: Bool) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Ann", CGRect(x: 0.1, y: 0.8, width: 0.15, height: 0.1)),
            .init("Annabelle", CGRect(x: 0.1, y: 0.5, width: 0.45, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 70, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        ) { fragment in
            #expect(fragment.text == "Annabelle")
            return hasCharacterBoxes ? annabelleBoxes(in: fragment.bounds) : nil
        }
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        let endOfAnn: CGFloat = hasCharacterBoxes ? 176 : 140
        #expect(match.contains(CGPoint(x: endOfAnn - 1, y: 190)))
        #expect(!match.contains(CGPoint(x: endOfAnn + 1, y: 190)))
        #expect(match.minX < 80)
    }

    private func annabelleBoxes(in bounds: CGRect) -> [CGRect] {
        let edges: [CGFloat] = [0.1, 0.18, 0.26, 0.34, 0.38, 0.42, 0.46, 0.48, 0.52, 0.55]
        return zip(edges, edges.dropFirst()).map { left, right in
            CGRect(x: left, y: bounds.minY, width: right - left, height: bounds.height)
        }
    }

    @Test func ignoresTheSpaceBoxWhenMatchingPartsOfTwoWords() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Ann Lee", CGRect(x: 0.1, y: 0.8, width: 0.35, height: 0.1)),
            .init("JoAnn LeeAnn", CGRect(x: 0.1, y: 0.5, width: 0.6, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 150, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        ) { fragment in
            fragment.text.enumerated().map { index, character in
                if character.isWhitespace { return fragment.bounds }
                return CGRect(x: 0.1 + CGFloat(index) * 0.05, y: 0.5, width: 0.05, height: 0.1)
            }
        }
        let match = try #require(boxes.first)
        #expect(abs(match.minX - 120) <= 1)
        #expect(abs(match.maxX - 260) <= 1)
    }

    @Test func reusesCharacterBoxesForOtherOccurrencesInTheSourceWord() throws {
        let fragment = TextRecognizer.Fragment("AnnAnnAnn", CGRect(x: 0.1, y: 0.8, width: 0.45, height: 0.1))
        let source = CGRect(x: 75, y: 115, width: 65, height: 30)
        var reads = 0
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: [fragment], visibleRect: crop, excluding: [source]
        ) { _ in
            reads += 1
            return nil
        }
        #expect(reads == 1)
        #expect(boxes.count == 2)
        let middle = try #require(boxes.first)
        #expect(middle.contains(CGPoint(x: 170, y: 130)))
        #expect(!middle.contains(CGPoint(x: 138, y: 130)))
        #expect(!middle.contains(CGPoint(x: 202, y: 130)))
        #expect(boxes.last?.contains(CGPoint(x: 230, y: 130)) == true)
    }

    @Test func findsSpacedEmailAddressesWithoutShiftingLaterMatches() throws {
        let detector = try PersonalInfoDetector()
        let text = "✉️ info @ example.com、team+qa　＠example.co.jp、電話：090-1234-5678"
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [
            "info @ example.com", "team+qa　＠example.co.jp", "090-1234-5678",
        ])
    }

    @Test func ignoresAlreadyRedactedTextExtendingPastTheCrop() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("left@example.com", CGRect(x: -0.01, y: 0.5, width: 0.4, height: 0.1)),
            .init("right@example.com", CGRect(x: 0.7, y: 0.5, width: 0.31, height: 0.1)),
            .init("top@example.com", CGRect(x: 0.2, y: 0.91, width: 0.6, height: 0.1)),
            .init("bottom@example.com", CGRect(x: 0.2, y: -0.01, width: 0.6, height: 0.1)),
        ]
        let search = SmartRedaction.personalInfo
        let boxes = try search.boxes(in: fragments, visibleRect: crop, excluding: [])
        #expect(boxes.count == 4)
        #expect(try search.boxes(in: fragments, visibleRect: crop, excluding: boxes).isEmpty)
    }

    @Test(arguments: [true, false])
    func matchesWholeNamesAcrossFragmentBoundaries(splitSource: Bool) throws {
        let whole: [TextRecognizer.Fragment] = [
            .init("Alice Smith", CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.1)),
        ]
        let split: [TextRecognizer.Fragment] = [
            .init("Smith", CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.1)),
            .init("Alice", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.1)),
        ]
        let other: [TextRecognizer.Fragment] = [
            .init("Alice", CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.1)),
            .init("Hughes", CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: splitSource ? 175 : 115, width: 210, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: whole + split + other, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 95, y: splitSource ? 130 : 190)))
        #expect(match.contains(CGPoint(x: 260, y: splitSource ? 130 : 190)))
    }

    @Test func findsContactDetailsInReadingOrderAndSkipsLinksAndExistingBoxes() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("090-1234-5678", CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.125)),
            .init("https://example.com", CGRect(x: 0, y: 0.5, width: 0.5, height: 0.125)),
            .init("hello@example.com", CGRect(x: 0, y: 0.875, width: 0.5, height: 0.125)),
            .init("other@example.com", CGRect(x: 0, y: 0, width: 0.5, height: 0.125)),
        ]
        let boxes = try SmartRedaction.personalInfo.boxes(
            in: fragments, visibleRect: crop,
            excluding: [CGRect(x: 40, y: 275, width: 200, height: 25)]
        )

        // Padded outwards, clipped to the crop, in original image points.
        #expect(boxes == [
            CGRect(x: 40, y: 100, width: 207, height: 29),
            CGRect(x: 233, y: 221, width: 207, height: 33),
        ])
    }

    @Test func onlySuggestsOtherOccurrencesOfTheCoveredText() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("株式会社パシャリ", CGRect(x: 0, y: 0.75, width: 0.5, height: 0.125)),
            .init("株式会社パシャリ", CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.125)),
            .init("別の会社", CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.125)),
            .init("株式会社パシャリ", CGRect(x: 0, y: 0, width: 0.5, height: 0.125)),
        ]
        let source = CGRect(x: 35, y: 120, width: 210, height: 35)
        let existing = CGRect(x: 40, y: 275, width: 200, height: 25)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source, existing]
        )

        #expect(boxes == [CGRect(x: 233, y: 171, width: 207, height: 33)])
    }

    @Test func noReadableSourceDoesNotSuggestUnrelatedPersonalInfo() {
        let search = SmartRedaction.sameText(under: CGRect(x: 40, y: 250, width: 50, height: 20))
        #expect(throws: SmartRedaction.SearchError.noSourceText) {
            try search.boxes(
                in: [.init("hello@example.com", CGRect(x: 0, y: 0.75, width: 0.5, height: 0.125))],
                visibleRect: crop, excluding: []
            )
        }
    }
}

@MainActor
struct RedactionReviewTests {
    private let source = CGRect(x: 5, y: 5, width: 30, height: 10)
    private let boxes = [
        CGRect(x: 10, y: 25, width: 25, height: 10),
        CGRect(x: 45, y: 25, width: 25, height: 10),
        CGRect(x: 10, y: 45, width: 25, height: 10),
    ]

    @Test func usesTheLatestVisibleOrSelectedRedaction() {
        let model = makeModel()
        model.tool = .redact
        #expect(model.redactionSource == nil)
        model.add(.redaction(source))
        model.add(.redaction(boxes[0]))
        model.add(.blur(boxes[1]))
        #expect(model.redactionSource == boxes[0])
        model.tool = .select
        model.select(at: CGPoint(x: 15, y: 10))
        #expect(model.redactionSource == source)
        model.tool = .redact
        model.crop(to: CGRect(x: 0, y: 0, width: 100, height: 20))
        #expect(model.redactionSource == source)
    }

    @Test func previewsOnlyThenAppliesSelectedBoxesAsOneUndoStep() throws {
        let harness = CanvasHarness()
        harness.model.tool = .redact
        harness.model.add(.redaction(source))
        harness.model.redactionReview = RedactionReview(boxes: boxes)
        let black = TestImages.RGBA(red: 0, green: 0, blue: 0, alpha: 255)
        #expect(harness.renderedPixel(at: CGPoint(x: 10, y: 10)) == black)
        #expect(harness.renderedPixel(at: CGPoint(x: 20, y: 30)) != .blue)
        #expect(harness.shapes == [.redaction(source)])
        harness.click(at: CGPoint(x: 55, y: 30))
        #expect(harness.model.redactionReview?.selected == [0, 2])
        #expect(harness.renderedPixel(at: CGPoint(x: 55, y: 30)) == .blue)
        harness.press(keyCode: kVK_Return)

        #expect(harness.model.redactionReview == nil)
        #expect(harness.shapes == [.redaction(source), .redaction(boxes[0]), .redaction(boxes[2])])
        let image = try harness.model.flattened().image
        #expect(TestImages.pixel(of: image, x: 40, y: 60) == black)
        #expect(TestImages.pixel(of: image, x: 110, y: 60) == .blue)
        #expect(TestImages.pixel(of: image, x: 40, y: 100) == black)
        let applied = harness.model.document
        harness.model.undo()
        #expect(harness.shapes == [.redaction(source)])
        harness.model.redo()
        #expect(harness.model.document == applied)
    }

    @Test func reviewHandlesCroppedCoordinatesNavigationAndCancellation() {
        let harness = CanvasHarness()
        harness.model.add(.redaction(source))
        harness.model.crop(to: CGRect(x: 5, y: 20, width: 80, height: 40))
        let before = harness.model.document
        harness.model.redactionReview = RedactionReview(boxes: boxes)
        harness.click(at: CGPoint(x: 15, y: 10))
        #expect(harness.model.redactionReview?.selected == [1, 2])
        harness.press(keyCode: kVK_LeftArrow)
        #expect(harness.model.redactionReview?.currentBox == boxes.last)
        harness.press(keyCode: kVK_Space)
        #expect(harness.model.redactionReview?.selected == [1])
        harness.press(keyCode: kVK_RightArrow)
        #expect(harness.model.redactionReview?.currentBox == boxes.first)
        harness.model.redactionReview?.toggleAll()
        #expect(harness.model.redactionReview?.selected.count == 3)
        harness.model.redactionReview?.toggleAll()
        harness.press(keyCode: kVK_Return)
        #expect(harness.model.redactionReview?.selected.isEmpty == true)
        harness.canvas.undo(nil)
        harness.press(keyCode: kVK_Escape)
        #expect(harness.model.redactionReview == nil)
        #expect(harness.model.document == before)
        harness.model.undo()
        #expect(harness.model.document.cropRect == nil)
    }

    @Test func steppingThroughACroppedScrollCaptureRevealsTheNextMatch() throws {
        let screenshot = Screenshot(image: TestImages.make(width: 400, height: 8000), scale: 1, capturedAt: Date())
        let editor = AnnotationEditorWindowController(screenshot: screenshot)
        editor.model.crop(to: CGRect(x: 20, y: 1500, width: 350, height: 6000))
        editor.zoomToFit()
        let top = CGRect(x: 50, y: 1600, width: 100, height: 20)
        let bottom = CGRect(x: 50, y: 7400, width: 100, height: 20)
        editor.model.redactionReview = RedactionReview(boxes: [top, bottom])
        let scroll = try #require(editor.canvas.enclosingScrollView)
        let localTop = top.offsetBy(dx: -20, dy: -1500)
        let localBottom = bottom.offsetBy(dx: -20, dy: -1500)
        #expect(editor.canvas.visibleRect.contains(localTop))
        editor.model.redactionReview?.advance(by: 1)
        #expect(editor.canvas.visibleRect.contains(localBottom))

        // Selecting everything after scrolling by hand should not jump back.
        editor.canvas.scrollToVisible(localTop)
        let position = scroll.documentVisibleRect
        editor.model.redactionReview?.toggleAll()
        #expect(scroll.documentVisibleRect == position)
    }

    @Test func closingDuringSearchCancelsItAndKeepsTheOriginalBox() async throws {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.model.add(.redaction(source))
        var returned: Screenshot?
        editor.onClose = { returned = $0 }
        editor.onPin = { _ in Issue.record("Unconfirmed suggestions must not be exported") }
        let search = try #require(editor.model.startSmartRedaction(.personalInfo))
        #expect(editor.pinToScreen() == nil)
        editor.window.close()
        await search.value

        #expect(search.isCancelled)
        #expect(editor.model.redactionReview == nil)
        let image = try #require(returned?.image)
        #expect(TestImages.pixel(of: image, x: 20, y: 20) == .init(red: 0, green: 0, blue: 0, alpha: 255))
    }
}
