import Foundation
import Observation
import os

/// Words the user wants written a particular way. After cleanup, every match of a term or
/// one of its alternatives is rewritten to the term exactly (`DictionaryMatcher.apply`).
///
/// Vedu Scribe is also told the few terms that may be in each chunk (`VocabularyMatcher`),
/// so it can fix mishearings no alternative lists ("cooper netties" → Kubernetes).
///
/// Stored in `Application Support/HeyVedu/Dictionary.json`. Only what the user types here
/// is kept; dictated text never is.
@Observable
final class PersonalDictionary {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        /// The spelling to write, e.g. "HeyVedu".
        var term: String
        /// What gets written instead, e.g. "hey vedu", "hay vedu". Matched without case.
        var alternatives: [String] = []
    }

    var entries: [Entry] {
        didSet {
            guard entries != oldValue else { return }
            matcher = DictionaryMatcher(entries: entries)
            vocabulary = VocabularyMatcher(entries: entries)
            save()
        }
    }

    /// Rebuilt whenever the entries change, so dictation never compiles patterns.
    private(set) var matcher: DictionaryMatcher
    /// Picks the terms Vedu Scribe is told about for each chunk; rebuilt with `matcher`.
    private(set) var vocabulary: VocabularyMatcher

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let logger = Logger(subsystem: "com.heyvedu.app", category: "Dictionary")

    init(fileURL: URL = PersonalDictionary.defaultFileURL) {
        self.fileURL = fileURL
        let loaded = Self.load(from: fileURL)
        entries = loaded
        matcher = DictionaryMatcher(entries: loaded)
        vocabulary = VocabularyMatcher(entries: loaded)
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HeyVedu/Dictionary.json")
    }

    private static func load(from url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            logger.error("Saving the dictionary failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Immutable, precompiled matcher that rewrites spoken phrases. Built from dictionary
/// entries, and from snippets (`SnippetExpander`).
///
/// A term's own spelling only changes text that is clearly the term: never an ordinary word
/// ("it" for IT, "net" for .NET) or words of two sentences ("an apple. Pay me"). Phrases the
/// user listed are mishearings, so they match whatever punctuation came between their words.
/// Nothing changes part of a web or email address.
nonisolated struct DictionaryMatcher: Sendable {
    /// Phrases that are all rewritten to `replacement`.
    struct Rule: Sendable {
        var replacement: String
        var phrases: [String]
        /// The replacement's own spelling, matched strictly so that only its case is fixed.
        var spelling: String?
        /// A lowercase-only replacement takes the matched text's leading capital.
        var adaptsCapital = true
    }

    private struct Pattern: Sendable {
        let entryIndex: Int
        let source: String
    }

    private let terms: [String]
    private let adaptsCapital: [Bool]
    private let patterns: [Pattern]
    /// One alternation of every pattern, longest first, each in its own capture group.
    private let regex: NSRegularExpression?

    static let empty = DictionaryMatcher(rules: [])

    var isEmpty: Bool { regex == nil }

    init(entries: [PersonalDictionary.Entry]) {
        self.init(rules: entries.map { entry in
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            // The term itself is matched too, so "heyvedu" is fixed to "HeyVedu".
            return Rule(replacement: term, phrases: entry.alternatives, spelling: term)
        })
    }

    init(rules: [Rule]) {
        var terms: [String] = []
        var adaptsCapital: [Bool] = []
        var patterns: [Pattern] = []
        var seen = Set<String>()
        for rule in rules {
            guard !rule.replacement.isEmpty else { continue }
            let index = terms.count
            terms.append(rule.replacement)
            adaptsCapital.append(rule.adaptsCapital)
            for (phrase, isSpelling) in rule.phrases.map({ ($0, false) }) + (rule.spelling.map { [($0, true)] } ?? []) {
                let words = Self.words(of: phrase)
                guard let first = words.first else { continue }
                if isSpelling, words.count == 1, Self.functionWords.contains(first.lowercased()) { continue }
                // The first entry claiming a phrase wins.
                guard seen.insert(Self.normalized(phrase)).inserted else { continue }
                var body = isSpelling ? Self.strictPattern(for: phrase)
                    : words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: Self.separator)
                // ".NET" isn't the end of "so...net income".
                if Self.startsWithSymbol(first) { body = #"(?<![.\-])"# + body }
                patterns.append(Pattern(entryIndex: index, source: body))
            }
        }
        // Longest first so "hey vedu pro" wins over "hey vedu" at the same position.
        patterns.sort { $0.source.count > $1.source.count }
        self.terms = terms
        self.adaptsCapital = adaptsCapital
        self.patterns = patterns
        if patterns.isEmpty {
            regex = nil
        } else {
            // Letters and digits on either side mean the phrase is part of a longer word, and
            // U+E000 that it's the number of a snippet's token.
            let alternation = patterns.map { "(\($0.source))" }.joined(separator: "|")
            regex = try? NSRegularExpression(
                pattern: #"(?<![\p{L}\p{N}\x{E000}])(?:"# + alternation + #")(?![\p{L}\p{N}])"#,
                options: [.caseInsensitive])
        }
    }

    /// Rewrites every match to its entry's term. A lowercase-only term keeps the matched
    /// text's leading capital ("Teh cat" → "The cat"); any other term is written exactly.
    func apply(to text: String) -> String {
        guard let regex else { return text }
        let source = text as NSString
        let result = NSMutableString()
        var cursor = 0
        let whole = NSRange(location: 0, length: source.length)
        let addresses = Self.address?.matches(in: text, range: whole).map(\.range) ?? []
        for match in regex.matches(in: text, range: whole) {
            guard let index = entryIndex(of: match) else { continue }
            if addresses.contains(where: { $0.length > match.range.length && NSUnionRange($0, match.range) == $0 }) { continue }
            result.append(source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            let matched = source.substring(with: match.range)
            var term = terms[index]
            if adaptsCapital[index], term == term.lowercased(), matched.first?.isUppercase == true, let first = term.first {
                term = first.uppercased() + term.dropFirst()
            }
            result.append(term)
            cursor = match.range.location + match.range.length
            // The term's own closing punctuation may already be there: "U.S" in "the U.S. now".
            for mark in term.reversed().prefix(while: { Self.edgePunctuation.contains($0) }).reversed() {
                let mark = String(mark) as NSString
                guard cursor + mark.length <= source.length,
                      source.substring(with: NSRange(location: cursor, length: mark.length)) == mark as String else { break }
                cursor += mark.length
            }
        }
        result.append(source.substring(from: cursor))
        return result as String
    }

    private func entryIndex(of match: NSTextCheckingResult) -> Int? {
        for (group, pattern) in patterns.enumerated() where match.range(at: group + 1).location != NSNotFound {
            return pattern.entryIndex
        }
        return nil
    }

    /// Between a phrase's words: whitespace and the punctuation that speech recognition and
    /// cleanup add or drop freely, so "hey we do" also matches "Hey, we do." and "Hey. We do".
    /// Not a line break, which cleanup puts between list items and paragraphs.
    private static let separator = #"(?:[,.;:!?\-–—]|[^\S\r\n])+"#
    /// The same without the end of a sentence.
    private static let separatorInSentence = #"(?:[,;:\-–—]|[^\S\r\n]|[.!?](?!\s))+"#

    /// Words whose lowercase form is nearly always the ordinary word, so a term like "IT" or
    /// "US" must not recapitalize them. Vedu Scribe is told about such terms and decides.
    private static let functionWords: Set<String> = [
        "a", "am", "an", "and", "are", "as", "at", "be", "but", "by", "can", "do", "for", "go", "he", "her", "him",
        "his", "i", "if", "in", "is", "it", "its", "may", "me", "my", "no", "not", "of", "on", "or", "our", "out",
        "she", "so", "that", "the", "them", "they", "this", "to", "up", "us", "was", "we", "what", "when", "who",
        "why", "will", "with", "you",
    ]

    /// Titles written with a full stop that doesn't end a sentence.
    private static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "prof", "st", "mt", "ft", "vs"]

    /// Web and email addresses.
    private static let address = try? NSRegularExpression(
        pattern: #"(?:https?://|www\.)\S+|[\w.+%-]+@[\w-]+(?:\.[\w-]+)+|"#
            + #"(?<![\w.])[\w-]+(?:\.[\w-]+)*\.(?:com|org|net|io|ai|dev|app|co|in|uk|eu|edu|gov|me|info|tv|so|sh|xyz)\b(?:/\S*)?"#)

    /// A term's own spelling, whose words may only be split by a sentence end if the term
    /// has one there itself ("Yahoo! Mail") or the word is a title ("Dr. Pepper").
    private static func strictPattern(for term: String) -> String {
        var pattern = "", separator = ""
        for word in term.split(whereSeparator: \.isWhitespace) {
            guard let trimmed = words(of: String(word)).first else { continue }
            pattern += separator + NSRegularExpression.escapedPattern(for: trimmed)
            let endsLikeSentence = word.last.map { ".!?".contains($0) } == true || abbreviations.contains(trimmed.lowercased())
            separator = endsLikeSentence ? Self.separator : separatorInSentence
        }
        return pattern
    }

    /// How two phrases compare for matching: same words, ignoring case and punctuation
    /// around them. Equal results mean the phrases match the same speech.
    static func normalized(_ phrase: String) -> String {
        words(of: phrase).joined(separator: " ").lowercased()
    }

    /// Whitespace-separated words of a phrase, without surrounding punctuation
    /// ("Hey," → "Hey"). Inner punctuation stays ("C++", "Node.js", "e-mail"), and so does a
    /// leading dot or dash, without which ".NET" or "--force" would be another word.
    private static func words(of phrase: String) -> [String] {
        phrase.split(whereSeparator: \.isWhitespace).compactMap { word in
            guard let start = word.firstIndex(where: { !edgePunctuation.contains($0) }),
                  let end = word.lastIndex(where: { !edgePunctuation.contains($0) }) else { return nil }
            let symbols = word[..<start].reversed().prefix { ".-".contains($0) }.reversed()
            return String(symbols) + word[start...end]
        }
    }

    private static let edgePunctuation: Set<Character> = Set(",.;:!?\"“”()-–—")

    private static func startsWithSymbol(_ word: String) -> Bool { word.first.map { ".-".contains($0) } == true }
}
