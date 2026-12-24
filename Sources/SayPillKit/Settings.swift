import Foundation
import ServiceManagement

public struct HistoryEntry: Codable, Identifiable, Sendable { public var id = UUID(); public var date: Date; public var text: String }

@MainActor
public final class Settings: ObservableObject {
    private let store: UserDefaults
    private let historyFile: URL

    @Published public var trigger: TriggerKey { didSet { store.set(trigger.rawValue, forKey: "trigger") } }
    @Published public var language: SpokenLanguage { didSet { store.set(language.rawValue, forKey: "language") } }
    @Published public var modelID: String {
        didSet {
            store.set(modelID, forKey: "model")
            if !model.languages.contains(language) { language = .auto }
        }
    }
    @Published public var showBar: Bool { didSet { store.set(showBar, forKey: "showBar") } }
    /// Paragraphs, greeting and sign-off on their own lines.
    @Published public var formatting: Bool { didSet { store.set(formatting, forKey: "formatting") } }
    @Published public var sounds: Bool { didSet { store.set(sounds, forKey: "sounds") } }
    /// Minutes without dictation before the model leaves memory. 0 keeps it loaded.
    @Published public var idleMinutes: Int { didSet { store.set(idleMinutes, forKey: "idleMinutes") } }
    @Published public var corrections: [Correction] { didSet { store.set(try? JSONEncoder().encode(corrections), forKey: "corrections") } }
    /// Names and other words, spelled the way the user wants them. See WordList.
    @Published public var dictionary: [String] { didSet { store.set(dictionary, forKey: "dictionary") } }
    @Published public var keepHistory: Bool { didSet { store.set(keepHistory, forKey: "keepHistory"); if !keepHistory { history = [] } } }
    @Published public var history: [HistoryEntry] { didSet { saveHistory() } }

    /// How far the first-start setup got.
    public enum SetupState: String { case new, started, done }
    @Published public var setup: SetupState { didSet { store.set(setup.rawValue, forKey: "setup") } }

    /// The user chose access to all apps for apps like Spark. Without this, it is left over from an older version.
    @Published var extendedAccess: Bool { didSet { store.set(extendedAccess, forKey: "extendedAccess") } }
    /// SayPill starts again from its settings, so they open again too.
    var openSettingsOnce: Bool { get { store.bool(forKey: "openSettingsOnce") } set { store.set(newValue, forKey: "openSettingsOnce") } }
    /// The settings opened once by themselves to show that the old access can go. It stays available there.
    var sawOldAccess: Bool { get { store.bool(forKey: "keptOldAccess") } set { store.set(newValue, forKey: "keptOldAccess") } }

    public init(store: UserDefaults = .standard, folder: URL = AppFolder.url, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.store = store
        historyFile = folder.appendingPathComponent("history.json")
        store.register(defaults: ["showBar": true, "sounds": false, "idleMinutes": memory <= 8 << 30 ? 1 : 5, "keepHistory": true, "formatting": true])
        let saved = store.string(forKey: "setup") ?? ""
        setup = saved == "switching" ? .done : SetupState(rawValue: saved) ?? .new  // 0.2 had a separate window for that
        extendedAccess = store.bool(forKey: "extendedAccess")
        trigger = TriggerKey(rawValue: store.string(forKey: "trigger") ?? "") ?? .fn
        language = SpokenLanguage(rawValue: store.string(forKey: "language") ?? "") ?? .auto
        modelID = SpeechModel.with(id: store.string(forKey: "model") ?? "").id
        showBar = store.bool(forKey: "showBar")
        formatting = store.bool(forKey: "formatting")
        sounds = store.bool(forKey: "sounds")
        idleMinutes = store.integer(forKey: "idleMinutes")
        corrections = store.data(forKey: "corrections").flatMap { try? JSONDecoder().decode([Correction].self, from: $0) }
            ?? []
        dictionary = store.stringArray(forKey: "dictionary") ?? []
        keepHistory = store.bool(forKey: "keepHistory")
        history = (try? Data(contentsOf: historyFile)).flatMap { try? JSONDecoder().decode([HistoryEntry].self, from: $0) } ?? []
    }

    public var model: SpeechModel { SpeechModel.with(id: modelID) }
    var idleLimit: Duration? { idleMinutes == 0 ? nil : .seconds(idleMinutes * 60) }

    func remember(_ text: String) {
        guard keepHistory else { return }
        history = Array(([HistoryEntry(date: Date(), text: text)] + history).prefix(200))
    }

    private func saveHistory() {
        if history.isEmpty { try? FileManager.default.removeItem(at: historyFile); return }
        try? JSONEncoder().encode(history).write(to: historyFile, options: [.atomic, .completeFileProtection])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyFile.path)
        var file = historyFile, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    /// Asking macOS takes about 20 ms, too long for every redraw of a window. It asks again when SayPill comes to the front.
    private var knownLogin: Bool?
    func checkLogin() { objectWillChange.send(); knownLogin = nil }
    var openAtLogin: Bool {
        get {
            if let knownLogin { return knownLogin }
            let now = SMAppService.mainApp.status == .enabled
            knownLogin = now
            return now
        }
        set {
            checkLogin()
            store.set(false, forKey: "loginPending")  // the user has decided
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }

    /// A new installation opens at login by itself, once: whoever turns it off keeps it off, and an update changes nothing.
    /// It waits until SayPill is in an Applications folder. macOS would otherwise remember the disk image or the downloads folder.
    func openAtLoginOnce(isNew: Bool, app: URL = Bundle.main.bundleURL, register: () -> Bool = Settings.registerAtLogin) {
        if isNew, store.object(forKey: "loginPending") == nil { store.set(true, forKey: "loginPending") }
        guard store.bool(forKey: "loginPending"), Self.isInstalled(app) else { return }
        checkLogin()
        if register() { store.set(false, forKey: "loginPending") }  // otherwise again at the next start
    }
    static func isInstalled(_ app: URL) -> Bool {
        let folder = app.resolvingSymlinksInPath().deletingLastPathComponent().path
        return [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
            .contains { folder == $0.path || folder.hasPrefix($0.path + "/") }
    }
    /// If the user switched SayPill off in System Settings, macOS keeps it off. That counts as done.
    private nonisolated static func registerAtLogin() -> Bool {
        try? SMAppService.mainApp.register()
        return [.enabled, .requiresApproval].contains(SMAppService.mainApp.status)
    }
}
