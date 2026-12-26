import Foundation

/// Vision can read the same words differently from one place to the next:
/// 髙橋 becomes 高橋, "Illinois" becomes "lllinois". Look for those readings
/// without treating another name or number as the same text.
nonisolated struct SameTextSearch {
    private let term: [Character]
    /// The term without the quotes around it, as in 'Will'.
    private let word: [Character]
    private let length: Int
    /// Where the only word starts when it is short. Names such as Will, Mark
    /// and Page are also everyday words.
    private let everydayWordStart: Int?
    /// "it" and "IT", or "Al" and "AI", are as likely to be different words.
    private var allowsMisreadings: Bool { length >= 3 }

    /// `term` and the searched text have already been through `fold`.
    init(for term: [Character]) {
        self.term = term
        let isQuote = { (character: Character) in "'\"".contains(character) }
        word = Array(term.drop(while: isQuote).reversed().drop(while: isQuote).reversed())
        length = term.count { $0.isLetter || $0.isNumber }
        let isMark = { (character: Character) in !character.isLetter && !character.isNumber }
        let letters = word.drop(while: isMark).reversed().drop(while: isMark)
        everydayWordStart = letters.count < 6 && letters.allSatisfy(\.isCased) ? word.firstIndex(where: \.isCased) : nil
    }

    struct Match: Hashable {
        var range: Range<Int>
        /// Narrow letters missing from the reading at either end. They are
        /// still in the image, so the redaction has to reach over them.
        var lostBefore = 0
        var lostAfter = 0
    }

    func matches(in text: [Character]) -> [Match] {
        text.indices.flatMap { start in
            var matches: [Match] = []
            if let end = exactEnd(from: start, in: text) { matches.append(Match(range: start..<end)) }
            if allowsMisreadings, isBoundary(start, in: text), let match = misreading(from: start, in: text) {
                matches.append(match)
            }
            return matches
        }
    }

    private func exactEnd(from start: Int, in text: [Character]) -> Int? {
        var index = start
        var position = 0
        while position < term.count {
            if index < text.count, isSame(term[position], text[index]) {
                position += 1
                index += 1
            } else if isOptionalSpace(position, in: term) {
                position += 1
            } else if index > start, isOptionalSpace(index, in: text, from: start) {
                index += 1
            } else {
                return nil
            }
        }
        return index
    }

    // MARK: - Spaces

    /// Stands for the space between two columns.
    static let columnGap: Character = "\t"

    private func isSpace(_ character: Character) -> Bool { character == " " || character == Self.columnGap }

    private func isSame(_ first: Character, _ second: Character) -> Bool {
        first == second || (isSpace(first) && isSpace(second))
    }

    /// Full-width punctuation contains a space that Vision may read or not.
    /// Columns such as "10:" and "00:01" still aren't 10:00, but the 1 of
    /// "TEL1:" belongs to a label if the match covers all of it.
    private func isOptionalSpace(_ index: Int, in text: [Character], from start: Int = 0) -> Bool {
        guard index > 0, index + 1 < text.count, isSpace(text[index]) else { return false }
        let (left, right) = (text[index - 1], text[index + 1])
        guard ",:;()".contains(left) || ",:;()".contains(right) else { return false }
        guard text[index] == Self.columnGap else { return true }
        let isMark = { (character: Character) in isSpace(character) || ",:;".contains(character) }
        let before = text[start..<index].reversed().drop(while: isMark)
        let after = text[(index + 1)...].drop(while: isMark)
        guard before.first.map(isDigit) == true, after.first.map(isDigit) == true else { return true }
        return before.drop(while: isDigit).first?.isLetter == true
    }

    /// Keep one selectable match per place: at the full name when the source
    /// covers "Smith" and "Alice Smith", and over all of 10:10:10 for 10:10.
    static func merged(_ matches: [Match]) -> [Match] {
        var merged: [Match] = []
        for match in matches.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard let last = merged.last, match.range.lowerBound < last.range.upperBound else {
                merged.append(match)
                continue
            }
            var joined = last
            if match.range.lowerBound == last.range.lowerBound {
                joined.lostBefore = max(last.lostBefore, match.lostBefore)
            }
            if match.range.upperBound == last.range.upperBound {
                joined.lostAfter = max(last.lostAfter, match.lostAfter)
            } else if match.range.upperBound > last.range.upperBound {
                joined.lostAfter = match.lostAfter
            }
            joined.range = last.range.lowerBound..<max(last.range.upperBound, match.range.upperBound)
            merged[merged.count - 1] = joined
        }
        return merged
    }

    // MARK: - Characters that are always the same

    /// The first character of each group stands for the others.
    private static let variants: [Character: Character] = {
        let groups = """
        -‐‑‒–—―− '‘’` "“” ,、 ・• 高髙 崎﨑嵜 辺邊邉 斎齋斋 斉齊齐 沢澤泽 浜濱濵滨 広廣广 桜櫻樱 島嶋嶌岛 国國 瀬瀨濑
        徳德 吉𠮷 富冨 柳栁 桑桒 恵惠 栄榮荣 真眞 龍竜龙 蔵藏 静靜 清淸 鉄鐵铁 黒黑 横橫 渋澁涩 関關关 穂穗 頼賴赖 遥遙
        薫薰 寿壽 礼禮 実實实 亀龜龟 滝瀧泷 巌巖 稲稻 穣穰 豊豐丰 緑綠绿 桧檜 槙槇 尭堯 晃晄 会會 学學 楽樂乐 気氣气
        円圓圆 医醫 号號 図圖图 団團团 売賣卖 変變变 対對对 県縣县 様樣样 検檢检 権權权 済濟济 声聲 営營营 協协 郷鄕乡 郎郞
        館舘馆 条條 来來 東东 応應应 総總总 経經经 当當 伝傳传 仏佛 弁辯 万萬 与與 両兩两 並竝 乗乘 亜亞亚 児兒儿 写寫
        労勞劳 励勵 勲勳勋 単單单 厳嚴严 参參 双雙 台臺 囲圍围 圧壓压 塩鹽盐 壌壤 壮壯 専專专 将將 尽盡 岳嶽 峡峽 帯帶带
        庁廳厅 弐貳 弥彌 従從从 恒恆 悦悅 戦戰战 戸戶户 択擇择 担擔 拠據据 挙擧举 挿插 数數 旧舊 昼晝 暁曉晓 曽曾 栃櫔
        楼樓 欧歐 歓歡欢 歩步 歳歲岁 毎每 沖冲 涙淚 浅淺 渓溪 湾灣 満滿满 潜潛 瑶瑤 画畫 畳疊 発發发 盗盜 砕碎 禅禪 称稱
        窓窗 粋粹 糸絲 絵繪绘 継繼继 続續续 縄繩绳 聡聰聪 脳腦脑 芸藝艺 荘莊 蘭兰 処處处 虫蟲 蛍螢 訳譯译 説說说 読讀读
        諸诸 譲讓 謡謠 賛贊 転轉转 軽輕轻 輔辅 辞辭 逓遞 遅遲迟 酔醉 釈釋 銭錢钱 鋭銳锐 錬鍊 録錄录 陥陷 険險险 陽阳
        雑雜杂 霊靈灵 頬頰 顕顯显 駅驛 駆驅 騒騷 験驗验 髪髮 鶴鹤 鶏鷄鸡 麦麥 黄黃 点點 歯齒 橋桥
        渕淵 峯峰 薮藪 鴎鷗 増增 寛寬 内內 青靑 彦彥
        """
        var variants: [Character: Character] = [:]
        for group in groups.split(whereSeparator: \.isWhitespace) {
            for variant in group.dropFirst() where variants[variant] == nil { variants[variant] = group.first }
        }
        return variants
    }()

    /// Characters fold one to one, so every position stays the same. Vision
    /// spells out ㈱ and Ⅱ itself, and folding ① would confuse it with ⑩.
    static func fold(_ character: Character) -> Character {
        let scalars = character.unicodeScalars.filter { !$0.properties.isVariationSelector }
        var folded = String(String.UnicodeScalarView(scalars)).first ?? character
        // Full-width and half-width forms, and compatibility ideographs.
        if let scalar = scalars.first, (0xFF00...0xFFEF).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value) {
            let compatible = String(folded).precomposedStringWithCompatibilityMapping
            if compatible.count == 1 { folded = Character(compatible) }
        }
        return variants[folded] ?? folded
    }

    // MARK: - Misreadings

    /// Shapes that Vision takes for one another. Two digits never share a
    /// group, so another phone number or ID can't match.
    private static let lookalikes = ["Oo0", "Il1", "J]", "カ力", "ロ口", "ニ二", "エ工", "タ夕", "ト卜", "ハ八", "ヘへ", "リり", "ー一-", "藤滕"]
        .map(Set<Character>.init)

    private static let nearMisses = ["バパ", "ビピ", "ブプ", "ベペ", "ボポ"].map(Set<Character>.init)

    private func looksAlike(_ position: Int, _ second: Character) -> Bool {
        let first = word[position]
        if isSame(first, second) || first.lowercased() == second.lowercased() { return true }
        // Short codes such as A11 and C10 would match All and CIO.
        return Self.lookalikes.contains { $0.contains(first) && $0.contains(second) }
            && (isDigit(first) == isDigit(second) || codeLength(at: position) >= 5)
    }

    /// Count only the code itself, such as A11 in "ID: A11".
    private func codeLength(at position: Int) -> Int {
        let isPart = { (character: Character) in isLatin(character) || "-'".contains(character) }
        let code = word[..<position].reversed().prefix(while: isPart) + word[position...].prefix(while: isPart)
        return code.count(where: isLatin)
    }

    /// Unlike an exact match, a misreading has to be a whole word. Otherwise
    /// "IAN" would also match inside "Italian".
    private func isBoundary(_ index: Int, in text: [Character]) -> Bool {
        guard index > 0, index < text.count else { return true }
        let (left, right) = (text[index - 1], text[index])
        return !(isLatin(left) && isLatin(right)) && !(isKatakana(left) && isKatakana(right))
    }

    private func isLatin(_ character: Character) -> Bool { character.isCased || isDigit(character) }

    private func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) }

    private func isKatakana(_ character: Character) -> Bool { character != "・" && ("ァ"..."ー").contains(character) }

    private func misreading(from start: Int, in text: [Character]) -> Match? {
        var match = Match(range: start..<start)
        var index = start
        var position = 0
        var nearMissesLeft = length >= 4 ? 1 : 0
        var changesCase = false
        var swapsLetters = false
        while position < word.count {
            if position == everydayWordStart, index < text.count, word[position] != text[index],
               word[position].lowercased() == text[index].lowercased() { return nil }
            let strokes = narrowLetters(in: word, from: position)
            let found = narrowLetters(in: text, from: index)
            if isMiscount(strokes, found), !isWord(strokes, in: word), !isWord(found, in: text) {
                let lost = max(0, strokes.count - found.count)
                if position == 0 { match.lostBefore = lost }
                position += strokes.count
                index += found.count
                if position == word.count { match.lostAfter = lost }
            } else if index < text.count, looksAlike(position, text[index]) {
                let (first, second) = (word[position], text[index])
                if first != second, first.isCased, second.isCased {
                    if first.lowercased() == second.lowercased() { changesCase = true } else { swapsLetters = true }
                }
                // Both at once would turn ALI into All.
                if changesCase, swapsLetters { return nil }
                position += 1
                index += 1
            } else if isElision(position, in: word) || isOptionalSpace(position, in: word) {
                position += 1
            } else if index > start, isElision(index, in: text) || isOptionalSpace(index, in: text, from: start) {
                index += 1
            } else if nearMissesLeft > 0, index < text.count,
                      Self.nearMisses.contains(where: { $0.contains(word[position]) && $0.contains(text[index]) }) {
                nearMissesLeft -= 1
                position += 1
                index += 1
            } else {
                return nil
            }
        }
        guard index > start, isBoundary(index, in: text) else { return nil }
        match.range = start..<index
        return match
    }

    /// Vision can drop the apostrophe of O'Neill, but She'll isn't Shell.
    private func isElision(_ index: Int, in text: [Character]) -> Bool {
        index > 0 && index < text.count && text[index] == "'"
            && text[index - 1].isCased && isBoundary(index - 1, in: text)
    }

    /// The narrow letters at the start of "Illinois" or in "William".
    private func narrowLetters(in text: [Character], from start: Int) -> ArraySlice<Character> {
        text[start...].prefix { "IilL".contains($0) }
    }

    /// Vision can lose count of narrow letters in a row, reading "Ilinois" or
    /// "linois". Without an l they may be Roman numerals, such as II and III.
    private func isMiscount(_ first: ArraySlice<Character>, _ second: ArraySlice<Character>) -> Bool {
        first.contains("l") && second.contains("l")
            && min(first.count, second.count) >= 2 && max(first.count, second.count) >= 3
            && abs(first.count - second.count) <= 2
    }

    /// A numeral can still be read with an l, such as "IIl".
    private func isWord(_ slice: ArraySlice<Character>, in text: [Character]) -> Bool {
        isBoundary(slice.startIndex, in: text) && isBoundary(slice.endIndex, in: text)
    }
}
