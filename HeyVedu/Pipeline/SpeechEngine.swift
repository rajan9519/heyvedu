import FluidAudio
import Foundation

/// What a speech model needs to do for `SpeechModel`: get itself ready, then transcribe.
nonisolated protocol SpeechEngine: AnyObject, Sendable {
    /// The files are on disk, so `load` won't download anything.
    nonisolated var isDownloaded: Bool { get }

    /// Downloads (if needed) and loads the model, warmed up for the first dictation.
    func load(progress: @escaping @Sendable (SpeechLoadProgress) -> Void) async throws

    func transcribe(_ samples: [Float]) async throws -> String
}

nonisolated enum SpeechLoadProgress: Sendable, Equatable {
    /// Fraction downloaded (0...1).
    case downloading(Double)
    /// On disk; Core ML is preparing it.
    case loading
}

/// Parakeet TDT 0.6b v3 via FluidAudio, which downloads it into
/// `Application Support/FluidAudio/Models`. Each dictation is independent, so every
/// transcription gets a fresh decoder state.
actor ParakeetEngine: SpeechEngine {
    private nonisolated static let version: AsrModelVersion = .v3
    /// FluidAudio reports the download as this share of the whole load; Core ML
    /// compilation is the rest.
    private nonisolated static let downloadShare = 0.5

    private var manager: AsrManager?

    nonisolated var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: Self.version), version: Self.version)
    }

    func load(progress: @escaping @Sendable (SpeechLoadProgress) -> Void) async throws {
        guard manager == nil else { return }
        // Pin the model source: FluidAudio otherwise honours REGISTRY_URL / MODEL_REGISTRY_URL
        // environment overrides, which could redirect the download.
        ModelRegistry.baseURL = "https://huggingface.co"

        let models = try await AsrModels.downloadAndLoad(version: Self.version) { update in
            if case .compiling = update.phase {
                progress(.loading)
            } else {
                progress(.downloading(min(1, update.fractionCompleted / Self.downloadShare)))
            }
        }
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)

        // Warm-up pass so the Neural Engine graph is ready before the first real dictation.
        var warmupState = TdtDecoderState.make()
        _ = try? await manager.transcribe(
            [Float](repeating: 0, count: Int(Recording.sampleRate)),
            decoderState: &warmupState
        )
        self.manager = manager
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager else { throw TranscriberError.modelNotReady }
        var decoderState = TdtDecoderState.make()
        // English-only: restrict decoding to Latin-script tokens.
        return try await manager.transcribe(samples, decoderState: &decoderState, language: .english).text
    }
}

