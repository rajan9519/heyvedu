import Foundation

/// Puts back a name that cleanup swapped for a different one. Vedu Scribe repairs misheard
/// names ("Netlefy" → Netlify), which is welcome, but when it doesn't recognize one it can
/// write another it knows ("Warsal", said "Vercel", → AWS). A strange spelling is easy to spot
/// and fix; the wrong company isn't.
///
/// A word is put back only when all of this holds:
/// - the speech model capitalized it mid-sentence, so it's a name;
/// - cleanup replaced it one for one, and left the words around it alone;
/// - the new word is spelled very differently and isn't a dictionary term sent with the text,
///   or it repeats a name said elsewhere ("He said Tuesday but he meant Thursday" → "He said
///   Thursday but he meant Thursday").
///
/// A swap can also be the speaker's own ("Push it to Heroku. Sorry, I meant Netlify."), which these
/// words alone don't show. `TextCleaner` asks the model about each one before putting a name back.
nonisolated enum NameGuard {
    /// Share of letters that must differ before a new word counts as another name.
    private static let differentName = 0.5

    struct Swap {
        /// The name as said: a slice of the transcript.
        let name: Substring
        /// The word in the cleaned text that took its place.
        let range: Range<String.Index>
    }

    /// Names that cleanup swapped for others, in the order they were written.
    static func swaps(from transcript: String, in cleaned: String, vocabulary: [String] = []) -> [Swap] {
        let said = words(in: transcript), written = words(in: cleaned)
        guard !said.isEmpty, !written.isEmpty else { return [] }
        let terms = Set(vocabulary.flatMap { words(in: $0).map(\.key) })
        let saidCounts = Dictionary(grouping: said, by: \.key).mapValues(\.count)
        var writtenCounts = Dictionary(grouping: written, by: \.key).mapValues(\.count)

        var swaps: [Swap] = []
        for (from, to) in replacements(said.map(\.key), written.map(\.key)) {
            let name = said[from], new = written[to]
            guard name.isNameMidSentence, name.key.count > 2, !name.hasDigits, !new.hasDigits, !terms.contains(new.key),
                  writtenCounts[new.key, default: 0] > saidCounts[new.key, default: 0] else { continue }
            if saidCounts[new.key] == nil {
                guard new.text.first?.isUppercase == true, !isAbbreviation(new.key, of: name.key),
                      distance(name.key, new.key) > differentName else { continue }
            }
            writtenCounts[new.key, default: 0] -= 1
            swaps.append(Swap(name: name.text, range: new.range))
        }
        return swaps
    }

    /// `swaps` must be in the order `swaps(from:in:vocabulary:)` gave them.
    static func undoing(_ swaps: [Swap], in cleaned: String) -> String {
        var result = cleaned
        for swap in swaps.reversed() { result.replaceSubrange(swap.range, with: swap.name) }
        return result
    }

    private struct Word {
        /// The word without the punctuation around it or a possessive ending: "Jane's" is the name Jane.
        let text: Substring
        let range: Range<String.Index>
        /// Lowercase letters and digits only.
        let key: String
        let isNameMidSentence: Bool
        var hasDigits: Bool { key.contains(where: \.isNumber) }
    }

    private static func words(in text: String) -> [Word] {
        var words: [Word] = []
        var startsSentence = true
        for token in text.split(whereSeparator: \.isWhitespace) {
            guard let first = token.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let last = token.lastIndex(where: { $0.isLetter || $0.isNumber }) else { continue }
            var word = token[first...last]
            if word.count > 2, ["'s", "’s"].contains(word.suffix(2).lowercased()) { word = word.dropLast(2) }
            words.append(Word(
                text: word, range: word.startIndex..<word.endIndex,
                key: word.lowercased().filter { $0.isLetter || $0.isNumber },
                isNameMidSentence: !startsSentence && word.first?.isUppercase == true))
            startsSentence = token[last...].contains { ".?!:".contains($0) }
        }
        return words
    }

    /// Index pairs of words replaced one for one: between the words both texts share, runs of
    /// the same length.
    private static func replacements(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        // Longest common subsequence, from the end.
        var lengths = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                lengths[i][j] = a[i] == b[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0, startA = 0, startB = 0
        func closeRun() {
            if i - startA == j - startB { pairs += zip(startA..<i, startB..<j) }
        }
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                closeRun()
                i += 1; j += 1
                startA = i; startB = j
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        i = a.count; j = b.count
        closeRun()
        return pairs
    }

    /// "Dr" for "Doctor": the same first letter, then letters in the same order.
    private static func isAbbreviation(_ short: String, of long: String) -> Bool {
        guard short.count < long.count, short.first == long.first else { return false }
        var rest = Substring(long)
        for letter in short {
            guard let index = rest.firstIndex(of: letter) else { return false }
            rest = rest[rest.index(after: index)...]
        }
        return true
    }

    private static func distance(_ a: String, _ b: String) -> Double {
        Double(VocabularyMatcher.levenshtein(a, b)) / Double(max(a.count, b.count))
    }
}
