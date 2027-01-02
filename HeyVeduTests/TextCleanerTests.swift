import Foundation
import Testing
@testable import HeyVedu

/// A cleanup engine that returns scripted output, so the fallback logic in
/// `TextCleaner.clean` can be tested without a model.
final class FakeBackend: CleanupBackend {
    struct Failure: LocalizedError {
        var errorDescription: String? { "fake failure" }
    }

    var onStateChange: (() -> Void)?
    var available: TextCleaner.Availability = .available
    /// Splits transcripts at "|" when set.
    var splitsAtBars = false
    /// Output for each chunk; a missing entry throws.
    var outputs: [String: String] = [:]
    private(set) var cleanedChunks: [String] = []
    private(set) var contexts: [CleanupContext] = []
    private(set) var discardCount = 0

    func availability() -> TextCleaner.Availability { available }

    func discardPrepared() { discardCount += 1 }

    func chunks(of transcript: String, instructions: String) async -> [String] {
        guard splitsAtBars else { return [transcript] }
        return transcript.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func clean(_ chunk: String, instructions: String, context: CleanupContext) async throws -> String {
        cleanedChunks.append(chunk)
        contexts.append(context)
        guard let output = outputs[chunk] else { throw Failure() }
        return output
    }
}

@MainActor
struct TextCleanerTests {
    private func cleaner(_ backend: FakeBackend, enabled: Bool = true) -> TextCleaner {
        TextCleaner(isEnabled: enabled, engine: .dictationModel, backends: [
            .dictationModel: backend,
            .appleIntelligence: FakeBackend(),
        ])
    }

    @Test func disabledReturnsTheTranscript() async {
        let backend = FakeBackend()
        let result = await cleaner(backend, enabled: false).clean("um hello")
        #expect(result.text == "um hello")
        #expect(result.fallbackReason == "cleanup disabled")
        #expect(backend.cleanedChunks.isEmpty)
    }

    @Test func unavailableEngineReturnsTheTranscript() async {
        let backend = FakeBackend()
        backend.available = .unavailable("model missing")
        let result = await cleaner(backend).clean("um hello")
        #expect(result.text == "um hello")
        #expect(result.fallbackReason == "model missing")
        #expect(backend.discardCount == 1, "per-dictation state is released")
    }

    @Test func errorFallsBackToTheChunk() async {
        let backend = FakeBackend()
        let result = await cleaner(backend).clean("hello there")
        #expect(result.text == "hello there")
        #expect(result.fallbackReason == "fake failure")
    }

    @Test func outputIsUsedAsIs() async {
        let backend = FakeBackend()
        backend.outputs["new line test"] = "- list item"
        backend.outputs["um uh"] = ""
        let result = await cleaner(backend).clean("new line test")
        #expect(result.text == "- list item")
        #expect(await cleaner(backend).clean("um uh").text == "")
    }

    @Test func contextReachesTheBackendForEveryChunk() async {
        let backend = FakeBackend()
        backend.splitsAtBars = true
        backend.outputs["hi olga"] = "Hi Olga,"
        backend.outputs["thanks"] = "Thanks."
        let email = CleanupContext(format: .email)
        _ = await cleaner(backend).clean("hi olga | thanks", context: email)
        #expect(backend.contexts == [email, email])
        _ = await cleaner(backend).clean("hi olga")
        #expect(backend.contexts.last == .plain)
    }

    @Test func eachChunkGetsItsOwnVocab() async {
        let backend = FakeBackend()
        backend.splitsAtBars = true
        backend.outputs["ask pria"] = "Ask Priya."
        backend.outputs["deploy cooper netties"] = "Deploy Kubernetes."
        backend.outputs["lunch at noon"] = "Lunch at noon."
        let vocabulary = VocabularyMatcher(entries: [.init(term: "Kubernetes"), .init(term: "Priya")])
        let email = CleanupContext(format: .email)
        _ = await cleaner(backend).clean("ask pria | deploy cooper netties | lunch at noon", context: email, vocabulary: vocabulary)
        #expect(backend.contexts.map(\.vocab) == [["Priya"], ["Kubernetes"], []])
        #expect(backend.contexts.allSatisfy { $0.format == .email })
    }

