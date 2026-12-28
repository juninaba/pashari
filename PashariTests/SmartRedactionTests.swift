import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

struct SmartRedactionTests {
    private let crop = CGRect(x: 40, y: 100, width: 400, height: 200)

    @Test(arguments: [true, false], ["@", "＠"])
    func findsTheSameEmailAcrossSplitFragments(splitSource: Bool, atSign: String) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("info@example.com", CGRect(x: 0.1, y: 0.8, width: 0.6, height: 0.1)),
            .init("info", CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.1)),
            .init(atSign, CGRect(x: 0.22, y: 0.5, width: 0.06, height: 0.1)),
            .init("example.com", CGRect(x: 0.3, y: 0.5, width: 0.4, height: 0.1)),
            .init("info ＠ example . com", CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: splitSource ? 175 : 115, width: 250, height: 30)
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 2)
        for y in [splitSource ? 130 : 190, 250] {
            #expect(boxes.contains { $0.contains(CGPoint(x: 85, y: y)) && $0.contains(CGPoint(x: 315, y: y)) })
        }
    }

    @Test func findsMixedScriptCompanyNamesWithDifferentOCRSpacing() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("株式会社Pashari", CGRect(x: 0.1, y: 0.8, width: 0.6, height: 0.1)),
            .init("株式会社", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.1)),
            .init("Pashari", CGRect(x: 0.32, y: 0.5, width: 0.38, height: 0.1)),
            .init("株式会社 Pashari", CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 250, height: 30)
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 2)
        #expect(boxes.allSatisfy { $0.minX <= 80 && $0.maxX >= 320 })
    }

    private func readings(of source: String, in texts: [String]) throws -> [String] {
        let height = 1 / CGFloat(texts.count + 1)
        let fragments = ([source] + texts).enumerated().map { row, text in
            TextRecognizer.Fragment(
                text, CGRect(x: 0.1, y: 1 - CGFloat(row + 1) * height, width: 0.8, height: height * 0.5)
            )
        }
        let cover = SmartRedaction.imageRect(fragments[0].bounds, in: crop)
        let boxes = try SmartRedaction(source: cover).boxes(in: fragments, visibleRect: crop, excluding: [cover])
        return zip(texts, fragments.dropFirst()).filter { _, fragment in
            let rect = SmartRedaction.imageRect(fragment.bounds, in: crop)
            return boxes.contains { $0.minY < rect.midY && rect.midY < $0.maxY }
        }.map(\.0)
    }

    @Test(arguments: [
        ("髙橋 健一", ["高橋健一", "髙橋健一"]), ("高橋健一", ["髙橋 健一"]),
        ("山﨑 美穂", ["山崎 美穂", "山﨑 美穗"]), ("渡邊さくら", ["渡邉さくら", "渡辺さくら"]),
        ("邉\u{E0100}見", ["邉見", "辺見"]),
        ("ﾃﾞｻﾞｲﾝ商会", ["デザイン商会"]), ("(株)ABC", ["(株) ABC", "（株）ABC", "（株） ABC"]),
        ("ＡＢＣ－１２３", ["ABC-123", "ABC−123"]), ("(03) 1234-5678", ["（03） 1234－5678"]),
        ("O'Neill", ["O’Neill", "O’ Neill", "ONeill", "0'Neill"]), ("Isla O'Brien", ["Isla OBrien"]),
        ("ABC （東京）", ["ABC（東京）"]), ("ID：1042", ["ID : 1042", "ID: 1042"]),
    ])
    func matchesOtherFormsOfTheSameCharacters(source: String, others: [String]) throws {
        #expect(try readings(of: source, in: others) == others)
    }

    @Test(arguments: [
        ("Illinois Co.", ["Ilinois Co.", "linois Co.", "ilinois Co.", "lllinois Co.", "（linois Co.）", "担当はIlLinois Co.です"]),
        ("linois Co.", ["Illinois Co."]), ("William Hill", ["Wiliam Hil", "william HilL"]),
        ("PROJ-1042", ["PR0J-1O42", "PRO］-1042", "PROJ-l042"]), ("tanaka01", ["tanakaol", "tanaka0l"]),
        ("ニコニコ商店", ["二コニコ商店"]), ("カトウ工業", ["力トウエ業"]),
        ("株式会社サンプル", ["株式会社サンブル"]), ("Alice Smith", ["ALICE SMITH", "alice smith"]),
        ("Smith", ["SMITH"]),
    ])
    func matchesCommonMisreadings(source: String, others: [String]) throws {
        #expect(try readings(of: source, in: others) == others)
    }

    @Test(arguments: [
        ("田中", ["田村", "中田"]), ("山田 太郎", ["山田 次郎", "山中 太郎"]), ("斎藤", ["斉藤"]),
        ("PROJ-1042", ["PROJ-1043", "PROJ-1024", "PROJ-142"]), ("tanaka01", ["tanaka02", "tanaka10"]),
        ("090-1234-5678", ["090-1234-5679", "080-1234-5678"]), ("Room 111", ["Room 11", "Room 101"]),
        ("Phase III", ["Phase II", "Phase IV"]), ("Phase IIl", ["Phase Il"]),
        ("Neil", ["Nell", "Nail"]), ("ALI", ["All items"]), ("IKEA", ["lkea"]), ("ID: A11", ["ID: All"]), ("mail", ["mall"]), ("Ian", ["Lan", "ITALIAN", "italian"]),
        ("Will", ["will", "Bill", "Wall"]), ("AI", ["Al", "ai"]), ("‘AI’", ["Al"]), ("10", ["IO", "lo"]),
        ("A11", ["All"]), ("C10", ["CIO"]), ("ID-①", ["ID-⑩", "ID-10"]), ("PROJ-1041", ["PROJ-104|100"]),
        ("'Will'", ["will"]), ("(Will)", ["(will)", "( will )"]), ("Shell", ["She'll"]), ("5'11\"", ["511"]),
        ("荘司", ["庄司"]), ("藤田", ["滕田"]),
        ("バンク", ["パンク"]), ("一人前", ["メーカー人前"]), ("サンプル", ["サンブルク"]),
    ])
    func keepsLookalikeNamesAndNumbersApart(source: String, others: [String]) throws {
        #expect(try readings(of: source, in: others).isEmpty)
    }

    @Test func coversNarrowLettersThatVisionLeftOut() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Illinois", CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)),
            .init("linois", CGRect(x: 0.4, y: 0.5, width: 0.3, height: 0.1)),
            .init("illinois", CGRect(x: 0.4, y: 0.2, width: 0.3, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 130, height: 30)
        let boxes = try SmartRedaction(source: source).boxes(in: fragments, visibleRect: crop, excluding: [source])
        try #require(boxes.count == 2)
        #expect(boxes[0].minX == boxes[1].minX - 10)
        #expect(boxes[0].maxX == boxes[1].maxX)
    }

    @Test func twoReadingsOfTheSourceMakeOneSelectableMatch() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Illinois", CGRect(x: 0.4, y: 0.8, width: 0.3, height: 0.1)),
            .init("Ilinois", CGRect(x: 0.4, y: 0.6, width: 0.3, height: 0.1)),
            .init("linois", CGRect(x: 0.4, y: 0.2, width: 0.3, height: 0.1)),
        ]
        let source = CGRect(x: 180, y: 115, width: 160, height: 70)
        let boxes = try SmartRedaction(source: source).boxes(in: fragments, visibleRect: crop, excluding: [source])
        #expect(boxes.count == 1)
        #expect(boxes.first?.minX == 185)
    }

    @Test(arguments: [
        ("Q1-100", ["Q1", "-100"], false), ("Q1-100", ["Ｑ１", "－100"], false),
        ("10:00", ["10：", "00:01"], false), ("10:00", ["10 :", "00:01"], false), ("1:00", ["ラップ1：", "00:57"], false),
        ("1:00", ["ラップ1", "：", "00:57"], false), ("1,234", ["1，", "234"], false),
        ("Name: Tanaka", ["Name:", "Tanaka"], true), ("氏名：Alice Smith", ["氏名：", "Alice Smith"], true),
        ("TEL：03-1234", ["TEL：", "03-1234"], true), ("TEL1：03-1234", ["TEL1：", "03-1234"], true),
    ])
    func joinsColumnsOnlyForALabelAndItsValue(term: String, columns: [String], matches: Bool) throws {
        let whole = [TextRecognizer.Fragment(term, CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1))]
        let split = columns.enumerated().map { column, text in
            TextRecognizer.Fragment(text, CGRect(x: 0.1 + CGFloat(column) * 0.3, y: 0.5, width: 0.1, height: 0.1))
        }
        for covered in [whole, split] {
            let source = covered.map { SmartRedaction.imageRect($0.bounds, in: crop) }.reduce(CGRect.null) { $0.union($1) }
            let boxes = try SmartRedaction(source: source)
                .boxes(in: whole + split, visibleRect: crop, excluding: [source])
            #expect(boxes.count == (matches ? 1 : 0))
        }
    }

    @Test func joinsMatchesThatOverlap() {
        let matches = SameTextSearch(for: Array("10:10")).matches(in: Array("10:10:10"))
        #expect(SameTextSearch.merged(matches) == [.init(range: 0..<8)])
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
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        #expect(boxes.first?.contains(CGPoint(x: 50, y: 250)) == true)
    }

    @Test(arguments: [true, false])
    func readsAndRedactsOnlyTheCoveredPrefix(hasCharacterBoxes: Bool) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Annabelle", CGRect(x: 0.1, y: 0.8, width: 0.45, height: 0.1)),
            .init("Ann", CGRect(x: 0.7, y: 0.8, width: 0.15, height: 0.1)),
            .init("Annabelle", CGRect(x: 0.1, y: 0.5, width: 0.45, height: 0.1)),
            .init("Belle", CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: hasCharacterBoxes ? 100 : 65, height: 30)
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        ) { fragment in
            #expect(fragment.text == "Annabelle")
            return hasCharacterBoxes ? annabelleBoxes(in: fragment.bounds) : nil
        }
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: 350, y: 130)) == true)
        let match = try #require(boxes.last)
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

    @Test func ignoresAlreadyRedactedTextExtendingPastTheCrop() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Pashari", CGRect(x: 0.2, y: 0.7, width: 0.6, height: 0.1)),
            .init("Pashari", CGRect(x: -0.01, y: 0.5, width: 0.4, height: 0.1)),
            .init("Pashari", CGRect(x: 0.7, y: 0.5, width: 0.31, height: 0.1)),
            .init("Pashari", CGRect(x: 0.2, y: 0.91, width: 0.6, height: 0.1)),
            .init("Pashari", CGRect(x: 0.2, y: -0.01, width: 0.6, height: 0.1)),
        ]
        let source = SmartRedaction.imageRect(fragments[0].bounds, in: crop)
        let search = SmartRedaction(source: source)
        let boxes = try search.boxes(in: fragments, visibleRect: crop, excluding: [source])
        #expect(boxes.count == 4)
        #expect(try search.boxes(in: fragments, visibleRect: crop, excluding: [source] + boxes).isEmpty)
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
        let boxes = try SmartRedaction(source: source).boxes(
            in: whole + split + other, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        let match = try #require(boxes.first)
        #expect(match.contains(CGPoint(x: 95, y: splitSource ? 130 : 190)))
        #expect(match.contains(CGPoint(x: 260, y: splitSource ? 130 : 190)))
    }

    @Test func aNameAndItsSurnameMakeOneSelectableMatch() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Smith", CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.1)),
            .init("Alice Smith", CGRect(x: 0.1, y: 0.6, width: 0.5, height: 0.1)),
            .init("Alice", CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.1)),
            .init("Smith", CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 210, height: 70)
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        #expect(boxes.first?.contains(CGPoint(x: 95, y: 230)) == true)
        var review = RedactionReview(boxes: boxes)
        review.toggle(at: CGPoint(x: 240, y: 230))
        #expect(review.selected.isEmpty)
    }

    @Test func onlySuggestsOtherOccurrencesOfTheCoveredText() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("株式会社パシャリ", CGRect(x: 0, y: 0.75, width: 0.5, height: 0.125)),
            .init("株式会社パシャリ", CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.125)),
            .init("hello@example.com", CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.125)),
            .init("株式会社パシャリ", CGRect(x: 0, y: 0, width: 0.5, height: 0.125)),
            .init("株式会社パシャリ", CGRect(x: 0, y: 0.875, width: 0.5, height: 0.125)),
        ]
        let source = CGRect(x: 35, y: 120, width: 210, height: 35)
        let existing = CGRect(x: 40, y: 275, width: 200, height: 25)
        let boxes = try SmartRedaction(source: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source, existing]
        )

        #expect(boxes == [
            CGRect(x: 40, y: 100, width: 207, height: 29),
            CGRect(x: 233, y: 171, width: 207, height: 33),
        ])
    }

    @Test func reportsTheSearchedTextAsItWasReadFromTopToBottom() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("０３ー１２３４", CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.1)),
            .init("山田", CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.1)),
            .init("太郎 様", CGRect(x: 0.35, y: 0.8, width: 0.3, height: 0.1)),
            .init("山田太郎様", CGRect(x: 0.1, y: 0.4, width: 0.5, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 300, height: 110)
        let matches = try SmartRedaction(source: source).matches(in: fragments, visibleRect: crop, excluding: [source])
        #expect(matches.terms == ["山田 太郎 様", "０３ー１２３４"])
        #expect(matches.boxes.isEmpty)

        let title = RedactionReview(terms: matches.terms).title
        #expect(title.contains("“山田 太郎 様”") && title.contains("“０３ー１２３４”"))
    }

    @Test func reportsWhenThereIsNoReadableTextUnderTheSource() {
        let search = SmartRedaction(source: CGRect(x: 40, y: 250, width: 50, height: 20))
        #expect(throws: SmartRedaction.SearchError.noSourceText) {
            try search.boxes(
                in: [.init("hello@example.com", CGRect(x: 0, y: 0.75, width: 0.5, height: 0.125))],
                visibleRect: crop, excluding: []
            )
        }
    }
}

