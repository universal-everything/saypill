import CryptoKit
import FluidAudio
import Foundation

public enum SpokenLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto, en, de, fr, es, it, pt, nl, pl, el, ar, ja, zh, vi, ko
    case bg, hr, cs, da, et, fi, hu, lv, lt, mt, ro, ru, sk, sl, sv, uk
    public var id: String { rawValue }
    public var label: String { self == .auto ? "Automatic" : Locale(identifier: "en").localizedString(forLanguageCode: rawValue) ?? rawValue }
}

/// The one thing a speech model has to do.
public protocol SpeechEngine: Sendable {
    func transcribe(_ samples: [Float], language: SpokenLanguage) async throws -> String
}

/// To add a model, add an entry to `all`. If FluidAudio already runs it, that is usually the only change.
public struct SpeechModel: Identifiable, Sendable {
    public let id: String, name: String, note: String
    /// Where the model comes from on Hugging Face, and the exact version of it.
    let repo: String, revision: String, subfolder: String
    /// Every file with its size and fingerprint, see ModelFiles.swift.
    let contents: [ModelFile]
    public let megabytes: Int
    /// Named in Settings, as the licences ask for.
    var credit = ""
    var languages: [SpokenLanguage] = [.en, .de]
    let load: @Sendable (URL) async throws -> SpeechEngine

    public static let all: [SpeechModel] = [
        SpeechModel(id: "nano", name: "Cohere Transcribe 2.0 Nano", note: "Best for most people. It leaves out “um” and “uh”, and understands 14 languages.",
                    repo: "FluidInference/cohere-transcribe-2.0-nano-coreml", revision: "e7abe35295a4d6e7cea3d8c81655f7223f10b31f", subfolder: "q8/", contents: ModelFile.nano,
                    megabytes: 454, credit: "By Cohere, Apache 2.0. Core ML version by FluidInference.",
                    languages: sorted([.en, .de, .fr, .es, .it, .pt, .nl, .pl, .el, .ar, .ja, .zh, .vi, .ko]), load: { try await NanoEngine(folder: $0) }),
        SpeechModel(id: "parakeet-ultra-coreml", name: "Parakeet Ultra", note: "This one is faster and understands 25 languages, but it’s a bigger download.",
                    repo: "FluidInference/parakeet-ultra-coreml", revision: "95eaa59a39d4394f047a4dc5cce480388a60d1b6", subfolder: "", contents: ModelFile.parakeetUltra,
                    megabytes: 632, credit: "By Moondream, based on NVIDIA Parakeet, CC BY 4.0. Core ML version by FluidInference.",
                    languages: sorted([.en, .de, .fr, .es, .it, .pt, .nl, .pl, .el, .bg, .hr, .cs, .da, .et, .fi, .hu, .lv, .lt, .mt, .ro, .ru, .sk, .sl, .sv, .uk]), load: { try await ParakeetEngine(folder: $0) }),
    ]
    private static func sorted(_ list: [SpokenLanguage]) -> [SpokenLanguage] { list.sorted { $0.label < $1.label } }
    public static func with(id: String) -> SpeechModel { all.first { $0.id == id } ?? all[0] }

    public static var root: URL { AppFolder.url.appendingPathComponent("Models", isDirectory: true) }
    public var folder: URL { Self.root.appendingPathComponent(id, isDirectory: true) }
    var files: Set<String> { Set(contents.map { String($0.path.prefix { $0 != "/" }) }) }
    public var isInstalled: Bool { files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) } }
}

public enum AppFolder {
    public static let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SayPill", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
}

struct NanoEngine: SpeechEngine {
    private let models: CoherePipeline.LoadedModels
    private let pipeline = CoherePipeline()
    init(folder: URL) async throws {
        models = try await CoherePipeline.loadModels(encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano, wordTimestamps: false)
    }
    func transcribe(_ samples: [Float], language: SpokenLanguage) async throws -> String {
        try await pipeline.transcribeLong(audio: samples, models: models, language: CohereAsrConfig.Language(rawValue: language.rawValue),
                                          transcriptMode: .clean, skipSilentWindows: true).text
    }
}

struct ParakeetEngine: SpeechEngine {
    private let manager: AsrManager
    private let layers: Int
    init(folder: URL) async throws {
        manager = AsrManager(config: .default, models: try AsrModels.loadLocal(from: folder, version: .ultra))
        layers = await manager.decoderLayerCount
    }
    func transcribe(_ samples: [Float], language: SpokenLanguage) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: layers)
        let padded = samples + [Float](repeating: 0, count: max(0, 20_000 - samples.count))  // very short clips are rejected otherwise
        let text = try await manager.transcribe(padded, decoderState: &state, language: Language(rawValue: language.rawValue)).text
        return language == .pt ? text : TextRules.removeFillers(text)  // "um" is a Portuguese word
    }
}