    @Test func emailChunksKeepTheirLayout() async {
        let backend = FakeBackend()
        backend.splitsAtBars = true
        backend.outputs["one"] = "Hi Olga,\n\nCan you send the logs?"
        backend.outputs["two"] = "And the report."
        backend.outputs["three"] = "Thanks,\nRajan"
        let result = await cleaner(backend).clean("one | two | three", context: CleanupContext(format: .email))
        #expect(result.text == "Hi Olga,\n\nCan you send the logs?\n\nAnd the report.\n\nThanks,\nRajan")
    }

    /// Said, what the model writes for it, and what it writes for the sentence in question alone.
    @Test(arguments: [
        ("Push it to Heroku tonight. Sorry, I meant Netlefy.", "Push it to Netlify tonight.",
         "Push it to Heroku tonight.", "Push it to Heroku tonight."),
        ("Put it on the Monday list and the Monday calendar. I meant Tuesday.", "Put it on the Tuesday list and the Tuesday calendar.",
         "Put it on the Monday list and the Monday calendar.", "Put it on the Monday list and the Monday calendar."),
        ("Bring three or five chairs. Make it six.", "Bring six chairs.",
         "Bring three or five chairs.", "Bring 3 or 5 chairs."),
    ])
    func theSpeakersOwnChangesStay(said: String, written: String, sentence: String, alone: String) async {
        let backend = FakeBackend()
        backend.outputs = [said: written, sentence: alone]
        let result = await cleaner(backend).clean(said)
        #expect(result.text == written)
        #expect(backend.cleanedChunks.allSatisfy { $0 == said || $0 == sentence })
    }

    @Test func aNameTheModelSwapsOnItsOwnIsPutBack() async {
        let backend = FakeBackend()
        backend.outputs["Um, so. Deploy it to Warsal tonight."] = "Deploy it to AWS tonight."
        backend.outputs["Deploy it to Warsal tonight."] = "Deploy it to AWS tonight."
        #expect(await cleaner(backend).clean("Um, so. Deploy it to Warsal tonight.").text == "Deploy it to Warsal tonight.")
        // The model can't be asked: put it back, as the safer guess.
        backend.outputs["Deploy it to Warsal tonight."] = nil
        #expect(await cleaner(backend).clean("Um, so. Deploy it to Warsal tonight.").text == "Deploy it to Warsal tonight.")
    }

    @Test func onlyTheModelsOwnSwapIsPutBack() async {
        let backend = FakeBackend()
        let said = "Deploy it to Warsal tonight. Then ask Peter about it. I mean Elena."
        backend.outputs[said] = "Deploy it to AWS tonight. Then ask Helena about it."
        backend.outputs["Deploy it to Warsal tonight."] = "Deploy it to AWS tonight."
        backend.outputs["Then ask Peter about it."] = "Then ask Peter about it."
        #expect(await cleaner(backend).clean(said).text == "Deploy it to Warsal tonight. Then ask Helena about it.")
    }

    @Test func aLostChoiceIsAskedForAgain() async {
        let backend = FakeBackend()
        backend.outputs["Page four or five has the chart. Um."] = "Page 405 has the chart."
        backend.outputs["Page four or five has the chart."] = "Page 405 has the chart."
        backend.outputs["Page 4 or 5 has the chart. Um."] = "Page 4 or 5 has the chart."
        #expect(await cleaner(backend).clean("Page four or five has the chart. Um.").text == "Page 4 or 5 has the chart.")
    }

    @Test func plainAndChatChunksAreJoinedWithSpaces() {
        let pieces = ["Hi Mei,\nfirst.", "Second.", "Third."]
        #expect(TextCleaner.join(pieces, context: .plain) == "Hi Mei,\nfirst. Second. Third.")
        #expect(TextCleaner.join(pieces, context: CleanupContext(format: .message)) == "Hi Mei,\nfirst. Second. Third.")
        #expect(TextCleaner.join(["One.", "Two."], context: CleanupContext(format: .notes)) == "One. Two.")
        #expect(TextCleaner.join(["- One\n- Two", "Three."], context: CleanupContext(format: .notes)) == "- One\n- Two\n\nThree.")
    }
}

struct SentenceChunkerTests {
    /// One "token" per word.
    private static func wordCount(_ text: String) async -> Int? {
        text.split(whereSeparator: \.isWhitespace).count
    }

    @Test func shortTextIsOneChunk() async {
        let chunks = await SentenceChunker.chunks(of: "One two three.", budget: 10, tokenCount: Self.wordCount)
        #expect(chunks == ["One two three."])
    }

