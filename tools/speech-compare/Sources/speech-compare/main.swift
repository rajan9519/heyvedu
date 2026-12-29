@preconcurrency import AVFoundation
import FluidAudio
import Foundation

// Compares speech models on the same clips, with and without dictionary boosting.
// See README.md. Everything stays on this Mac; the only network use is model downloads.

struct Sentence { let id: String; let isControl: Bool; let text: String }
struct Clip { let name: String; let sentence: Sentence; let samples: [Float] }
struct Output { let raw: String; let seconds: Double }

enum ModelChoice: String, CaseIterable { case v3, ultra, nano }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

// MARK: - Files

let toolDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// Separate from HeyVedu's own model folder, so nothing here can change the installed app.
let modelsRoot = URL.cachesDirectory.appending(path: "heyvedu-speech-compare/Models")

func loadSentences() -> [Sentence] {
    guard let text = try? String(contentsOf: toolDirectory.appending(path: "sentences.tsv"), encoding: .utf8)
    else { fail("sentences.tsv is missing") }
    return text.split(separator: "\n").map { line in
        let fields = line.components(separatedBy: "\t")
        guard fields.count == 3, ["term", "control"].contains(fields[1]) else { fail("bad line in sentences.tsv: \(line)") }
        return Sentence(id: fields[0], isControl: fields[1] == "control", text: fields[2])
    }
}

func loadEntries() -> [PersonalDictionary.Entry] {
    guard let text = try? String(contentsOf: toolDirectory.appending(path: "terms.txt"), encoding: .utf8)
    else { fail("terms.txt is missing") }
    return text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { line in
        let parts = line.components(separatedBy: "|")
        return PersonalDictionary.Entry(term: parts[0], alternatives: Array(parts.dropFirst()))
    }
}

/// Any audio file as the 16 kHz mono Float32 a dictation records.
func loadAudio(_ url: URL) throws -> [Float] {
    try AudioConverter().resampleAudioFile(url)
}

