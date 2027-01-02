import Foundation

/// Protects amounts said in two parts from cleanup. Vedu Scribe can take the second part for a
/// self-correction ("3 billion 300 million" → "300 million") and miscounts big numbers in words
/// ("nine billion forty million" → "$940 million").
///
/// - Before cleanup, `joined` works such an amount out exactly: "3.3 billion".
/// - After it, `restoringParts` puts back a part of a measurement that went missing:
///   "2 weeks 3 days" → "3 days".
///
/// Both leave anything ambiguous alone: years, ranges, lists, and parts with punctuation or a
/// correction between them.
nonisolated enum SpokenAmounts {
    private static let small: [String: Int] = {
        let units = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                     "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        var values = Dictionary(uniqueKeysWithValues: zip(units, 1...))
        for (index, ten) in tens.enumerated() {
            values[ten] = (index + 2) * 10
            for unit in 0..<9 { values["\(ten)-\(units[unit])"] = (index + 2) * 10 + unit + 1 }
        }
        return values
    }()
    private static let scales = ["thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000, "trillion": 1_000_000_000_000]
    /// Words after which an amount isn't what it looks like: "two point three billion", "between
    /// two million and three hundred thousand".
    private static let blocking: Set = ["point", "between", "either", "minus", "oh", "zero", "hundred"]

    // MARK: Before cleanup

    static func joined(_ text: String) -> String {
        let tokens = self.tokens(in: text)
        var result = text
        var replacements: [(Range<String.Index>, String)] = []
        var index = 0
        while index < tokens.count {
            guard let amount = amount(at: index, in: tokens) else { index += 1; continue }
            let before = index > 0 ? tokens[index - 1] : nil
            let blocked = before.map { !$0.endsClause && (isNumber($0) || blocking.contains($0.word)) } ?? false
            if !blocked, let written = amount.written {
                let last = tokens[amount.end - 1]
                replacements.append((tokens[index].core.lowerBound..<last.core.upperBound, amount.currency + written))
            }
            index = amount.end
        }
        for (range, written) in replacements.reversed() { result.replaceSubrange(range, with: written) }
        return result
    }

    private struct Token {
        /// Lowercase, without currency and punctuation around it.
        let word: String
        let currency: String
        /// The token without the punctuation around it, but with its currency sign.
        let core: Range<String.Index>
        /// Punctuation follows, so the next word starts something new.
        let endsClause: Bool
    }

    private static func tokens(in text: String) -> [Token] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            guard let first = token.firstIndex(where: { $0.isLetter || $0.isNumber || "$£€₹".contains($0) }),
                  let last = token.lastIndex(where: { $0.isLetter || $0.isNumber }), first <= last else { return nil }
            let currency = "$£€₹".contains(token[first]) ? String(token[first]) : ""
            let end = token.index(after: last)
            return Token(word: token[first..<end].dropFirst(currency.count).lowercased(), currency: currency,
                         core: first..<end, endsClause: end < token.endIndex)
        }
    }

    private static func isNumber(_ token: Token) -> Bool {
        small[token.word] != nil || scales[token.word] != nil || token.word == "hundred" || token.word.first?.isNumber == true
    }

    private struct Amount {
        var end: Int
        var currency: String
        /// Nil when it should stay as it was said.
        var written: String?
    }

    /// The amount starting at `start`: groups under a thousand, each with a smaller scale than
    /// the one before. Nil if there's no scaled group there.
    private static func amount(at start: Int, in tokens: [Token]) -> Amount? {
        var total = 0, parts = 0, index = start, lastScale = Int.max
        let currency = tokens[start].currency
        while index < tokens.count {
            var next = index
            if parts > 0 {
                if tokens[index - 1].endsClause { break }
                if tokens[index].word == "and", !tokens[index].endsClause { next += 1 }
            }
            guard next < tokens.count, let group = group(at: next, in: tokens) else { break }
            guard parts == 0 || tokens[next].currency.isEmpty || tokens[next].currency == currency else { break }
            if group.end < tokens.count, !tokens[group.end - 1].endsClause, let scale = scales[tokens[group.end].word] {
                guard scale < lastScale else { break }
                total += group.value * scale
                lastScale = scale
                parts += 1
                index = group.end + 1
            } else {
                // "three hundred thousand two hundred", but not "two million twenty left".
                guard parts > 0, lastScale == 1_000, next == index, group.value >= 100 else { break }
                total += group.value
                parts += 1
                index = group.end
                break
            }
        }
        guard parts > 0 else { return nil }
        var amount = Amount(end: index, currency: currency)
        // One part needs no joining, and four digits could be a year.
        guard parts > 1, total >= 10_000 else { return amount }
        // More of the number follows that this doesn't understand: "… and fifty", "… and a half".
        if !tokens[index - 1].endsClause, index < tokens.count {
            if isNumber(tokens[index]) || tokens[index].word == "point" { return amount }
            if tokens[index].word == "and", index + 1 < tokens.count,
               isNumber(tokens[index + 1]) || tokens[index + 1].word == "a" { return amount }
        }
        amount.written = written(total)
        return amount
    }

    /// A number from 1 to 999: "300", "forty five", "a hundred", "two hundred and fifty".
    private static func group(at start: Int, in tokens: [Token]) -> (value: Int, end: Int)? {
        if let value = Int(tokens[start].word) { return (1..<1_000).contains(value) ? (value, start + 1) : nil }
        func word(_ index: Int) -> String? {
            index < tokens.count && !tokens[index - 1].endsClause ? tokens[index].word : nil
        }
        func underHundred(_ index: Int) -> (value: Int, end: Int)? {
            guard let first = index == start ? tokens[start].word : word(index), let value = small[first] else { return nil }
            if value >= 20, value % 10 == 0, let next = word(index + 1).flatMap({ small[$0] }), next < 10 {
                return (value + next, index + 2)
            }
            return (value, index + 1)
        }
        guard let first = tokens[start].word == "a" ? (1, start + 1) : underHundred(start) else { return nil }
        guard first.0 < 10, word(first.1) == "hundred" else {
            // "a" only counts before "hundred" or a scale.
            return tokens[start].word != "a" || word(first.1).flatMap { scales[$0] } != nil ? first : nil
        }
        let hundreds = first.0 * 100, end = first.1 + 1
        if let rest = underHundred(end) { return (hundreds + rest.value, rest.end) }
        // "two hundred and fifty thousand", unless a new part starts after "and".
        if word(end) == "and", let rest = underHundred(end + 1) { return (hundreds + rest.value, rest.end) }
        return (hundreds, end)
    }

    /// "3.3 billion" when that is exact with at most three decimals, else "1,200,300".
    private static func written(_ total: Int) -> String {
        for name in ["trillion", "billion", "million"] {
            let scale = scales[name]!
            guard total >= scale else { continue }
            guard total % (scale / 1_000) == 0 else { break }
            let decimals = String(total % scale / (scale / 1_000) + 1_000).dropFirst()
            let trimmed = String(decimals).replacing(/0+$/, with: "")
            return "\(total / scale)\(trimmed.isEmpty ? "" : ".\(trimmed)") \(name)"
        }
        return total.formatted(.number.locale(Locale(identifier: "en_US")))
    }

    // MARK: After cleanup

    /// Units said together, largest first, each with every way it is written (singular).
    private static let unitFamilies: [[[String]]] = [
        [["year", "yr", "y"], ["month", "mo"], ["week", "wk", "w"], ["day", "d"], ["hour", "hr", "h"],
         ["minute", "min", "m"], ["second", "sec", "s"]],
        [["terabyte", "tb"], ["gigabyte", "gig", "gb"], ["megabyte", "meg", "mb"], ["kilobyte", "kb"]],
        [["tonne", "ton", "t"], ["kilogram", "kilogramme", "kilo", "kg"], ["gram", "gramme", "g"]],
        [["stone", "st"], ["pound", "lb"], ["ounce", "oz"]],
        [["kilometre", "kilometer", "km"], ["metre", "meter", "m"], ["centimetre", "centimeter", "cm"],
         ["millimetre", "millimeter", "mm"]],
        [["mile", "mi"], ["yard", "yd"], ["foot", "feet", "ft"], ["inch", "inche", "in"]],
        [["litre", "liter", "l"], ["millilitre", "milliliter", "ml"]],
    ]

    static func restoringParts(from said: String, in cleaned: String) -> String {
        var result = cleaned
        for match in said.matches(of: /\b(\d{1,3}) ([A-Za-z]+) (and )?(\d{1,3}) ([A-Za-z]+)\b/) {
            let (_, first, firstUnit, _, second, secondUnit) = match.output
            // The end of a longer number, such as "1.5 days" or "1,200 days".
            if let before = said[..<match.range.lowerBound].last, ".,:/-".contains(before) { continue }
            let units = unitFamilies.lazy.compactMap { family -> (large: [String], smaller: [String])? in
                guard let a = family.firstIndex(where: { $0.contains(singular(firstUnit)) }),
                      let b = family.firstIndex(where: { $0.contains(singular(secondUnit)) }), a < b else { return nil }
                return (family[a], family[b])
            }.first
            guard let (large, smaller) = units else { continue }
            // In any spelling: cleanup may write "2 m 5 cm" as "2 meters 5 cm".
            let hasLarge = mentions(large, in: result), hasSmaller = mentions(smaller, in: result)
            // The part that is left was also said on its own: a correction ("1 hour 30 minutes. No,
            // 30 minutes."), or another amount that this one can't be told from.
            let others = [said[..<match.range.lowerBound], said[match.range.upperBound...]]
            func isSaidAgain(_ number: Substring, _ unit: [String]) -> Bool {
                let spellings = [String(number)] + small.filter { $0.value == Int(number) }.map(\.key)
                return spellings.contains { spelling in
                    unit.flatMap { [$0, $0 + "s"] }.contains { unit in
                        others.contains { place(of: "\(spelling) \(unit)", in: $0.lowercased()) != nil }
                    }
                }
            }
            if !hasLarge, !isSaidAgain(second, smaller), let place = place(of: "\(second) \(secondUnit)", in: result) {
                result.insert(contentsOf: "\(first) \(firstUnit) ", at: place.lowerBound)
            } else if !hasSmaller, !isSaidAgain(first, large), let place = place(of: "\(first) \(firstUnit)", in: result) {
                result.insert(contentsOf: " \(second) \(secondUnit)", at: place.upperBound)
            }
        }
        return result
    }

    /// Where an amount stands on its own, not as the end of a longer number ("65 seconds", "5.5
    /// years") or the start of a longer unit ("5 mm").
    private static func place(of amount: String, in text: String) -> Range<String.Index>? {
        text.ranges(of: amount).first { range in
            let before = text[..<range.lowerBound]
            if let last = before.last {
                if last.isLetter || last.isNumber { return false }
                if ".,:/-".contains(last), before.dropLast().last?.isNumber == true { return false }
            }
            return text[range.upperBound...].first?.isLetter != true
        }
    }

    private static func singular(_ unit: Substring) -> String {
        let unit = unit.lowercased()
        return unit.count > 2 && unit.hasSuffix("s") ? String(unit.dropLast()) : unit
    }

    private static func mentions(_ unit: [String], in text: String) -> Bool {
        // Apostrophes stay in the word, so "I'm" is not metres.
        text.matches(of: /(\d\s*)?([A-Za-z'’]+)/).contains { match in
            let word = singular(match.output.2)
            // "in" is only inches after a number.
            return unit.contains(word) && (word != "in" || match.output.1 != nil)
        }
    }
}
