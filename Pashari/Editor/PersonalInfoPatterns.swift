import Foundation

/// Finds details with a fixed shape that NSDataDetector does not know:
/// payment cards, keys, passwords, IP addresses and numbered documents.
///
/// NSRegularExpression is used because its lookbehind works on macOS 14. Its
/// UTF-16 offsets also match those of `folded`.
nonisolated struct PersonalInfoPatterns {
    /// Each pattern marks the part to hide as `value`. Labels stay visible.
    private let patterns: [NSRegularExpression]
    private let knownKeys: NSRegularExpression
    private let secretLink: NSRegularExpression
    private let orderNumber: NSRegularExpression
    private let numberLabel: NSRegularExpression
    private let pageLabel: NSRegularExpression
    private let quantity: NSRegularExpression

    init() throws {
        func regex(_ pattern: String) throws -> NSRegularExpression {
            try NSRegularExpression(pattern: pattern)
        }
        // OCR can put a space inside a key. A following word only belongs to
        // the key if it mixes letters and digits, unlike a date or a status.
        // OCR can also read a j as a bracket.
        let ink = "[!-~】」]"
        let mixed = "(?=" + ink + #"*\d)(?="# + ink + "*[A-Za-z])"
        let rest = #"(?: "# + mixed + #"[\w./+=-]{3,})*"#
        // After a label, the space can come early and leave a short first part.
        let split = "|" + ink + "{3,} " + mixed + #"[\w./+=-]{12,}"#
        // A keyboard hyphen or the long vowel mark that OCR confuses with it.
        let gap = #"[-ー ]{1,3}"#
        // The expiry and security code can follow a card. OCR can drop the
        // spaces, so try this before a longer number.
        func card(_ number: String) -> String {
            "(?<value>" + number + #"[ /]{0,3}[01]\d ?/ ?(?:20)?\d{2}(?:[ /]{0,3}\d{3,4})?(?!\d| ?/ ?\d\d(?!\d))|"# + number + ")"
        }
        // A label can end with the mark of a required field and a note, as in
        // （4桁）, or be a quoted JSON key.
        let note = #"["']?(?: ?(?:[*※]|必須))?(?: ?\([^)]{1,20}\))?"#
        let gapToValue = note + #"[ :="']*"#
        // A labelled number can have several groups. Stop at the next phone.
        let groups = #"(?:-\d+| (?!0(?:\d{1,3}[- ]\d{1,4}[- ]\d{3,4}|\d{9,10})(?!\d))\d+)*"#

        // Case and I/l/1 are unreliable in OCR, so the prefixes allow both.
        // A random key can lack digits, but then it mixes upper and lower case.
        let random = "(?=" + ink + "*(?:[0-9]|[a-z][A-Z]))"
        let keys = #"(?<![A-Za-z0-9])(?<value>(?:"# + [
            "(?i:sk|rk)[-_]" + random + ink + "{18,}",
            #"gh[pousr][-_ ](?:"# + random + #"[A-Za-z0-9]{16,}|[A-Za-z0-9]{3,} "# + mixed + "[A-Za-z0-9]{12,})",
            #"github[-_ ]pat[-_ ]"# + random + #"\w{16,}"#,
            #"A[KS][Il1]A(?:[A-Za-z0-9]{16}|(?=[A-Z]*\d)[A-Z0-9]{4,15} [A-Z0-9]{1,12})(?![A-Za-z0-9])"#,
            #"A[Il1]za"# + random + #"[\w-]{20,}"#,
            #"(?:xox[a-z]|xapp|glpat)-"# + random + #"[\w.-]{10,}"#,
            "(?:hf|npm)_" + random + "[A-Za-z0-9]{20,}",
            #"SG\.[\w-]{16,}\.[\w-]{16,}"#,
            #"eyJ[\w-]{10,}[\w.-]*"#,
        ].joined(separator: "|") + ")" + rest + ")"
        knownKeys = try regex(keys)

        let japanese = #"[\p{Han}\p{Hiragana}\p{Katakana}ー]"#
        // Any character can be part of a password. Stop at the next label.
        let word = #"(?:(?![/|・]?"# + japanese + #"{1,10} ?[=:])[^\s、。])+"#
        // "8 characters or more" and "every 90 days" describe a password.
        let rule = japanese + #"*(?:\d{1,3} ?(?:[文字桁回月時分秒週種段要以]|日(?!本)|[ヶか]月)|\d{4}年)"#
        let password = #"(?i:pass[ _-]?(?:word|code|phrase)|passwd|(?<![A-Za-z])(?:pwd|pw))|パスワード|パスコード"#
        // The colon after a label does not belong to the address.
        let ipv6 = #"(?:(?i:ipv6|inet6):|(?<![A-Za-z0-9:])|(?<=[^0-9A-Fa-f:\s]:))"#
        let date = [
            #"(?:(?:明治|大正|昭和|平成|令和|西暦|[MTSHR]) ?)?(?:\d{1,4}|元) ?[年/.-] ?\d{1,2} ?[月/.-] ?\d{1,4}(?: ?日)?"#,
            #"\d{1,2} ?月 ?\d{1,2} ?日"#,
            #"(?:19|20)(?:\d{6}|\d\d \d{1,2} \d{1,2})(?!\d)"#,
            // The month can contain a misread digit, as in Apri1.
            #"[A-Za-z][A-Za-z0-9]{2,8}\.? ?\d{1,2}(?:st|nd|rd|th)?[,. ] ?\d{4}"#,
            #"\d{1,2}(?:st|nd|rd|th)? ?[A-Za-z][A-Za-z0-9]{2,8}\.?,? ?\d{4}"#,
        ].joined(separator: "|")

        patterns = try [
            keys,
            #"(?i:bearer|authorization ?: ?basic) (?<value>(?:"# + mixed + ink + "{8,}" + split + ")" + rest + ")",
            #"(?i:key|token|secret)"# + note + #" ?[=:] ?["']?(?<value>(?:"# + mixed + ink + "{8,}" + split + ")" + rest + ")",
            #"(?:(?i:(?:api|secret|access)[ _-]?(?:key|token)|client[ _-]?secret)|APIキー|シークレット(?:キー)?|トークン)"# + gapToValue + "(?<value>"
                + "(?:" + mixed + ink + "{12,}" + split + ")" + rest + ")",

            // A password can contain spaces, and OCR can add them. After a
            // colon, take everything up to other text or the next label.
            "(?:" + password + ")」?" + note + #" ?[=:「] ?(?<value>"#
                + #"(?!(?i:string|str|null|nil|none|undefined|true|false|required|optional|forgot|reset|change)(?:[\s;,)?|]|&[\w.-]+=|$))"#
                + "(?!" + rule + #")(?=[^\s、。]*[A-Za-z0-9])"# + word
                + #"(?: (?![A-Za-z_ ]{1,20}[=:])(?=[!-~\p{Latin}])"# + word + ")*)",
            // Without a colon, "Password settings" is more likely.
            "(?:" + password + ")" + note + #"(?: |(?<=必須|必須\)))(?<value>(?=[!-~\p{Latin}]*\d)(?=[!-~\p{Latin}]*\p{L})[!-~\p{Latin}]{6}"#
                + "(?:" + word + ")?)",
            #"://[^/\s@:]*:(?<value>[^/\s]+)@"#,
            #"(?:"# + password + #"|暗証番号|(?<![A-Za-z])(?i:pin(?:[ _]?(?:コード|番号|code))?))"# + gapToValue
                + #"(?<value>\d{4,}"# + groups + #"(?!\d|\p{Han}|/\d{1,2}(?!\d))(?:(?:[!@#$%^&*+=?~_-]|\.(?=\d))[!-.0-~]*)?)"#,

            // Don't check the checksum: one misread digit would hide a card.
            // A row of years is not a card.
            #"(?<![0-9.-])(?!(?:(?:19|20)\d\d"# + gap + "){3})" + card(#"[\dOo]{4}(?:"# + gap + #"[\dOo]{4}){3,}"#) + "(?![A-Za-z0-9-])",
            "(?<![A-Za-z0-9.-])" + card(#"3\d{3}"# + gap + #"\d{6}"# + gap + #"\d{5}"#) + "(?![A-Za-z0-9-])",
            "(?<![A-Za-z0-9.-])" + card(#"(?:[2-6]\d{15}|3\d{13,14})"#) + "(?![A-Za-z0-9-])",
            #"(?:カード(?:番号)?|(?i:card(?:[ _]?(?:number|no\.?))?))"# + gapToValue + card(#"\d(?:[-ー ]?\d){12,18}"#) + #"(?!\d)"#,
            #"(?:有効期限|(?i:exp(?:i?r[a-z]{0,6})?\.?(?:[ _]date)?|(?:valid|good)[ _]thru))"# + gapToValue
                + #"(?<value>[018]\d ?/ ?(?:20)?\d{2}(?: ?\d{3,4}| ?/ ?(?:\d{3}|(?!20)\d{4})(?!\d))?|20\d{2} ?/ ?[018]\d)(?!\d|/\d{1,4}(?![\d-]))"#,
            #"(?:(?<![A-Za-z])(?i:cvc|cvv)(?:2(?!\d))?|セキュリティ(?:コード|番号)|(?i:security(?=[ _]?code)))(?:[ _]?(?i:code))?"# + gapToValue
                + #"(?<value>\d{3,4}(?!\d)(?:-\d+)*)"#,

            // Up to 299, since OCR can read 200 as 288.
            #"(?<![A-Za-z0-9.])(?<!(?:(?<![A-Za-z])(?i:version|section|ver\.?|build)|第|§)[: ]{0,2})"#
                + #"(?<value>[0-2]?\d{1,2}(?:\.[0-2]?\d{1,2}){3})(?![A-Za-z0-9]|\.\d)"#,
            // OCR can shorten :: to one colon or put spaces around it. Four
            // groups with a letter and a longer group rule out times and MACs.
            ipv6 + #"(?=[0-9: .]*[A-Fa-f]|\w+(?::\w+){7})(?=(?:[0-9A-Fa-f]{1,2}[: .]+)*[0-9A-Fa-f]{3,4}(?![A-Za-z0-9]))"#
                + #"(?<value>[0-9A-Fa-f]{1,4}(?: ?: ?[:.]? ?[0-9A-Fa-f]{1,4}){3,7}(?:::)?)(?![A-Za-z0-9])"#,
            ipv6 + #"(?=[A-Fa-f:]*\d)"#
                + #"(?<value>[0-9A-Fa-f]{3,4}(?::[0-9A-Fa-f]{1,4})*::[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)(?![A-Za-z0-9:])"#,

            #"(?:生年月日|誕生日|(?i:date[ _]of[ _]birth|birth[ _]?da(?:te|y)|(?<![a-z])(?:d\.?o\.?b\.?|born(?: on)?)))"#
                + gapToValue + "(?<value>" + date + #"|\d{1,2}/\d{1,2}(?!/?\d))"#,
            "(?<value>" + date + ") ?(?:生まれ|生(?!\\p{Han}))",

            #"(?:口座(?:番号)?[ :]*(?:(?:普通|当座|貯蓄)(?:預金)?)?|(?:普通|当座|貯蓄)(?:預金)?|(?i:account[ _]?(?:number|no\.?|#)))"# + gapToValue
                + #"(?!\d{1,6} ?[円年月人件回])(?<value>(?=(?:[- ]?\d){4})\d+"# + groups + ")",
            #"(?:免許証?(?:の)?番号|(?i:driver'?s?[ _]licen[sc]e(?:[ _]?(?:number|no\.?|#))?))"# + gapToValue + "(?:第 ?)?"
                + #"(?<value>\d(?:[- ]?\d){11}(?!\d)|(?=(?:[- ]?[A-Z0-9]){6})[A-Z-]*\d[A-Z0-9-]*(?: \d+)*)"#,
            "(?:マイナンバー|個人番号)" + gapToValue + #"(?<value>\d(?:[- ,]{0,2}\d){11}(?!\d))"#,
        ].map(regex)

        // Ordinary links stay visible unless a parameter grants access.
        secretLink = try regex(
            #"[?&#;](?:[\w.-]*(?i:(?:token|secret|signature|passw(?:or)?d|pwd|credential|(?:api|access)[_-]?key|jwt|oobcode)(?:[_-]?(?:hash|key|id|value|v?\d))?)"#
                + #"|[\w.-]*(?i:session(?:_?id)?)|(?i:pass|sig|auth|sid|otp|ticket))=(?!(?i:true|false)(?:[&#]|$))[^&#\s]{4,}"#
                // key=updated_at is a sort order, and code=7203 a stock.
                + #"|[?&#;](?i:key|code)=(?=[^&#\s]*\d)[^&#\s]{6,}|://[^/\s@]+:[^/\s@]+@"#
        )
        orderNumber = try regex(
            #"(?:[注受]文(?:番号|ID|No\.?)|受注番号|商品(?:番号|コード)|品番|型番"#
                + #"|(?i:order[ _]?(?:number|no\.?|id|#)|(?<![a-z])(?:sku|isbn)))[ :#]*$"#
        )
        // A labelled phone number, password or token can look like a time.
        numberLabel = try regex(
            "(?:" + password + #"|暗証番号|トークン|キー|(?i:(?<![a-z])pin|token|secret|key)|(?:電話|携帯|連絡先|ファックス|郵便)(?:番号)?|(?i:(?<![a-z])(?:tel|fax|(?:tele)?phone|mobile|cell|call|contact)\.?(?:[ _]?(?:number|no\.?|#|番号))?)"#
                + #"|〒|住所|(?:届け?|配送|送付|発送|送り|宛)先|(?i:(?<![a-z])(?:address|ship(?:ping)? to|zip(?: ?code)?|post(?:al)? ?code)))"# + note + #"[ :=."']*$"#
        )
        pageLabel = try regex(#"(?:(?<![A-Za-z])(?:pp?\.|[Pp]ages?)|ページ|頁|[¥$€£]) ?$"#)
        quantity = try regex(
            #"^ ?(?:(?:件|個|人|名|円|回|本|枚|冊|台|点|歳|品|文字|字|語|頁|ページ|時間|分|秒|年)"#
                // A town can begin with the same character, as in 本町.
                + #"(?=以上|以下|未満|程度|前後|規模|\P{Han}|$)"#
                + #"|%|(?i:items?|pages?|people|users?|words?|px|ms|[kmg]b|[km]g|[km]m)(?![A-Za-z]))"#
        )
    }

    // MARK: - Matching

    /// `context` is the text of a neighbouring cell. It can hold the label
    /// for this text, but nothing inside the context itself is returned.
    func ranges(in text: String, after context: String = "") -> [Range<String.Index>] {
        let prefix = context.isEmpty ? "" : context + " "
        let input = Self.folded(prefix + text)
        let whole = NSRange(location: 0, length: input.utf16.count)
        let offset = prefix.utf16.count
        return patterns.flatMap { $0.matches(in: input, range: whole) }.compactMap { match in
            let value = match.range(withName: "value")
            guard value.location >= offset else { return nil }
            return Range(NSRange(location: value.location - offset, length: value.length), in: text)
        }
    }

    func grantsAccess(_ link: Substring) -> Bool {
        let link = Self.folded(String(link))
        return secretLink.matches(link) || knownKeys.matches(link)
    }

    /// NSDataDetector also accepts order numbers, times and quantities. Only
    /// reject what cannot be a phone number or postcode, or is labelled as
    /// something else: a wrong suggestion is safer than a missed number.
    func isPhoneNumber(_ range: Range<String.Index>, in text: String, after left: String?, below header: String?) -> Bool {
        let number = Self.folded(String(text[range]))
        let before = Self.folded(String(text[..<range.lowerBound]))
        let atStart = before.allSatisfy(\.isWhitespace)
        let rowLabel = atStart ? left.map(Self.folded) : before
        let columnLabel = atStart ? header.map(Self.folded) : nil
        let labels = [rowLabel, columnLabel].compactMap { $0 }
        if labels.contains(where: numberLabel.matches) { return true }

        let digits = number.filter(\.isNumber)
        if number.first == "+" || number.first == "(" || digits.first == "0" { return true }
        let parts = number.split { !$0.isNumber }.map(String.init)
        // An order number is one word on the same row as its label.
        if let rowLabel, orderNumber.matches(rowLabel), !number.contains(" "), parts.count < 3 || digits.count > 11 {
            return false
        }
        if parts.count == 1 {
            // Numbers with a separator can be phone numbers or postcodes
            // further down the same column.
            if let columnLabel, orderNumber.matches(columnLabel) { return false }
            // The current Unix time starts with 1. Among phone numbers, only
            // toll-free ones do: 1300 or 1800, where OCR can read 0 as 8. The
            // few days in 2011 and 2027 with the same digits are suggested too.
            if digits.count == 10, digits.starts(with: #/1[38][08]{2}/#) { return true }
            return !(digits.first == "1" && [10, 13].contains(digits.count))
        }
        // A date, even if OCR misread the year.
        if parts.map(\.count) == [4, 2, 2] { return false }
        // The end of a quantity or page range never starts with 0, unlike
        // that of many postcodes.
        if parts.count == 2, parts[0].count <= 4, parts[1].count <= 6, parts[1].first != "0" {
            let after = Self.folded(String(text[range.upperBound...]))
            return !(quantity.matches(after) || labels.contains(where: pageLabel.matches))
        }
        return true
    }

    // MARK: - OCR variants

    /// Vision can return full-width forms, long dashes or Cyrillic and Greek
    /// letters that look like the original. Each replacement is one UTF-16
    /// unit long, so offsets still refer to the original text.
    static func folded(_ text: String) -> String {
        String(decoding: text.utf16.map { unit in
            switch unit {
            case 0xFF01...0xFF5E: unit - 0xFEE0
            case 0x3000, 0x00A0: 0x20
            default: lookalikes[unit] ?? unit
            }
        }, as: UTF16.self)
    }

    private static let lookalikes: [UInt16: UInt16] = {
        let pairs = zip(
            "‐‑‒–—―−×Øø’‘“”АВЕЅІЈКМНОРСТУХЗаеѕіјорсухΑΒΕΖΗΙΚΜΝΟΡΤΥΧο".utf16,
            "-------x00''\"\"ABESIJKMHOPCTYX3aesijopcyxABEZHIKMNOPTYXo".utf16
        )
        return Dictionary(uniqueKeysWithValues: pairs)
    }()
}

private nonisolated extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }
}