func loadClips(_ directory: URL, _ sentences: [Sentence]) -> [Clip] {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
        guard ["wav", "m4a", "caf", "aiff"].contains(file.pathExtension.lowercased()) else { return nil }
        let name = file.deletingPathExtension().lastPathComponent
        // "t01" or "t01-anything"
        guard let sentence = sentences.first(where: { name == $0.id || name.hasPrefix($0.id + "-") }) else {
            print("skipped \(file.lastPathComponent): no sentence with that id")
            return nil
        }
        do { return Clip(name: name, sentence: sentence, samples: try loadAudio(file)) } catch {
            print("skipped \(file.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }
}

// MARK: - Scoring

/// Lowercase words without punctuation; "Node.js" stays one word.
func words(_ text: String) -> [String] {
    var result = ""
    let characters = Array(text.lowercased().replacing("’", with: "'"))
    for (index, character) in characters.enumerated() {
        if character.isLetter || character.isNumber || character == "'" {
            result.append(character)
        } else if character == ".", index > 0, index + 1 < characters.count,
                  characters[index - 1].isLetter, characters[index + 1].isLetter {
            continue
        } else {
            result.append(" ")
        }
    }
    return result.split(separator: " ").map(String.init)
}

func wordErrors(_ reference: [String], _ hypothesis: [String]) -> Int {
    var row = Array(0...hypothesis.count)
    for i in 0..<reference.count {
        var diagonal = row[0]
        row[0] = i + 1
        for j in 0..<hypothesis.count {
            let substitution = diagonal + (reference[i] == hypothesis[j] ? 0 : 1)
            diagonal = row[j + 1]
            row[j + 1] = min(substitution, row[j] + 1, diagonal + 1)
        }
    }
    return row[hypothesis.count]
}

func occurrences(of term: [String], in text: [String]) -> Int {
    guard !term.isEmpty, text.count >= term.count else { return 0 }
    return (0...(text.count - term.count)).count { Array(text[$0..<($0 + term.count)]) == term }
}

struct Score {
    var errors: [Int] = [], referenceWords = 0
    var termsSaid = 0, termsRight = 0, termsInvented = 0
    var controlErrors: [Int] = []
    var seconds: [Double] = []

    var wer: Double { 100 * Double(errors.reduce(0, +)) / Double(max(1, referenceWords)) }
    var medianMilliseconds: Double { seconds.isEmpty ? 0 : 1000 * seconds.sorted()[seconds.count / 2] }
}

func score(_ sentences: [Sentence], _ outputs: [Output], _ entries: [PersonalDictionary.Entry]) -> Score {
    // Every configuration gets the app's own after-the-fact dictionary replacement.
    let matcher = DictionaryMatcher(entries: entries)
    let terms = entries.map { words($0.term) }
    var score = Score()
    for (sentence, output) in zip(sentences, outputs) {
        let text = matcher.apply(to: output.raw)
        let reference = words(sentence.text), hypothesis = words(text)
        let errors = wordErrors(reference, hypothesis)
        score.errors.append(errors)
        score.referenceWords += reference.count
        if sentence.isControl { score.controlErrors.append(errors) }
        for term in terms {
            let said = occurrences(of: term, in: reference), written = occurrences(of: term, in: hypothesis)
            score.termsSaid += said
            score.termsRight += min(said, written)
            score.termsInvented += max(0, written - said)
        }
        score.seconds.append(output.seconds)
    }
    return score
}

// MARK: - Models

func parakeet(_ choice: ModelChoice) async throws -> AsrManager {
    let version: AsrModelVersion = choice == .ultra ? .ultra : .v3
    let folder = AsrModels.defaultCacheDirectory(for: version).lastPathComponent
    let models = try await AsrModels.downloadAndLoad(to: modelsRoot.appending(path: folder), version: version)
    let manager = AsrManager(config: .default)
    try await manager.loadModels(models)
    return manager
}

func nano(wordTimestamps: Bool = false) async throws -> CoherePipeline.LoadedModels {
    let directory = modelsRoot.appending(path: Repo.cohereTranscribe2NanoCoreml.folderName)
    if !FileManager.default.fileExists(atPath: directory.appending(path: "vocab.json").path) {
        try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: modelsRoot)
    }
    return try await CoherePipeline.loadModels(
        encoderDir: directory, decoderDir: directory, vocabDir: directory,
        model: .transcribe2Nano, wordTimestamps: wordTimestamps)
}

func timed(_ clips: [Clip], _ transcribe: ([Float]) async throws -> String) async throws -> [Output] {
    // Two unscored passes, so loading isn't counted against the first clip.
    for clip in clips.prefix(2) { _ = try await transcribe(clip.samples) }
    var outputs: [Output] = []
    for clip in clips {
        let started = ContinuousClock.now
        let text = try await transcribe(clip.samples)
        let elapsed = (ContinuousClock.now - started).components
        outputs.append(Output(raw: text, seconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18))
    }
    return outputs
}

// MARK: - Commands

func compare(_ directory: URL, models: [ModelChoice], boosts: [Float]) async throws {
    let entries = loadEntries()
    let clips = loadClips(directory, loadSentences())
    guard !clips.isEmpty else { fail("no recordings in \(directory.path); run `record` first") }
    print("\(clips.count) clips, \(entries.count) dictionary terms\n")

    var results: [ModelResult] = []
    for model in models {
        let loadStarted = ContinuousClock.now
        let baseline = results.count
        if model == .nano {
            let loaded = try await nano(), pipeline = CoherePipeline()
            print("nano ready in \(ContinuousClock.now - loadStarted)")
            results.append(("nano", baseline, try await timed(clips) {
                try await pipeline.transcribeLong(audio: $0, models: loaded, language: .english).text
            }))
            continue
        }
        let manager = try await parakeet(model)
        print("\(model.rawValue) ready in \(ContinuousClock.now - loadStarted)")
        for boost in [0] + boosts {
            await manager.setCustomVocabulary(boost == 0 ? [] : entries.map {
                CustomVocabularyTerm(text: $0.term, weight: boost)
            })
            let name = boost == 0 ? model.rawValue : "\(model.rawValue) + dictionary \(boost)"
            results.append((name, baseline, try await timed(clips) { samples in
                var state = TdtDecoderState.make()
                return try await manager.transcribe(samples, decoderState: &state, language: .english).text
            }))
        }
    }

    printTable(clips.map(\.sentence), results, entries)
    let header = ["clip", "said"] + results.map(\.name)
    // Raw transcripts for the app's `--cleanup-selftest --transcripts`; the readable file has
    // dictionary replacements applied, as in the table.
    let raw = directory.appending(path: "raw.tsv"), readable = directory.appending(path: "results.tsv")
    let matcher = DictionaryMatcher(entries: entries)
    for (file, shown) in [(raw, { $0 }), (readable, { matcher.apply(to: $0) })] as [(URL, (String) -> String)] {
        let rows = clips.indices.map { index in
            [clips[index].name, clips[index].sentence.text] + results.map { shown($0.outputs[index].raw) }
        }
        try ([header] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n")
            .write(to: file, atomically: true, encoding: .utf8)
    }
    print("\nEvery transcript: \(readable.path)")
}

typealias ModelResult = (name: String, baseline: Int, outputs: [Output])

/// `baseline` is the index of the same model without the dictionary.
func printTable(_ sentences: [Sentence], _ results: [ModelResult], _ entries: [PersonalDictionary.Entry]) {
    let scored = results.map { score(sentences, $0.outputs, entries) }
    func pad(_ text: String, _ width: Int) -> String { text.padding(toLength: width, withPad: " ", startingAt: 0) }
    print("\n" + pad("", 24) + pad("word errors", 13) + pad("terms right", 14) + pad("invented", 10)
          + pad("harmed", 8) + pad("better/worse", 14) + "median ms")
    for (index, result) in results.enumerated() {
        let value = scored[index], base = scored[result.baseline], first = scored[0]
        let harmed = zip(value.controlErrors, base.controlErrors).count { $0 > $1 }
        let better = zip(value.errors, first.errors).count { $0 < $1 }
        let worse = zip(value.errors, first.errors).count { $0 > $1 }
        print(pad(result.name, 24) + pad(String(format: "%.1f%%", value.wer), 13)
              + pad("\(value.termsRight)/\(value.termsSaid)", 14) + pad("\(value.termsInvented)", 10)
              + pad(index == result.baseline ? "-" : "\(harmed)", 8)
              + pad(index == 0 ? "-" : "\(better)/\(worse)", 14)
              + (value.medianMilliseconds > 0 ? String(format: "%.0f", value.medianMilliseconds) : "-"))
    }
    print("""

        invented: dictionary terms written that weren't said
        harmed: ordinary sentences the dictionary made worse, against the same model without it
        better/worse: clips with fewer/more word errors than \(results[0].name)
        """)
}

/// Scores a saved table, such as the app's cleaned transcripts.
func scoreFile(_ file: URL) throws {
    let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { $0.components(separatedBy: "\t") }
    guard let header = rows.first, header.count > 2, rows.allSatisfy({ $0.count == header.count }) else { fail("not a results table") }
    let sentences = rows.dropFirst().map { Sentence(id: $0[0], isControl: $0[0].hasPrefix("c"), text: $0[1]) }
    var baseline = 0
    let results = header.indices.dropFirst(2).map { column -> ModelResult in
        if !header[column].contains(" + dictionary") { baseline = column - 2 }
        return (header[column], baseline, rows.dropFirst().map { Output(raw: $0[column], seconds: 0) })
    }
    printTable(sentences, results, loadEntries())
}

/// Prints what the current model and Nano write for any audio files, Nano also with the word
/// timings it can use to join long recordings.
func transcribe(_ files: [URL]) async throws {
    let manager = try await parakeet(.v3), pipeline = CoherePipeline()
    let plain = try await nano(), withTimings = try await nano(wordTimestamps: true)
    for file in files {
        let samples = try loadAudio(file)
        print("\n== \(file.lastPathComponent), \(samples.count / 16_000)s")
        var state = TdtDecoderState.make()
        print("v3: \(try await manager.transcribe(samples, decoderState: &state, language: .english).text)")
        for (name, models) in [("nano", plain), ("nano+timings", withTimings)] {
            let started = ContinuousClock.now
            let text = try await pipeline.transcribeLong(audio: samples, models: models, language: .english).text
            print("\(name): \(text)\n[\(ContinuousClock.now - started)]")
        }
    }
}

/// Shows each sentence and records it; sentences that already have a recording are skipped.
func record(_ directory: URL) async throws {
    guard await AVCaptureDevice.requestAccess(for: .audio) else {
        fail("Allow the microphone for this terminal in System Settings → Privacy & Security → Microphone.")
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
    ]
    let sentences = loadSentences()
    print("Speak the way you normally dictate. Press Return to start, and Return again to stop.")
    for (index, sentence) in sentences.enumerated() {
        let file = directory.appending(path: "\(sentence.id).wav")
        if FileManager.default.fileExists(atPath: file.path) { continue }
        while true {
            print("\n[\(index + 1)/\(sentences.count)] \(sentence.text)\nReturn to start (q to quit): ", terminator: "")
            guard let answer = readLine(), answer != "q" else { return }
            let partial = directory.appending(path: "\(sentence.id).partial")
            let recorder = try AVAudioRecorder(url: partial.appendingPathExtension("wav"), settings: settings)
            guard recorder.record() else { fail("couldn't start recording") }
            print("Recording… Return to stop: ", terminator: "")
            _ = readLine()
            recorder.stop()
            print("Return to keep, r to redo: ", terminator: "")
            let redo = readLine() == "r"
            if redo { recorder.deleteRecording(); continue }
            try FileManager.default.moveItem(at: partial.appendingPathExtension("wav"), to: file)
            break
        }
    }
    print("\nAll recorded. Now run: swift run -c release speech-compare run")
}

var arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name) else { return nil }
    guard index + 1 < arguments.count else { fail("\(name) needs a value") }
    defer { arguments.removeSubrange(index...(index + 1)) }
    return arguments[index + 1]
}