/// Cohere Transcribe 2 Nano, run by FluidAudio's `CoherePipeline`. HeyVedu downloads it at the
/// revision pinned below and checks every file's hash (see `PinnedModel`). Its word-timing
/// files are left out: dictation doesn't use them, and long recordings joined up the same
/// without them (`tools/speech-compare transcribe`).
actor CohereNanoEngine: SpeechEngine {
    private var models: CoherePipeline.LoadedModels?
    private let pipeline = CoherePipeline()

    nonisolated var isDownloaded: Bool { Self.model.isDownloaded }

    func load(progress: @escaping @Sendable (SpeechLoadProgress) -> Void) async throws {
        guard models == nil else { return }
        let directory = try await Self.model.ensureDownloaded { progress(.downloading($0)) }
            .appending(path: "q8", directoryHint: .isDirectory)
        progress(.loading)
        let models = try await CoherePipeline.loadModels(
            encoderDir: directory, decoderDir: directory, vocabDir: directory,
            model: .transcribe2Nano, wordTimestamps: false)
        // Warm-up pass, as for Parakeet.
        _ = try? await pipeline.transcribe(
            audio: [Float](repeating: 0, count: Int(Recording.sampleRate)), models: models)
        self.models = models
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let models else { throw TranscriberError.modelNotReady }
        // Verbatim: Vedu Scribe removes fillers, and was trained on transcripts that have them.
        var result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: .english, transcriptMode: .verbatim)
        // Large spoken numbers can loop ("1,400,000,000,000,…") until the decoder is full, which
        // also loses everything said after them. Only then decode again with a repetition
        // penalty: 1.5 wrote every looping test clip right, while 1.4 kept zeros too many and 1.6
        // started to garble numbers. The second retry also blocks repeats outright.
        var retried = false
        for blockedRepeat in [0, 3] where Self.isRunaway(result.text, cappedWindows: result.cappedWindows) {
            DebugTrace.write("model: cohereNano looped, decoding again")
            result = try await pipeline.transcribeLong(
                audio: samples, models: models, language: .english, transcriptMode: .verbatim,
                repetitionPenalty: 1.5, noRepeatNgram: blockedRepeat)
            retried = true
        }
        return retried ? Self.withoutDoubledScale(result.text) : result.text
    }

    /// The penalty can write the scale twice, as digits and as a word: "4,600,000,000 million"
    /// for four billion six hundred million. A figure in the billions already has its scale.
    nonisolated static func withoutDoubledScale(_ text: String) -> String {
        text.replacing(/(\d{1,3}(?:,\d{3})*(?:,000){2}),? (?:million|billion|thousand)\b/) { match in
            match.1.filter { $0 == "," }.count >= 3 ? match.1 : match.0
        }
    }

    /// The decoder ran out of room, or wrote a number with three or more trailing groups of
    /// zeros. Nano writes real trillions in words, so such a number is nearly always a short loop.
    nonisolated static func isRunaway(_ text: String, cappedWindows: Int) -> Bool {
        cappedWindows > 0 || text.contains(/(?:,000){3}/)
    }

    nonisolated static let model = PinnedModel(
        displayName: "Cohere Nano",
        folder: "cohere-transcribe-2.0-nano",
        repository: "FluidInference/cohere-transcribe-2.0-nano-coreml",
        revision: "e7abe35295a4d6e7cea3d8c81655f7223f10b31f",
        files: [
            .init(name: "q8/cohere_cross_kv.mlmodelc/analytics/coremldata.bin", size: 243,
                  sha256: "d0a57fa09e967b8dc6cf4c7eee3f18573851e5fad59f88ec8d9342c87e544393"),
            .init(name: "q8/cohere_cross_kv.mlmodelc/coremldata.bin", size: 708,
                  sha256: "31d91870cebca71a254aaac74d610a9bfb5255a69e35314b0c4acaf1979fdf56"),
            .init(name: "q8/cohere_cross_kv.mlmodelc/metadata.json", size: 4245,
                  sha256: "1a6b24a3e0a9061e104950c7cb67f4aba648f8318973b8477b7ed9abc6392bff"),
            .init(name: "q8/cohere_cross_kv.mlmodelc/model.mil", size: 22127,
                  sha256: "3da561cffc85ae35d080fd3183a937de2d68f98b15a1b5904d47cc5bb928ed9f"),
            .init(name: "q8/cohere_cross_kv.mlmodelc/weights/weight.bin", size: 16781184,
                  sha256: "9bb78b81803bcbf2e4d194dfebf2e84a96359fc56d94404bab3a80b661d328d7"),
            .init(name: "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/analytics/coremldata.bin", size: 243,
                  sha256: "d2db31cba9f1bce69328b494634b0e600c0d3edd6839821d4a143357711fafd3"),
            .init(name: "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/coremldata.bin", size: 1351,
                  sha256: "a9135d4ea66cc3b0458b91426fd82e574e973ce25ffeb974c14db90043fe8725"),
            .init(name: "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/metadata.json", size: 11006,
                  sha256: "2b476dae224f26b5ce2b997e81d6426283435165667e347132ac453c19870395"),
            .init(name: "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/model.mil", size: 186523,
                  sha256: "96d840cbd1117078d602cf2b6015b641f9369322c4acd78f0f2d3f693aed0f86"),
            .init(name: "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/weights/weight.bin", size: 75859328,
                  sha256: "1151b9245a6a68e1fd2479805e6032943ba20e9903d53ec54442602010cf728b"),
            .init(name: "q8/cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", size: 243,
                  sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
            .init(name: "q8/cohere_encoder_v3.mlmodelc/coremldata.bin", size: 758,
                  sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
            .init(name: "q8/cohere_encoder_v3.mlmodelc/metadata.json", size: 3600,
                  sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
            .init(name: "q8/cohere_encoder_v3.mlmodelc/model.mil", size: 1276775,
                  sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
            .init(name: "q8/cohere_encoder_v3.mlmodelc/weights/weight.bin", size: 359977728,
                  sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
            .init(name: "q8/vocab.json", size: 322131,
                  sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
        ]
    )
}
