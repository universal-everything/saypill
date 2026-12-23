import Foundation
import Testing
@testable import SayPillKit

/// Needs the internet: NETWORK_TESTS=1 swift test
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NETWORK_TESTS"] != nil)) struct DownloadTests {
    private func model(_ files: [ModelFile]) -> SpeechModel {
        let nano = SpeechModel.with(id: "nano")
        return SpeechModel(id: "test-\(UUID())", name: "Test", note: "", repo: nano.repo, revision: nano.revision, subfolder: nano.subfolder, contents: files, megabytes: 17, load: { _ in throw CancellationError() })
    }
    private let missing = ModelFile(path: "does-not-exist.json", size: 1, sha256: "")
    @Test func downloadsAndChecks() async throws {
        let m = model(ModelFile.nano.filter { $0.path == "vocab.json" || $0.path.hasPrefix("cohere_cross_kv.mlmodelc/") })
        defer { try? FileManager.default.removeItem(at: m.folder) }
        #expect(!m.isInstalled)
        try await ModelDownloader.download(m) { _ in }
        #expect(m.isInstalled)
        for file in ["vocab.json", "cohere_cross_kv.mlmodelc/weights/weight.bin"] {
            #expect(FileManager.default.contentsEqual(atPath: m.folder.appendingPathComponent(file).path,
                                                      andPath: SpeechModel.with(id: "nano").folder.appendingPathComponent(file).path))
        }
    }
    @MainActor @Test func canTryAgainAfterAFailure() async throws {
        let c = DictationController(settings: Settings(store: UserDefaults(suiteName: "test-\(UUID())")!)), m = model([missing])
        for _ in 1...2 {
            c.download(m)
            #expect(c.downloads[m.id] == 0 && c.downloadProblem == nil)
            for _ in 0..<100 where c.downloads[m.id] != nil { try await Task.sleep(for: .milliseconds(100)) }
            #expect(c.downloads[m.id] == nil && c.downloadProblem != nil)
        }
    }
    /// Both models completely, from SayPill's own copy. About 1.1 GB, so only with FULL_DOWNLOAD=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FULL_DOWNLOAD"] != nil), arguments: ["nano", "parakeet-ultra-coreml"]) func gitHubHasEverything(id: String) async throws {
        let real = SpeechModel.with(id: id), m = SpeechModel(id: "test-\(UUID())", name: "Test", note: "", repo: "", revision: "", subfolder: "", contents: real.contents, megabytes: 0, load: { _ in throw CancellationError() })
        defer { try? FileManager.default.removeItem(at: m.folder) }
        try await ModelDownloader.download(m, from: [{ _, file in ModelDownloader.gitHub(real, file) }]) { _ in }
        #expect(m.isInstalled)
    }
    @Test func usesTheBackupWhenTheFirstSourceFails() async throws {
        let m = model(ModelFile.nano.filter { $0.path == "vocab.json" })
        defer { try? FileManager.default.removeItem(at: m.folder) }
        try await ModelDownloader.download(m, from: [{ _, _ in URL(string: "https://huggingface.co/none/none/resolve/main/none")! }, { _, file in ModelDownloader.gitHub(SpeechModel.with(id: "nano"), file) }]) { _ in }
        #expect(m.isInstalled)
    }
    /// The size is right, but the content isn't what SayPill expects.
    @Test func refusesChangedFiles() async {
        let real = ModelFile.nano.first { $0.path == "vocab.json" }!, m = model([ModelFile(path: real.path, size: real.size, sha256: String(repeating: "0", count: 64))])
        await #expect(throws: ModelDownloader.Failure.self) { try await ModelDownloader.download(m, from: [ModelDownloader.huggingFace]) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: m.folder.path))
    }
    @Test func missingFilesLeaveNothingBehind() async {
        let m = model([missing])
        await #expect(throws: (any Error).self) { try await ModelDownloader.download(m) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: m.folder.path))
    }
}