setvbuf(stdout, nil, _IONBF, 0)
ModelRegistry.baseURL = "https://huggingface.co"
let models = (option("--models") ?? "v3,ultra,nano").split(separator: ",").map { name -> ModelChoice in
    guard let model = ModelChoice(rawValue: String(name)) else { fail("unknown model \(name); use v3, ultra or nano") }
    return model
}
let boosts = (option("--boosts") ?? "3,4.5").split(separator: ",").map { text -> Float in
    // FluidAudio silently replaces weights above 6 with its default.
    guard let value = Float(text), value > 0, value <= 6 else { fail("boosts must be above 0 and at most 6") }
    return value
}
let command = arguments.first ?? "help"
let directory = arguments.count > 1 ? URL(filePath: arguments[1]) : toolDirectory.appending(path: "recordings")

switch command {
case "record": try await record(directory)
case "run": try await compare(directory, models: models, boosts: boosts)
case "transcribe": try await transcribe(arguments.dropFirst().map { URL(filePath: $0) })
case "score": try scoreFile(directory)
case "download":
    for model in models {
        if model == .nano { _ = try await nano() } else { _ = try await parakeet(model) }
        print("\(model.rawValue) downloaded")
    }
default:
    print("""
        usage: speech-compare record [folder]
               speech-compare run [folder] [--models v3,ultra,nano] [--boosts 3,4.5]
               speech-compare transcribe <audio files…>
               speech-compare score <table.tsv>
               speech-compare download [--models …]
        """)
}