private extension SmartRedaction {
    func boxes(
        in fragments: [TextRecognizer.Fragment],
        visibleRect: CGRect,
        excluding redactions: [CGRect],
        characterBoxes: (TextRecognizer.Fragment) -> [CGRect]? = { _ in nil }
    ) throws -> [CGRect] {
        try matches(
            in: fragments, visibleRect: visibleRect, excluding: redactions, characterBoxes: characterBoxes
        ).boxes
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
        #expect(model.startSmartRedaction() == nil)
        #expect(model.redactionReview == nil)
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

        editor.canvas.scrollToVisible(localTop)
        let position = scroll.documentVisibleRect
        editor.model.redactionReview?.toggleAll()
        #expect(scroll.documentVisibleRect == position)
    }

    @Test func closingDuringSearchCancelsItAndKeepsTheOriginalBox() async throws {
        let editor = AnnotationEditorWindowController(screenshot: makeScreenshot())
        editor.model.tool = .redact
        editor.model.add(.redaction(source))
        var returned: Screenshot?
        editor.onClose = { returned = $0 }
        editor.onPin = { _ in Issue.record("Unconfirmed suggestions must not be exported") }
        let search = try #require(editor.model.startSmartRedaction())
        #expect(editor.pinToScreen() == nil)
        #expect(editor.removeBackground() == nil)
        editor.window.close()
        await search.value

        #expect(search.isCancelled)
        #expect(editor.model.redactionReview == nil)
        let image = try #require(returned?.image)
        #expect(TestImages.pixel(of: image, x: 20, y: 20) == .init(red: 0, green: 0, blue: 0, alpha: 255))
    }
}
