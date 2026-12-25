import AppKit
import Carbon.HIToolbox
import Testing

@testable import Pashari

struct SmartRedactionTests {
    private let crop = CGRect(x: 40, y: 100, width: 400, height: 200)

    @Test(arguments: ["／", "、", "｜", "・", "•"])
    func findsAPhoneBeforeAnEmail(separator: String) throws {
        let detector = try PersonalInfoDetector()
        let text = "電話：090-1234-5678" + separator + "メール：info@example.com"
        #expect(detector.ranges(in: text).map { String(text[$0]) } == ["090-1234-5678", "info@example.com"])
    }

    @Test(arguments: ["090-1234-5678,080-5678-5678", "090-1234-5678/080-5678-5678 https://example.com"])
    func findsBothPhoneNumbersWithoutSpaces(text: String) throws {
        let detector = try PersonalInfoDetector()
        #expect(detector.ranges(in: text).map { String(text[$0]) } == ["090-1234-5678", "080-5678-5678"])
    }

    @Test(arguments: [
        "tel:090-1234-5678 https://example.com/080-5678-5678",
        "tel:090-1234-5678 www.example.com/080-5678-5678",
        "https://example.com/path,090-1234-5678",
        "https://example.com/search?ids=123,080-5678-5678 090-1234-5678",
        "https://example.com/path,https://example.net/080-5678-5678,090-1234-5678",
    ])
    func includesPhoneNumbersButSkipsWebLinks(text: String) throws {
        let detector = try PersonalInfoDetector()
        #expect(detector.ranges(in: text).map { String(text[$0]) } == ["090-1234-5678"])
    }

