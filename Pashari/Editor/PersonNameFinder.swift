import Foundation
import FoundationModels

/// Finds people's names with the language model built into macOS 26. Names
/// have no fixed shape, and NLTagger does not recognize Japanese ones.
///
/// The model is optional. Whenever it is missing, fails or takes too long,
/// the search continues with the names found so far.
nonisolated enum PersonNameFinder {
    /// The model has room for 4096 tokens, including its answer. Short parts
    /// also lose less text when one of them fails.
    static let maximumPartLength = 600
    private static let timeLimit = Duration.seconds(15)
    private static let partTimeLimit = Duration.seconds(4)

    static var isAvailable: Bool {
        guard #available(macOS 26.0, *) else { return false }
        return SystemLanguageModel.default.isAvailable
    }

    /// Returns names as the model spells them, which can differ from `text`.
    @concurrent
    static func names(in text: String) async -> [String] {
        guard #available(macOS 26.0, *), isAvailable else { return [] }
        let deadline = ContinuousClock.now + timeLimit
        var names: [String] = []
        // Handle the parts from top to bottom.
        var waiting = Array(parts(of: text).reversed())
        while let part = waiting.popLast(), !Task.isCancelled, .now < deadline {
            do {
                let answer = try await askModel(about: part, until: min(deadline, .now + partTimeLimit))
                names += answer.names
                // Continue a long list after the last name in the answer.
                if !answer.isComplete, let rest = rest(of: part, after: answer.names) { waiting.append(rest) }
            } catch {
                // One line in an unsupported language can reject the rest.
                let lines = part.split(separator: "\n")
                guard lines.count > 1 else { continue }
                let half = lines.count / 2
                waiting.append(lines[half...].joined(separator: "\n"))
                waiting.append(lines[..<half].joined(separator: "\n"))
            }
        }
        return names
    }

    /// Split between lines and don't send repeated ones, such as headers.
    static func parts(of text: String) -> [String] {
        var seen: Set<Substring> = []
        var parts: [String] = []
        for line in text.split(separator: "\n") where line.contains(where: \.isLetter) && seen.insert(line).inserted {
            if let last = parts.last, last.count + line.count < maximumPartLength {
                parts[parts.count - 1] += "\n" + line
            } else {
                parts.append(String(line.prefix(maximumPartLength)))
            }
        }
        return parts
    }

    static func rest(of part: String, after names: [String]) -> String? {
        let lines = part.split(separator: "\n").map(String.init)
        // Names can repeat, so look for the last new one and where it starts.
        var last: Int?
        var seen: Set<String> = []
        for name in names where seen.insert(name).inserted {
            last = (try? ranges(of: [name], in: lines))?.firstIndex { !$0.isEmpty } ?? last
        }
        guard let last, last + 1 < lines.count else { return nil }
        return lines[(last + 1)...].joined(separator: "\n")
    }

    private typealias Reply = (names: [String], isComplete: Bool)

    /// Without any names in the text, the model can repeat itself until it
    /// runs out of room. Stream the answer, so that it can stop early and
    /// still return the names it has already found.
    @available(macOS 26.0, *)
    private static func askModel(about text: String, until deadline: ContinuousClock.Instant) async throws -> Reply {
        try await withThrowingTaskGroup(of: Reply?.self) { group in
            group.addTask {
                // A new session each time, so earlier parts don't fill the context.
                let session = LanguageModelSession(instructions: Answer.instructions)
                let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 800)
                var names: [String] = []
                do {
                    for try await answer in session.streamResponse(to: text, generating: Answer.self, options: options) {
                        guard answer.content.mentionsPeople != false else { return ([], true) }
                        let found = answer.content.names ?? []
                        // The kind comes last, so the name before it is complete.
                        names = found.filter { $0.kind == .person }.compactMap(\.name)
                        if let last = found.last?.name, found.count(where: { $0.name == last }) > 3 { return (names, false) }
                    }
                } catch where !names.isEmpty || Task.isCancelled {
                    return (names, false)
                }
                // Cancelling can also end the stream without an error.
                return (names, !Task.isCancelled)
            }
            group.addTask {
                try? await Task.sleep(until: deadline)
                return nil
            }
            defer { group.cancelAll() }
            if let reply = try await group.next() ?? nil { return reply }
            group.cancelAll()
            return try await (group.next() ?? nil) ?? ([], false)
        }
    }

    // MARK: - Finding the names in the image

    /// The model can drop spaces, add さん or replace 髙 with 高. Compare
    /// letters only, but return ranges in the original lines.
    static func ranges(of names: [String], in lines: [String]) throws -> [[Range<String.Index>]] {
        let lineLetters = lines.map(Letters.init)
        var results = lines.map { _ in [Range<String.Index>]() }
        for name in Set(names.map(withoutTitle)) where isPlausible(name) {
            try Task.checkCancellation()
            let letters = Letters(name)
            var found = lineLetters.map { $0.ranges(of: letters, mistakes: 0) }
            if letters.letters.count >= 4, found.allSatisfy(\.isEmpty) {
                found = lineLetters.map { $0.ranges(of: letters, mistakes: 1) }
            }
            // A form can split a name into two fields, and a message can use
            // the first name alone. Match the case, since Will is also a word.
            // Two letters, as in Wu, must fill the field.
            let parts = name.split(separator: " ").map { Letters(String($0)) }
            for i in lines.indices {
                results[i] += found[i]
                for part in parts where parts.count > 1 {
                    results[i] += lineLetters[i].ranges(of: part, mistakes: 0).filter {
                        lines[i][$0] == part.text && (part.text.utf8.count > 2 || part.text.utf8.count == 2 && lines[i] == part.text)
                    }
                }
            }
        }
        // Keep one selectable match for "Alice Smith" and "Alice".
        return results.map { ranges in
            Set(ranges).filter { range in !ranges.contains { $0 != range && $0.contains(range) } }
                .sorted { $0.lowerBound < $1.lowerBound }
        }
    }

    private static func withoutTitle(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces)
            .replacing(#/^(?:Mr|Mrs|Ms|Dr|Prof)\b\.?\s*|\s*(?:さん|さま|様|氏|殿|くん|君|ちゃん|先生)$/#, with: "")
    }

    /// The model sometimes returns codes, headlines or the label itself.
    private static func isPlausible(_ name: String) -> Bool {
        let labels: Set = ["氏名", "名前", "担当", "電話", "name", "from", "to", "mr.", "password", "dob"]
        // OCR can put one digit in a name, as in Kenj1 Tanaka. Don't use
        // isNumber, which is also true for the 一 and 三 in many names.
        let digits = PersonalInfoPatterns.folded(name).count { ("0"..."9").contains($0) }
        return digits <= (name.contains(" ") ? 1 : 0) && !labels.contains(name.lowercased())
            // Names this long, such as 勅使河原 慎太郎, come with a space.
            && !(name.count > 6 && name.allSatisfy(\.isHan))
    }

    private struct Letters {
        let text: String
        var letters: [(character: Character, index: String.Index)] = []

        init(_ text: String) {
            self.text = text
            for index in text.indices where !text[index].isWhitespace {
                let folded = PersonalInfoPatterns.folded(text[index].lowercased())
                letters.append((folded.first.map { Self.variants[$0] ?? $0 } ?? text[index], index))
            }
        }

        func ranges(of name: Letters, mistakes allowed: Int) -> [Range<String.Index>] {
            let name = name.letters
            guard name.contains(where: \.character.isLetter), name.count <= letters.count else { return [] }
            return (0...(letters.count - name.count)).compactMap { start in
                var mistakes = 0
                for offset in name.indices where letters[start + offset].character != name[offset].character {
                    mistakes += 1
                    if mistakes > allowed { return nil }
                }
                let end = start + name.count
                guard isWholeName(start..<end) else { return nil }
                return letters[start].index..<text.index(after: letters[end - 1].index)
            }
        }

        /// Skip Bob in Bobby, リー in シリーズ, 林 in 小林 and 山口 in 山口県.
        private func isWholeName(_ range: Range<Int>) -> Bool {
            let first = letters[range.lowerBound].index, last = letters[range.upperBound - 1].index
            let before = text[..<first].last, after = text[text.index(after: last)...].first
            for (edge, next) in [(text[first], before), (text[last], after)] {
                guard let next else { continue }
                if edge.isASCII && next.isASCII && next.isLetter || edge.isKatakana && next.isKatakana { return false }
            }
            guard text[last].isHan else { return true }
            if range.count == 1, before?.isHan == true || after.map({ $0.isHan && !"様氏殿君".contains($0) }) == true {
                return false
            }
            // Unlike 山口市, 山口市長 is a person.
            guard let after, "県市区町村駅屋店".contains(after) else { return true }
            return text[text.index(after: last)...].dropFirst().first == "長"
        }

        private static let variants: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
            "髙邊邉﨑齋齊斉濵濱德𠮷澤廣國嶋眞惠櫻瀧龍曾彌靜榮",
            "高辺辺崎斎斎斎浜浜徳吉沢広国島真恵桜滝竜曽弥静栄"
        ))
    }
}

private nonisolated extension Character {
    var isHan: Bool { unicodeScalars.first?.properties.isIdeographic ?? false }
    var isKatakana: Bool { "ァ"..."ー" ~= self }
}

/// Asking whether there are any people first, and what each name refers to,
/// keeps the model from listing menus, places and brands as names.
@available(macOS 26.0, *)
@Generable
private nonisolated struct Answer {
    static let instructions = """
        Extract personal names of individual people from OCR text of a screenshot. Copy each name exactly as \
        written. Do not include companies, places, products, apps, job titles or usernames. Most screenshots show \
        only menus, settings, source code, product lists or place names and contain no person at all; return an \
        empty list for those. A word only counts if it names a real individual, for example because it follows \
        氏名, 担当 or From, is followed by さん or 様, or is a surname and a given name together.
        """

    @Generable
    enum Kind { case person, company, place, product, userInterface, other }

    @Generable
    struct Name {
        @Guide(description: "The name copied verbatim")
        var name: String
        @Guide(description: "What the name refers to in this text")
        var kind: Kind
    }

    @Guide(description: "Whether the text mentions any individual person by name")
    var mentionsPeople: Bool
    @Guide(description: "The names of those people. Empty if none.")
    var names: [Name]
}