/// Holds at most one loaded model and drops it after a while without use.
public actor EngineHost {
    private var loaded: (id: String, engine: SpeechEngine)?
    private var loading: (id: String, task: Task<SpeechEngine, Error>)?
    private var busy = 0
    private var idleTimer: Task<Void, Never>?
    private var idleLimit: Duration?

    public init() {}
    public var isLoaded: Bool { loaded != nil }

    public func setIdleLimit(_ limit: Duration?) { idleLimit = limit; restartTimer() }

    @discardableResult
    public func prepare(_ model: SpeechModel) async throws -> SpeechEngine {
        defer { restartTimer() }
        if let loaded, loaded.id == model.id { return loaded.engine }
        if let loading, loading.id == model.id { return try await loading.task.value }
        loaded = nil
        ModelHub.offlineMode = true  // the library may otherwise download its own copy while loading
        let task = Task { try await model.load(model.folder) }
        loading = (model.id, task)
        do {
            let engine = try await task.value
            if loading?.id == model.id { loaded = (model.id, engine); loading = nil }
            return engine
        } catch {
            if loading?.id == model.id { loading = nil }
            throw error
        }
    }

    public func transcribe(_ samples: [Float], with model: SpeechModel, language: SpokenLanguage) async throws -> String {
        guard samples.count > 4_000, !Segmenter.isSilent(samples) else { return "" }
        busy += 1
        defer { busy -= 1; restartTimer() }
        return try await prepare(model).transcribe(samples, language: language)
    }

    public func unload() { if busy == 0 { loaded = nil } }

    private func restartTimer() {
        idleTimer?.cancel()
        guard let idleLimit else { return }
        idleTimer = Task {
            do { try await Task.sleep(for: idleLimit) } catch { return }
            unload()
        }
    }
}

/// One file of a speech model. The fingerprint (SHA-256) is part of SayPill, so a file that was changed anywhere on the way is refused.
struct ModelFile: Sendable { let path: String, size: Int64, sha256: String }

/// Downloads a model from Hugging Face, or from SayPill's own copy on GitHub if that doesn't work, and checks every file before using it.
/// Hugging Face comes first because it was about six times faster (December 2026).
public enum ModelDownloader {
    struct Failure: LocalizedError { let errorDescription: String? }
    typealias Source = @Sendable (SpeechModel, ModelFile) -> URL

    /// A release with only the models. Its files can't be changed later; a new model needs a new release.
    static let gitHub: Source = { model, file in
        URL(string: "https://github.com/universal-everything/saypill-mac/releases/download/models-1/\(assetName(model.id, file.path))")!
    }
    static let huggingFace: Source = { model, file in
        URL(string: "https://huggingface.co/\(model.repo)/resolve/\(model.revision)/\(model.subfolder)\(file.path)")!
    }
    /// Files in a release have no folders.
    static func assetName(_ id: String, _ path: String) -> String { "\(id)--" + path.replacingOccurrences(of: "/", with: "--") }

    static func download(_ model: SpeechModel, from sources: [Source] = [huggingFace, gitHub], progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default, temp = SpeechModel.root.appendingPathComponent(".\(model.id)-download", isDirectory: true)
        try? fm.removeItem(at: temp)
        defer { try? fm.removeItem(at: temp) }
        let total = Double(max(model.contents.reduce(0) { $0 + $1.size }, 1))
        var done: Int64 = 0, sources = sources
        for file in model.contents {
            let target = temp.appendingPathComponent(file.path), before = done
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            while true {
                do {
                    try await fetch(sources[0](model, file), to: target, file) { progress((Double(before) + $0 * Double(file.size)) / total) }
                    break
                } catch {
                    guard sources.count > 1, !Task.isCancelled else { throw error }
                    sources.removeFirst()  // the next one also gets the remaining files
                }
            }
            done += file.size
        }
        try? fm.removeItem(at: model.folder)
        try fm.moveItem(at: temp, to: model.folder)
    }

    private static func fetch(_ url: URL, to target: URL, _ file: ModelFile, report: @escaping @Sendable (Double) -> Void) async throws {
        let watcher = Watcher(report: report)
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: watcher)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure(errorDescription: "The server answered with code \(code).") }
        try verify(temporary, file)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    private static func verify(_ url: URL, _ file: ModelFile) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256(), size: Int64 = 0
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk); size += Int64(chunk.count) }
        let hex = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard size == file.size, hex == file.sha256 else { throw Failure(errorDescription: "A downloaded file is damaged.") }
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let report: @Sendable (Double) -> Void
        private var observation: NSKeyValueObservation?
        init(report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.progress.observe(\.fractionCompleted) { [report] p, _ in report(p.fractionCompleted) }
        }
    }
}
