import Foundation
import Testing
@testable import HeyVedu

/// A speech engine whose load finishes when the test says so.
private actor FakeEngine: SpeechEngine {
    struct Failure: LocalizedError { var errorDescription: String? { "fake failure" } }

    nonisolated let name: String
    nonisolated let isDownloaded: Bool
    private let gate = AsyncStream<Bool>.makeStream()

    init(_ name: String, isDownloaded: Bool) {
        self.name = name
        self.isDownloaded = isDownloaded
    }

    nonisolated func finishLoading(success: Bool = true) { gate.continuation.yield(success) }

    func load(progress: @escaping @Sendable (SpeechLoadProgress) -> Void) async throws {
        progress(.downloading(0.4))
        for await success in gate.stream {
            if success { return }
            throw Failure()
        }
    }

    func transcribe(_ samples: [Float]) async throws -> String { name }
}

@MainActor
struct SpeechModelTests {
    private let defaults = UserDefaults(suiteName: "HeyVeduSpeechTests-\(UUID().uuidString)")!
    private let parakeet = FakeEngine("parakeet", isDownloaded: true)
    private let nano = FakeEngine("nano", isDownloaded: false)
    private let recording = Recording(samples: [0])

    private func makeModel() -> SpeechModel {
        SpeechModel(defaults: defaults) { [parakeet, nano] in $0 == .parakeet ? parakeet : nano }
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    private func readyModel() async throws -> SpeechModel {
        let model = makeModel()
        model.prepare()
        parakeet.finishLoading()
        try await wait { model.isReady && model.canChoose }
        return model
    }

    @Test func parakeetIsTheDefault() {
        #expect(makeModel().choice == .parakeet)
        defaults.set("a model from a newer version", forKey: "speechModel")
        #expect(makeModel().choice == .parakeet)
    }

    @Test func dictationKeepsWorkingUntilTheNewModelIsReady() async throws {
        let model = try await readyModel()
        model.choose(.cohereNano)
        try await wait { model.switching?.state == .downloading(0.4) }
        #expect(model.isReady && !model.isDownloadPending && !model.canChoose)
        #expect(try await model.transcribe(recording) == "parakeet")
        #expect(makeModel().choice == .parakeet)

        nano.finishLoading()
        try await wait { model.switching == nil }
        #expect(model.choice == .cohereNano && model.isReady)
        #expect(try await model.transcribe(recording) == "nano")
        #expect(makeModel().choice == .cohereNano)
    }

    @Test func aFailedSwitchKeepsTheOldModelAndCanBeRetried() async throws {
        let model = try await readyModel()
        model.choose(.cohereNano)
        nano.finishLoading(success: false)
        try await wait { model.switching?.state == .failed("fake failure") && model.canChoose }
        #expect(model.choice == .parakeet)
        #expect(try await model.transcribe(recording) == "parakeet")

        model.choose(.cohereNano)
        nano.finishLoading()
        try await wait { model.choice == .cohereNano }
        #expect(model.switching == nil)
    }

    @Test func choosingBeforeAnyModelWorksLoadsTheNewOneDirectly() async throws {
        let model = makeModel()
        model.choose(.cohereNano)
        #expect(model.choice == .cohereNano && model.isDownloadPending && model.switching == nil)
        nano.finishLoading()
        try await wait { model.isReady }
        #expect(try await model.transcribe(recording) == "nano")
    }

    @Test func choosingIsIgnoredWhileAModelLoads() async throws {
        let model = makeModel()
        model.prepare()
        model.choose(.cohereNano)
        #expect(model.choice == .parakeet && model.switching == nil)
        parakeet.finishLoading()
        try await wait { model.isReady }
    }
}

struct NanoRunawayTests {
    @Test func loopsAreCaught() {
        #expect(CohereNanoEngine.isRunaway("The population is 1,400,000,000,000,000.", cappedWindows: 0))
        #expect(CohereNanoEngine.isRunaway("over and over and over", cappedWindows: 1))
    }

    @Test func ordinaryNumbersAreNot() {
        for text in ["It costs $2,300,000,000.", "The budget is 12,500,000.", "", "Call 9845000000."] {
            #expect(!CohereNanoEngine.isRunaway(text, cappedWindows: 0))
        }
    }

    @Test func aScaleWrittenTwiceIsWrittenOnce() {
        #expect(CohereNanoEngine.withoutDoubledScale("It is 4,600,000,000 million years old.") == "It is 4,600,000,000 years old.")
        #expect(CohereNanoEngine.withoutDoubledScale("About 4,600,000,000, million years.") == "About 4,600,000,000 years.")
        for text in ["We had 1,400 million visits.", "It cost 12,000 thousand.", "1,400,000,000 users", "2,300,000 billion"] {
            #expect(CohereNanoEngine.withoutDoubledScale(text) == text)
        }
    }
}