    @Test(arguments: ["alice@example.com", "alice@example.co"], ["Or", "or"])
    func stopsTheEmailAtASentenceBoundary(email: String, word: String) throws {
        let detector = try PersonalInfoDetector()
        let text = "Email: " + email + ". " + word + " call 090-1234-5678"
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [email, "090-1234-5678"])
    }

    @Test(arguments: ["／", "、", "｜", "1"]) // Vision can read ｜ as 1.
    func keepsOpeningHoursOutOfThePhoneNumber(separator: String) throws {
        let detector = try PersonalInfoDetector()
        let hours = "電話：090-1234-5678" + separator + "24時間受付"
        #expect(detector.ranges(in: hours).map { String(hours[$0]) } == ["090-1234-5678"])
    }

    @Test(arguments: ["123 Main St、Springfield, IL 62704", "東京都渋谷区神南1-2-3、パシャリビル205号室"])
    func keepsTheWholeAddressButSeparatesTheNextPhoneNumber(address: String) throws {
        let detector = try PersonalInfoDetector()
        let text = address + "、電話：090-1234-5678"
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address, "090-1234-5678"])
    }

    @Test(arguments: ["東京都渋谷区神南1-2-3", "〒150-0041 東京都渋谷区神南"])
    func keepsTheTownButNotTheOpeningHours(address: String) throws {
        let detector = try PersonalInfoDetector()
        let text = address + "、24時間受付"
        #expect(detector.ranges(in: address).map { String(address[$0]) } == [address])
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address])
    }

    @Test func keepsOtherFieldsOutOfAPostcodeOrTown() throws {
        let detector = try PersonalInfoDetector()
        let phone = "〒150-0041 0120-123-456"
        #expect(detector.ranges(in: phone).map { String(phone[$0]) } == ["〒150-0041", "0120-123-456"])
        let hours = "〒150-0041 24時間受付"
        #expect(detector.ranges(in: hours).map { String(hours[$0]) } == ["〒150-0041"])
        let town = "〒150-0041 東京都渋谷区神南"
        let labelled = town + " 営業時間：24時間受付"
        #expect(detector.ranges(in: labelled).map { String(labelled[$0]) } == [town])
    }

    @Test func findsBothLinesOfAnAddressWithoutIncludingAnotherColumn() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("123 Main St", CGRect(x: 0.05, y: 0.8, width: 0.22, height: 0.08)),
            .init("Order", CGRect(x: 0.75, y: 0.8, width: 0.15, height: 0.08)),
            .init("Springfield, IL 62704", CGRect(x: 0.05, y: 0.67, width: 0.4, height: 0.08)),
            .init("Springfield, IL 62704", CGRect(x: 0.65, y: 0.67, width: 0.3, height: 0.08)),
        ]
        let boxes = try SmartRedaction.personalInfo.boxes(in: fragments, visibleRect: crop, excluding: [])
        #expect(boxes.count == 2)
        #expect(boxes.first?.contains(CGPoint(x: 70, y: 132)) == true)
        #expect(boxes.last?.contains(CGPoint(x: 210, y: 158)) == true)
        #expect(boxes.allSatisfy { $0.maxX < 280 })
    }

    @Test func excludesOpeningHoursBelowAStreetAddress() throws {
        let ranges = try PersonalInfoDetector().ranges(in: [
            ("123 Main St", CGRect(x: 10, y: 0, width: 150, height: 20)),
            ("24 hours", CGRect(x: 10, y: 30, width: 100, height: 20)),
        ])
        #expect(ranges[0].count == 1)
        #expect(ranges[1].isEmpty)
    }

    @Test(arguments: [
        ["〒150-0041", "東京都渋谷区神南"],
        ["東京都渋谷区神南1-2-3", "パシャリビル205号室"],
        ["東京都渋谷区神南1-2-3", "神南ビル 205"],
        ["〒150-0041 東京都渋谷区", "神南1-2-3", "パシャリビル205号室"],
        ["123 Martin Luther King Jr.", "Boulevard", "Springfield, IL 62704"],
    ])
    func completesAddressesAcrossLines(lines: [String]) throws {
        let detector = try PersonalInfoDetector()
        let ranges = try detector.ranges(in: lines.enumerated().map { i, text in
            (text, CGRect(x: 30, y: i * 58, width: 400, height: 40))
        })
        for (text, matches) in zip(lines, ranges) {
            #expect(matches.map { String(text[$0]) } == [text])
        }
    }

    @Test(arguments: [
        ("〒100-0001 東京都 千代田区 千代田1-1", " TEL ", "090-1234-5678"),
        ("〒105-0011 東京都港区芝公園 4-2-8", "電話", "090-1234-5678"),
        ("〒100-0001 東京都千代田区千代田1-1 グラン・メール205号室", "・", "090-1234-5678"),
        ("〒100-0001 東京都千代田区千代田1-1（本館）205号室", "／電話：", "090-1234-5678"),
        ("〒100-0001 東京都千代田区千代田1-1 グランメール　205 号室", "メール：", "info@example.com"),
    ])
    func separatesJapaneseAddressesFromTheNextContact(address: String, label: String, contact: String) throws {
        let detector = try PersonalInfoDetector()
        let text = "住所" + address + label + contact
        #expect(detector.ranges(in: text).map { String(text[$0]) } == [address, contact])
    }

    @Test(arguments: ["（101号室）", "(101号室)", "・205号室"])
    func keepsTheRoomNumberButNotTheFollowingPhone(room: String) throws {
        let detector = try PersonalInfoDetector()
        let address = "東京都渋谷区神南1-2-3" + room
        let text = address + "（090-1234-5678）"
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

    @Test(arguments: [
        "hana . tanaka @ example.com", "team+qa　＠example . co . jp", "james.o'brien＠example.com",
        "alice. smith@example.com", "first.last@verified.co. uk", "alice@example.com. au",
    ])
    func findsTheWholeEmailWithoutShiftingLaterMatches(email: String) throws {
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
            .init("info ＠ example . com", CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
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

    @Test func findsMixedScriptCompanyNamesWithDifferentOCRSpacing() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("株式会社Pashari", CGRect(x: 0.1, y: 0.8, width: 0.6, height: 0.1)),
            .init("株式会社", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.1)),
            .init("Pashari", CGRect(x: 0.32, y: 0.5, width: 0.38, height: 0.1)),
            .init("株式会社 Pashari", CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 250, height: 30)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 2)
        #expect(boxes.allSatisfy { $0.minX <= 80 && $0.maxX >= 320 })
    }

    /// Cover `source` in the first row and return the readings found below it.
    private func readings(of source: String, in texts: [String]) throws -> [String] {
        let height = 1 / CGFloat(texts.count + 1)
        let fragments = ([source] + texts).enumerated().map { row, text in
            TextRecognizer.Fragment(
                text, CGRect(x: 0.1, y: 1 - CGFloat(row + 1) * height, width: 0.8, height: height * 0.5)
            )
        }
        let cover = SmartRedaction.imageRect(fragments[0].bounds, in: crop)
        let boxes = try SmartRedaction.sameText(under: cover).boxes(in: fragments, visibleRect: crop, excluding: [cover])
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
        ("Neil", ["Nell", "Nail"]), ("mail", ["mall"]), ("Ian", ["Lan", "ITALIAN", "italian"]),
        ("Will", ["will", "Bill", "Wall"]), ("AI", ["Al", "ai"]), ("‘AI’", ["Al"]), ("10", ["IO", "lo"]),
        ("A11", ["All"]), ("C10", ["CIO"]), ("ID-①", ["ID-⑩", "ID-10"]), ("PROJ-1041", ["PROJ-104|100"]),
        ("'Will'", ["will"]), ("(Will)", ["(will)"]), ("Shell", ["She'll"]), ("5'11\"", ["511"]),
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
        let boxes = try SmartRedaction.sameText(under: source).boxes(in: fragments, visibleRect: crop, excluding: [source])
        try #require(boxes.count == 2)
        // Two lost letters, each a quarter of the 20 pt line height.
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
        let boxes = try SmartRedaction.sameText(under: source).boxes(in: fragments, visibleRect: crop, excluding: [source])
        #expect(boxes.count == 1)
        #expect(boxes.first?.minX == 185) // Reaches over both letters lost from Illinois.
    }

    @Test(arguments: ["-100", "－100"])
    func keepsColumnsApartAroundPunctuation(right: String) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Q1-100", CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)),
            .init("Q1", CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.1)),
            .init(right, CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 130, height: 30)
        #expect(try SmartRedaction.sameText(under: source)
            .boxes(in: fragments, visibleRect: crop, excluding: [source]).isEmpty)
    }

    @Test func coversATimeThatOverlapsAnEarlierMatch() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("10:10", CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)),
            .init("10：", CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.1)),
            .init("10:10", CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 130, height: 30)
        let boxes = try SmartRedaction.sameText(under: source)
            .boxes(in: fragments, visibleRect: crop, excluding: [source]) { fragment in
                let width = fragment.bounds.width / CGFloat(fragment.text.count)
                return fragment.text.indices.enumerated().map { number, _ in
                    CGRect(x: fragment.bounds.minX + CGFloat(number) * width, y: fragment.bounds.minY,
                           width: width, height: fragment.bounds.height)
                }
            }
        let time = SmartRedaction.imageRect(fragments[2].bounds, in: crop)
        #expect(boxes.count == 1)
        #expect(boxes.first?.contains(time) == true)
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
    func readsAndRedactsOnlyTheCoveredPrefix(hasCharacterBoxes: Bool) throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Annabelle", CGRect(x: 0.1, y: 0.8, width: 0.45, height: 0.1)),
            .init("Ann", CGRect(x: 0.7, y: 0.8, width: 0.15, height: 0.1)),
            .init("Annabelle", CGRect(x: 0.1, y: 0.5, width: 0.45, height: 0.1)),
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

    @Test func aNameAndItsSurnameMakeOneSelectableMatch() throws {
        let fragments: [TextRecognizer.Fragment] = [
            .init("Smith", CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.1)),
            .init("Alice Smith", CGRect(x: 0.1, y: 0.6, width: 0.5, height: 0.1)),
            .init("Alice", CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.1)),
            .init("Smith", CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.1)),
        ]
        let source = CGRect(x: 75, y: 115, width: 210, height: 70)
        let boxes = try SmartRedaction.sameText(under: source).boxes(
            in: fragments, visibleRect: crop, excluding: [source]
        )
        #expect(boxes.count == 1)
        #expect(boxes.first?.contains(CGPoint(x: 95, y: 230)) == true)
        var review = RedactionReview(boxes: boxes)
        review.toggle(at: CGPoint(x: 240, y: 230))
        #expect(review.selected.isEmpty)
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
        #expect(editor.removeBackground() == nil)
        editor.window.close()
        await search.value

        #expect(search.isCancelled)
        #expect(editor.model.redactionReview == nil)
        let image = try #require(returned?.image)
        #expect(TestImages.pixel(of: image, x: 20, y: 20) == .init(red: 0, green: 0, blue: 0, alpha: 255))
    }
}