    @Test func splitsAtSentencesWithinBudget() async {
        let text = "One two three. Four five six. Seven eight nine."
        let chunks = await SentenceChunker.chunks(of: text, budget: 6, tokenCount: Self.wordCount)
        #expect(chunks == ["One two three. Four five six.", "Seven eight nine."])
    }

    @Test func splitsUnpunctuatedTextAtWhitespace() async {
        let text = "one two three four five six seven eight"
        let chunks = await SentenceChunker.chunks(of: text, budget: 3, tokenCount: Self.wordCount)
        #expect(chunks.allSatisfy { $0.split(separator: " ").count <= 3 })
        #expect(chunks.joined(separator: " ") == text)
    }

    /// Stands in for the model: a correction replaces the sentence before it, when both are there.
    private static func applyingCorrection(_ text: String) -> String {
        text.replacing("Set it to fifteen. Make that fifty.", with: "Set it to fifty.")
    }

    @Test func keepsACorrectionWithItsSentence() async {
        let text = "One two three. Set it to fifteen. Make that fifty. Seven eight nine."
        let current = await SentenceChunker.chunks(of: text, budget: 7, tokenCount: Self.wordCount)
        #expect(current == ["One two three. Set it to fifteen.", "Make that fifty. Seven eight nine."])
        let checked = await SentenceChunker.chunks(of: text, budget: 7, tokenCount: Self.wordCount) {
            Self.applyingCorrection($0)
        }
        #expect(checked == ["One two three.", "Set it to fifteen. Make that fifty.", "Seven eight nine."])
    }

    @Test func aSafeCutStaysWhereItWas() async {
        let text = "One two three. Four five six. Seven eight nine."
        // Casing and punctuation differ, the words don't.
        let chunks = await SentenceChunker.chunks(of: text, budget: 6, tokenCount: Self.wordCount) {
            $0.contains("Seven") && $0.contains("Six") ? $0 : $0.uppercased().replacing(".", with: "!")
        }
        #expect(chunks == ["One two three. Four five six.", "Seven eight nine."])
    }

    @Test func keepsTheCutWhenNoneIsSafeOrTheModelFails() async {
        let text = "One two three. Four five six. Seven eight nine."
        let expected = ["One two three. Four five six.", "Seven eight nine."]
        var calls = 0
        let neverSafe = await SentenceChunker.chunks(of: text, budget: 6, tokenCount: Self.wordCount) { _ in
            calls += 1
            return "different \(calls)"
        }
        #expect(neverSafe == expected)
        let failing = await SentenceChunker.chunks(of: text, budget: 6, tokenCount: Self.wordCount) { _ in nil }
        #expect(failing == expected)
    }

    @Test func textThatFitsIsNeverChecked() async {
        var calls = 0
        _ = await SentenceChunker.chunks(of: "One two. Three four.", budget: 4, tokenCount: Self.wordCount) {
            calls += 1
            return $0
        }
        #expect(calls == 0)
    }

    @Test func longUnpunctuatedSpeechIsNotChecked() async {
        var calls = 0
        let text = Array(repeating: "word", count: 1000).joined(separator: " ")
        let chunks = await SentenceChunker.chunks(of: text, budget: 400, tokenCount: Self.wordCount) {
            calls += 1
            return $0
        }
        #expect(calls == 0)
        #expect(chunks.joined(separator: " ") == text)
    }
}

struct CleanupEngineTests {
    /// Raw values are saved in settings and history; changing one would reset users' choice.
    @Test func rawValuesStayStable() {
        #expect(TextCleaner.Engine.allCases.map(\.rawValue) == ["dictationModel", "dictationModelPro", "appleIntelligence"])
        #expect(TextCleaner.Engine.defaultEngine == .dictationModel)
    }

    @Test func bothVeduScribeSizesTakeToneAndVocabulary() {
        #expect(TextCleaner.Engine.dictationModel.isVeduScribe)
        #expect(TextCleaner.Engine.dictationModelPro.isVeduScribe)
        #expect(!TextCleaner.Engine.appleIntelligence.isVeduScribe)
    }

    @Test func proIsAlwaysSupported() {
        #expect(TextCleaner.Engine.supported.starts(with: [.dictationModel, .dictationModelPro]))
    }
}
