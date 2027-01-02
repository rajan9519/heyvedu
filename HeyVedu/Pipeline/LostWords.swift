import Foundation

/// Catches two ways cleanup loses what was said, and words the transcript so it doesn't.
///
/// - A contrast the speech model wrote as its own sentence is dropped: "It costs 499 a month.
///   Not 599." → "It costs 499 a month." Joined with a comma, it stays.
/// - Two numbers with "or" are taken for a misheard single one: "Room three or five is booked,
///   so use room four twelve." → "Room 412 is booked, so use room 412." In figures, they stay.
///
/// `TextCleaner` cleans again with `reworded` only when `isMissing` finds a loss, so every other
/// dictation comes out as before. If a choice is lost again, its sentence stays as it was heard
/// (`keepingChoices`) and only the rest is cleaned. Anything that sounds like a self-correction is left
/// alone; for a choice, whose corrections take any form ("Make it six."), `TextCleaner` asks the model.
nonisolated enum LostWords {
    /// The transcript in a form cleanup keeps, or nil when it has neither pattern.
    static func reworded(_ said: String) -> String? {
        let tokens = self.tokens(in: said)
        var edits: [(Range<String.Index>, String)] = []
        for contrast in contrasts(in: tokens) {
            let before = tokens[contrast - 1]
            edits.append((before.range.upperBound..<tokens[contrast].range.upperBound, ", not"))
        }
        for choice in choices(in: tokens) {
            edits.append((tokens[choice.index].range, String(choice.first)))
            edits.append((tokens[choice.index + 2].range, String(choice.second)))
            for label in choice.labels {
                edits.append((tokens[label.range.lowerBound].range.lowerBound..<tokens[label.range.upperBound - 1].range.upperBound, label.figures))
            }
        }
        guard !edits.isEmpty else { return nil }
        var result = said
        for (range, text) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { result.replaceSubrange(range, with: text) }
        return result
    }

    /// Whether cleanup dropped a contrast or a choice that `reworded` can protect.
    static func isMissing(from cleaned: String, said: String) -> Bool {
        isContrastMissing(from: cleaned, said: said) || !missingChoices(from: cleaned, said: said).isEmpty
    }

    static func isContrastMissing(from cleaned: String, said: String) -> Bool {
        let tokens = self.tokens(in: said)
        return !contrasts(in: tokens).isEmpty && negations(in: self.tokens(in: cleaned)) < negations(in: tokens)
    }

    /// Where in `said` the choices that cleanup dropped or changed are.
    static func missingChoices(from cleaned: String, said: String) -> [String.Index] {
        let tokens = self.tokens(in: said), written = self.tokens(in: cleaned)
        let figures = Set(written.map { $0.word.filter(\.isNumber) })
        return choices(in: tokens).filter { choice in
            let kept = written.indices.dropLast(2).contains { index in
                written[index + 1].word == "or" && value(written[index]) == choice.first && value(written[index + 2]) == choice.second
            }
            return !kept || choice.labels.contains { !figures.contains($0.figures) }
        }.map { tokens[$0.index].range.lowerBound }
    }

    /// The reworded transcript cut around the sentences that offer a choice, which should be kept
    /// as they are. Nil when there are none.
    static func keepingChoices(_ reworded: String) -> [(text: String, isKept: Bool)]? {
        let tokens = self.tokens(in: reworded)
        let places = choices(in: tokens).map(\.index)
        guard !places.isEmpty else { return nil }
        var pieces: [(text: String, isKept: Bool)] = []
        var start = 0
        while start < tokens.count {
            let end = tokens[start...].firstIndex(where: \.endsSentence) ?? tokens.count - 1
            let isKept = places.contains { (start...end).contains($0) }
            let from = start == 0 ? reworded.startIndex : tokens[start].range.lowerBound
            let to = end + 1 < tokens.count ? tokens[end + 1].range.lowerBound : reworded.endIndex
            let text = reworded[from..<to].trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = pieces.last, last.isKept == isKept {
                pieces[pieces.count - 1].text = last.text + " " + text
            } else {
                pieces.append((text, isKept))
            }
            start = end + 1
        }
        return pieces
    }

    // MARK: Patterns

    /// Where "Not" starts a short sentence naming a figure or name the sentence before didn't.
    private static func contrasts(in tokens: [Token]) -> [Int] {
        tokens.indices.filter { start in
            guard start > 0, tokens[start].text == "Not", tokens[start].after.isEmpty, tokens[start - 1].after == ".",
                  let end = tokens[start...].firstIndex(where: \.endsSentence), (1...5).contains(end - start) else { return false }
            let fragment = tokens[(start + 1)...end]
            // "Not 3, 4." is a correction.
            guard fragment.dropLast().allSatisfy(\.after.isEmpty) else { return false }
            let previousStart = tokens[..<(start - 1)].lastIndex(where: \.endsSentence).map { $0 + 1 } ?? 0
            let previous = Set(tokens[previousStart..<start].map(\.word))
            guard fragment.contains(where: { ($0.isNumber || $0.text.first?.isUppercase == true) && !previous.contains($0.word) }) else { return false }
            // So is a figure on its own right after: "Not 3. 4."
            let next = tokens[(end + 1)...].prefix(2)
            if let last = next.firstIndex(where: \.endsSentence), next[...last].contains(where: \.isNumber) { return false }
            return !soundsCorrected(tokens[start...], sentences: 2)
        }
    }

    private struct Choice {
        /// The first number; "or" and the second follow it.
        let index: Int
        let first: Int, second: Int
        /// Other numbers after the same word, said digit by digit or in groups: "room four twelve".
        let labels: [(range: Range<Int>, figures: String)]
    }

    private static func choices(in tokens: [Token]) -> [Choice] {
        tokens.indices.dropLast(2).compactMap { index in
            guard tokens[index].after.isEmpty, tokens[index + 1].word == "or", tokens[index + 1].after.isEmpty,
                  let first = value(tokens[index]), let second = value(tokens[index + 2]),
                  // Part of a longer number: "twenty five or thirty", "two or three hundred".
                  index == 0 || tokens[index - 1].endsClause || !tokens[index - 1].isNumber,
                  tokens[index + 2].endsClause || index + 3 == tokens.count
                    || !(tokens[index + 3].isNumber || ["point", "and"].contains(tokens[index + 3].word)),
                  !soundsCorrected(tokens[(index + 3)...], sentences: 2) else { return nil }
            var labels: [(Range<Int>, String)] = []
            if index > 0, !tokens[index - 1].endsClause {
                for place in tokens.indices.dropLast() where place != index - 1 && tokens[place].word == tokens[index - 1].word {
                    if let label = label(at: place + 1, in: tokens) { labels.append(label) }
                }
            }
            return Choice(index: index, first: first, second: second, labels: labels)
        }
    }

    /// "four twelve" → 412, "three oh five" → 305, "nine twenty one" → 921.
    private static func label(at start: Int, in tokens: [Token]) -> (range: Range<Int>, figures: String)? {
        var parts: [Int] = [], end = start
        while end < tokens.count, let part = tokens[end].word == "oh" ? 0 : words[tokens[end].word] {
            parts.append(part)
            end += 1
            if tokens[end - 1].endsClause { break }
        }
        if end < tokens.count, !tokens[end - 1].endsClause, tokens[end].isNumber || tokens[end].word == "or" { return nil }
        guard let first = parts.first, (1...9).contains(first) else { return nil }
        let rest: Int
        switch parts.count {
        case 2 where parts[1] >= 10: rest = parts[1]
        case 3 where parts[1] == 0 && (1...9).contains(parts[2]): rest = parts[2]
        case 3 where parts[1] >= 20 && parts[1] % 10 == 0 && (1...9).contains(parts[2]): rest = parts[1] + parts[2]
        default: return nil
        }
        return (start..<end, String(first * 100 + rest))
    }

    private static let corrections: Set = ["no", "sorry", "actually", "wait", "mean", "meant", "instead", "rather", "scratch"]

    /// Whether the speaker seems to change their mind in the next `sentences` sentences.
    private static func soundsCorrected(_ tokens: ArraySlice<Token>, sentences: Int) -> Bool {
        var left = sentences
        for token in tokens {
            if corrections.contains(token.word) { return true }
            if token.endsSentence { left -= 1 }
            if left == 0 { return false }
        }
        return false
    }

    private static func negations(in tokens: [Token]) -> Int {
        tokens.count { $0.word == "not" || $0.word == "cannot" || $0.word.hasSuffix("n't") }
    }

    // MARK: Words

    private struct Token {
        /// As written, without the punctuation around it.
        let text: Substring
        let range: Range<String.Index>
        /// Lowercase, with straight apostrophes.
        let word: String
        /// The punctuation after it.
        let after: Substring
        var endsClause: Bool { !after.isEmpty }
        var endsSentence: Bool { after.contains { ".?!".contains($0) } }
        var isNumber: Bool {
            word.first?.isNumber == true || LostWords.words[word] != nil || ["hundred", "thousand", "million", "billion", "oh", "zero"].contains(word)
        }
    }

    private static func tokens(in text: String) -> [Token] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            guard let first = token.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let last = token.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return nil }
            let end = token.index(after: last)
            return Token(text: token[first..<end], range: first..<end,
                         word: token[first..<end].lowercased().replacing("’", with: "'"),
                         after: token[end...].filter { $0 != "%" }[...])
        }
    }

    /// 1 to 99 in words, hyphenated above twenty.
    private static let words: [String: Int] = {
        let units = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                     "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        var values = Dictionary(uniqueKeysWithValues: zip(units, 1...))
        for (index, ten) in ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"].enumerated() {
            values[ten] = (index + 2) * 10
            for unit in 1...9 { values["\(ten)-\(units[unit - 1])"] = (index + 2) * 10 + unit }
        }
        return values
    }()

    /// A whole number under a hundred, in words or figures.
    private static func value(_ token: Token) -> Int? {
        words[token.word] ?? Int(token.word).flatMap { (1..<100).contains($0) ? $0 : nil }
    }
}
