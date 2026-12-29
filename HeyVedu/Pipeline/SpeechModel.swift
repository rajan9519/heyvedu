import Foundation
import Observation
import os

/// The speech model dictation uses: which one is chosen, and its download and load. Models
/// run on the Neural Engine and are warmed up, so the first dictation is fast.
///
/// Choosing another model while one is working keeps the working one in use until the new one
/// is ready (`switching`), so a slow or failed download never stops dictation.
@Observable
final class SpeechModel: Transcriber {
    /// Raw values are persisted; keep them stable.
    enum Choice: String, CaseIterable, Identifiable {
        case parakeet
        case cohereNano

        static let defaultChoice = Choice.parakeet

        var id: String { rawValue }

        var name: String {
            switch self {
            case .parakeet: return "Parakeet"
            case .cohereNano: return "Cohere Nano"
            }
        }

        var summary: String {
            switch self {
            case .parakeet: return "NVIDIA Parakeet TDT v3. The fastest, and the default."
            case .cohereNano: return "Cohere Transcribe 2 Nano. Better with names and technical terms in our first tests, and a fraction of a second slower."
            }
        }

        /// Approximate download, shown before it starts.
        var downloadSize: Int64 {
            switch self {
            case .parakeet: return 600_000_000
            case .cohereNano: return CohereNanoEngine.model.totalSize
            }
        }

        func makeEngine() -> any SpeechEngine {
            switch self {
            case .parakeet: return ParakeetEngine()
            case .cohereNano: return CohereNanoEngine()
            }
        }
    }

    enum State: Equatable {
        case idle
        case downloading
        case loading
        case ready
        case failed(String)
    }

    /// Another model on its way to replacing the one in use.
    struct Switch: Equatable {
        let choice: Choice
        var state: LocalModelState
    }

    /// The model in use, or the one to load when none is yet.
    private(set) var choice: Choice
    private(set) var state: State = .idle
    /// Fraction of the first-launch download completed, while `state == .downloading`.
    private(set) var downloadProgress: Double?

    /// The model isn't on disk yet: set when its download starts, cleared once it's ready.
    /// Stays set if the download fails, since trying again downloads it.
    private(set) var isDownloadPending = false

    /// Set while a newly chosen model gets ready, and after it failed to. `state` still
    /// describes the model in use.
    private(set) var switching: Switch?

    /// Called once the model is ready (after a download or a load from cache), with
    /// whether it was downloaded this session.
    @ObservationIgnored var onReady: ((_ downloaded: Bool) -> Void)?
    /// Called when a download dictation waits for starts, including a retry.
    @ObservationIgnored var onDownloadStarted: (() -> Void)?
    /// Called when a newly chosen model has taken over.
    @ObservationIgnored var onSwitched: (() -> Void)?

    @ObservationIgnored private var engine: any SpeechEngine
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var switchTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeEngine: (Choice) -> any SpeechEngine
    private let logger = Logger(subsystem: "com.heyvedu.app", category: "SpeechModel")

    private static let choiceKey = "speechModel"

    /// `makeEngine` is replaced in tests.
    init(defaults: UserDefaults = .standard, makeEngine: @escaping (Choice) -> any SpeechEngine = { $0.makeEngine() }) {
        self.defaults = defaults
        self.makeEngine = makeEngine
        let choice = defaults.string(forKey: Self.choiceKey).flatMap(Choice.init(rawValue:)) ?? .defaultChoice
        self.choice = choice
        engine = makeEngine(choice)
    }

    var isReady: Bool { state == .ready }
    var downloadSize: Int64 { choice.downloadSize }

    /// The model files are on disk, so `prepare()` loads them without downloading.
    var isDownloaded: Bool { engine.isDownloaded }

    /// Another model can be chosen now: nothing is downloading or loading.
    var canChoose: Bool { prepareTask == nil && switchTask == nil }

    func isDownloaded(_ choice: Choice) -> Bool {
        choice == self.choice ? isDownloaded : makeEngine(choice).isDownloaded
    }

    /// Downloads (if needed) and loads the model. Safe to call repeatedly; also used to retry.
    func prepare() {
        guard prepareTask == nil, state != .ready else { return }
        if isDownloaded {
            state = .loading
            downloadProgress = nil
        } else {
            state = .downloading
            downloadProgress = 0
            isDownloadPending = true
            onDownloadStarted?()
        }
        prepareTask = Task {
            defer { prepareTask = nil }
            let started = ContinuousClock.now
            do {
                try await engine.load { [weak self] progress in
                    Task { @MainActor in self?.prepareProgressed(progress) }
                }
                let downloaded = isDownloadPending
                state = .ready
                downloadProgress = nil
                isDownloadPending = false
                onReady?(downloaded)
                DebugTrace.write("model: \(choice.rawValue) ready in \(ContinuousClock.now - started)")
            } catch {
                logger.error("Speech model failed to load: \(error.localizedDescription, privacy: .public)")
                DebugTrace.write("model: \(choice.rawValue) failed: \(error.localizedDescription)")
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Progress updates can land out of order, so this never steps back.
    private func prepareProgressed(_ progress: SpeechLoadProgress) {
        guard state == .downloading else { return }
        switch progress {
        case .downloading(let fraction):
            if fraction > downloadProgress ?? 0 { downloadProgress = fraction }
        case .loading:
            state = .loading
            downloadProgress = nil
        }
    }

    /// Uses another model, downloading it first if needed. Also retries a failed switch.
    /// Ignored while a model is downloading or loading.
    func choose(_ new: Choice) {
        guard canChoose, new != choice else { return }
        guard state == .ready else {
            // Nothing works yet, so there is nothing to keep using meanwhile.
            switching = nil
            use(new, engine: makeEngine(new))
            state = .idle
            isDownloadPending = false
            prepare()
            return
        }
        let candidate = makeEngine(new)
        switching = Switch(choice: new, state: candidate.isDownloaded ? .loading : .downloading(0))
        switchTask = Task {
            defer { switchTask = nil }
            let started = ContinuousClock.now
            do {
                try await candidate.load { [weak self] progress in
                    Task { @MainActor in self?.switchProgressed(progress) }
                }
                use(new, engine: candidate)
                switching = nil
                DebugTrace.write("model: switched to \(new.rawValue) in \(ContinuousClock.now - started)")
                onSwitched?()
            } catch {
                logger.error("Switching speech model failed: \(error.localizedDescription, privacy: .public)")
                DebugTrace.write("model: switch to \(new.rawValue) failed: \(error.localizedDescription)")
                switching = Switch(choice: new, state: .failed(error.localizedDescription))
            }
        }
    }

    private func switchProgressed(_ progress: SpeechLoadProgress) {
        guard case .downloading(let shown) = switching?.state else { return }
        switch progress {
        case .downloading(let fraction):
            if fraction > shown { switching?.state = .downloading(fraction) }
        case .loading:
            switching?.state = .loading
        }
    }

    /// The previous engine is freed once any dictation still using it finishes.
    private func use(_ choice: Choice, engine: any SpeechEngine) {
        self.choice = choice
        self.engine = engine
        defaults.set(choice.rawValue, forKey: Self.choiceKey)
    }

    func transcribe(_ recording: Recording) async throws -> String {
        guard isReady else { throw TranscriberError.modelNotReady }
        let started = ContinuousClock.now
        let text = try await engine.transcribe(recording.samples)
        // Timing only — transcript content is never logged.
        DebugTrace.write("model: transcribed \(String(format: "%.2f", recording.duration))s audio in \(ContinuousClock.now - started)")
        return text
    }
}
