import Foundation
import Testing
@testable import HeyVedu

struct DictionaryMatcherTests {
    private func matcher(_ entries: [(String, [String])]) -> DictionaryMatcher {
        DictionaryMatcher(entries: entries.map { PersonalDictionary.Entry(term: $0.0, alternatives: $0.1) })
    }

    @Test func rewritesAlternativesToTheTerm() {
        let m = matcher([("HeyVedu", ["hey vedu", "hay vedu"])])
        #expect(m.apply(to: "I use hey vedu daily") == "I use HeyVedu daily")
        #expect(m.apply(to: "Hay Vedu is great") == "HeyVedu is great")
    }

    @Test func fixesTheTermsOwnCasing() {
        let m = matcher([("HeyVedu", [])])
        #expect(m.apply(to: "try heyvedu now") == "try HeyVedu now")
    }

    @Test func toleratesPunctuationBetweenWords() {
        let m = matcher([("HeyVedu", ["hey vedu"])])
        #expect(m.apply(to: "Hey, vedu.") == "HeyVedu.")
        #expect(m.apply(to: "say hey. Vedu please") == "say HeyVedu please")
    }

    @Test func ignoresMatchesInsideLongerWords() {
        let m = matcher([("the", ["teh"])])
        #expect(m.apply(to: "tehran and teh cat") == "tehran and the cat")
        #expect(m.apply(to: "teh2") == "teh2")
    }

    @Test func lowercaseTermKeepsLeadingCapital() {
        let m = matcher([("the", ["teh"])])
        #expect(m.apply(to: "Teh cat") == "The cat")
    }

    @Test func mixedCaseTermIsWrittenExactly() {
        let m = matcher([("iPhone", ["eye phone"])])
        #expect(m.apply(to: "Eye phone sales") == "iPhone sales")
    }

    @Test func longestPhraseWins() {
        let m = matcher([("HeyVedu", ["hey vedu"]), ("HeyVedu Pro", ["hey vedu pro"])])
        #expect(m.apply(to: "buy hey vedu pro today") == "buy HeyVedu Pro today")
        #expect(m.apply(to: "buy hey vedu today") == "buy HeyVedu today")
    }

    @Test func firstEntryClaimingAPhraseWins() {
        let m = matcher([("Alpha", ["shared"]), ("Beta", ["Shared"])])
        #expect(m.apply(to: "shared") == "Alpha")
    }

    @Test func emptyAndBlankEntriesAreIgnored() {
        let m = matcher([("", ["x"]), ("Term", ["", "  ", ","])])
        #expect(m.apply(to: "x Term") == "x Term")
        #expect(DictionaryMatcher.empty.isEmpty)
        #expect(DictionaryMatcher.empty.apply(to: "unchanged") == "unchanged")
    }

    @Test func innerPunctuationInPhrasesIsKept() {
        let m = matcher([("Node.js", ["node js"]), ("C++", [])])
        #expect(m.apply(to: "I write node js and c++") == "I write Node.js and C++")
    }

    @Test(arguments: [
        (".NET", "Our net income grew.", "Our net income grew."),
        (".NET", "So...net income grew.", "So...net income grew."),
        (".NET", "I write .net code.", "I write .NET code."),
        ("--force", "Use force, then --force.", "Use force, then --force."),
        ("IT", "Ask IT about it.", "Ask IT about it."),
        ("US", "Tell us about the US.", "Tell us about the US."),
        ("Will", "I will ask Will.", "I will ask Will."),
        ("Apple Pay", "I ate an apple. Pay me back.", "I ate an apple. Pay me back."),
        ("Apple Pay", "- apple\n- pay rent", "- apple\n- pay rent"),
        ("Apple Pay", "Use apple pay.", "Use Apple Pay."),
        ("Dr Pepper", "A dr. pepper, please.", "A Dr Pepper, please."),
        ("Yahoo! Mail", "Open yahoo! mail.", "Open Yahoo! Mail."),
    ])
    func aTermOnlyChangesItself(term: String, text: String, expected: String) {
        #expect(matcher([(term, [])]).apply(to: text) == expected)
    }

    @Test func listedAlternativesAlwaysApply() {
        #expect(matcher([("US", ["us"])]).apply(to: "the us team") == "the US team")
        #expect(matcher([(".NET", ["dot net"])]).apply(to: "I use dot net.") == "I use .NET.")
        #expect(matcher([("HeyVedu", ["hey we do"])]).apply(to: "Hey. We do dictation.") == "HeyVedu dictation.")
    }

    @Test func closingPunctuationIsNotDoubled() {
        let m = matcher([("U.S.", ["usa"]), ("Yahoo!", [])])
        #expect(m.apply(to: "In the U.S. now, in the u.s.") == "In the U.S. now, in the U.S.")
        #expect(m.apply(to: "From the usa. Or usa?") == "From the U.S. Or U.S.?")
        #expect(m.apply(to: "yahoo! and yahoo is") == "Yahoo! and Yahoo! is")
    }

    @Test func addressesAreLeftAlone() {
        let m = matcher([("HeyVedu", ["hey vedu"]), ("ASP.NET", [])])
        for text in ["Mail rajan@heyvedu.com.", "See https://heyvedu.com/heyvedu.", "Go to heyvedu.com/download now.", "www.heyvedu.com"] {
            #expect(m.apply(to: text) == text)
        }
        #expect(m.apply(to: "heyvedu runs on asp.net") == "HeyVedu runs on ASP.NET")
    }

    @Test func normalizedIgnoresCaseAndSurroundingPunctuation() {
        #expect(DictionaryMatcher.normalized("Hey,  Vedu!") == "hey vedu")
        #expect(DictionaryMatcher.normalized(" , ") == "")
    }
}

struct PersonalDictionaryTests {
    @Test func savesAndReloadsEntries() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "HeyVeduTests-\(UUID().uuidString)/Dictionary.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let dictionary = PersonalDictionary(fileURL: url)
        #expect(dictionary.entries.isEmpty)
        dictionary.entries = [.init(term: "HeyVedu", alternatives: ["hey vedu"])]
        #expect(dictionary.matcher.apply(to: "hey vedu") == "HeyVedu")

        let reloaded = PersonalDictionary(fileURL: url)
        #expect(reloaded.entries == dictionary.entries)
        #expect(reloaded.matcher.apply(to: "hey vedu") == "HeyVedu")
    }

    @Test func unreadableFileLoadsEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "HeyVeduTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        #expect(PersonalDictionary(fileURL: url).entries.isEmpty)
    }
}
