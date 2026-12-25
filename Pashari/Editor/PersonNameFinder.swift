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
                names += try await askModel(about: part, until: min(deadline, .now + partTimeLimit))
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

    /// Without any names in the text, the model can repeat itself until it
    /// runs out of room. Stream the answer, so that it can stop early and
    /// still return the names it has already found.
    @available(macOS 26.0, *)
    private static func askModel(about text: String, until deadline: ContinuousClock.Instant) async throws -> [String] {
        try await withThrowingTaskGroup(of: [String]?.self) { group in
            group.addTask {
                // A new session each time, so earlier parts don't fill the context.
                let session = LanguageModelSession(instructions: Answer.instructions)
                let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 800)
                var names: [String] = []
                do {
                    for try await answer in session.streamResponse(to: text, generating: Answer.self, options: options) {
                        guard answer.content.mentionsPeople != false else { return [] }
                        let found = answer.content.names ?? []
                        // The kind comes last, so the name before it is complete.
                        names = found.filter { $0.kind == .person }.compactMap(\.name)
                        if let last = found.last?.name, found.count(where: { $0.name == last }) > 3 { break }
                    }
                } catch where !names.isEmpty || Task.isCancelled {}
                return names
            }
            group.addTask {
                try? await Task.sleep(until: deadline)
                return nil
            }
            defer { group.cancelAll() }
            if let names = try await group.next() ?? nil { return names }
            group.cancelAll()
            return try await group.next()?.flatMap(\.self) ?? []
        }
    }

    // MARK: - Finding the names in the image

    /// The model can drop spaces, add さん or replace 髙 with 高. Compare
    /// letters only, but return ranges in the original lines.
    static func ranges(of names: [String], in lines: [String]) -> [[Range<String.Index>]] {
        let letters = lines.map(Letters.init)
        var results = lines.map { _ in [Range<String.Index>]() }
        for name in Set(names) where isPlausible(name) {
            var found = letters.map { $0.ranges(of: name, allowingMistake: false) }
            if found.allSatisfy(\.isEmpty) {
                found = letters.map { $0.ranges(of: name, allowingMistake: true) }
            }
            // A form can split a name into two fields, and a message can use
            // the first name alone. Match the case, since Will is also a word.
            let parts = name.split(separator: " ").filter { $0.utf8.count > 2 }
            for i in lines.indices {
                results[i] += found[i]
                results[i] += parts.flatMap { part in
                    letters[i].ranges(of: String(part), allowingMistake: false).filter { lines[i][$0] == part }
                }
            }
        }
        // Keep one selectable match for "Alice Smith" and "Alice".
        return results.map { ranges in
            Set(ranges).filter { range in !ranges.contains { $0 != range && $0.contains(range) } }
                .sorted { $0.lowerBound < $1.lowerBound }
        }
    }

    /// The model sometimes returns codes, headlines or the label itself.
    private static func isPlausible(_ name: String) -> Bool {
        let labels: Set = ["氏名", "名前", "担当", "電話", "from", "to", "mr.", "password", "dob"]
        // isNumber is also true for the 一 and 三 in many names.
        return !PersonalInfoPatterns.folded(name).contains { ("0"..."9").contains($0) } && !labels.contains(name.lowercased())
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

        func ranges(of name: String, allowingMistake: Bool) -> [Range<String.Index>] {
            let title = #/(?:さん|さま|様|氏|殿|くん|君|ちゃん|先生)$/#
            let bare = name.trimmingCharacters(in: .whitespaces).replacing(title, with: "")
            let name = Letters(bare.isEmpty ? name : bare).letters.map(\.character)
            guard !name.isEmpty, name.count <= letters.count, name.contains(where: \.isLetter),
                  !allowingMistake || name.count >= 4 else { return [] }
            return (0...(letters.count - name.count)).compactMap { start in
                let end = start + name.count
                let mistakes = zip(letters[start..<end], name).count { $0.character != $1 }
                guard mistakes <= (allowingMistake ? 1 : 0), isWholeName(start..<end) else { return nil }
                return letters[start].index..<text.index(after: letters[end - 1].index)
            }
        }

        /// Skip Bob in Bobby, 林 in 小林 and 山口 in 山口県.
        private func isWholeName(_ range: Range<Int>) -> Bool {
            let start = letters[range.lowerBound].index
            let end = text.index(after: letters[range.upperBound - 1].index)
            let before = text[..<start].last, after = text[end...].first
            if text[start].isASCII, let before, before.isASCII, before.isLetter { return false }
            guard let after else { return true }
            if letters[range.upperBound - 1].character.isASCII { return !(after.isASCII && after.isLetter) }
            if range.count == 1 {
                return !(before?.isHan ?? false) && (!after.isHan || "様氏殿君".contains(after))
            }
            return !"県市区町村駅屋店".contains(after)
        }

        private static let variants: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
            "髙邊邉﨑齋齊斉濵濱德𠮷澤廣國嶋眞惠櫻瀧龍曾彌靜榮",
            "高辺辺崎斎斎斎浜浜徳吉沢広国島真恵桜滝竜曽弥静栄"
        ))
    }
}

private nonisolated extension Character {
    var isHan: Bool { unicodeScalars.first?.properties.isIdeographic ?? false }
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
