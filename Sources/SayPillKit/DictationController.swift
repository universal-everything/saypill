import AppKit
import AVFoundation
import Combine
import os

/// Waveform data, kept apart so 20 updates a second only redraw the bar.
@MainActor
public final class LevelMeter: ObservableObject {
    @Published public var levels = [Float](repeating: 0, count: 14)
    func push(_ v: Float) { levels.removeFirst(); levels.append(v) }
    func clear() { levels = levels.map { _ in 0 } }
    public init() {}
}

@MainActor
public final class DictationController: ObservableObject {
    public enum Phase: Equatable { case idle, recording(handsFree: Bool), working, preparing, message(String), pasteYourself(String) }

    @Published public internal(set) var phase = Phase.idle
    @Published var downloads: [String: Double] = [:]
    @Published var downloadProblem: String?
    /// Allow was clicked for the dictation key since SayPill started.
    @Published var askedForKeys = false
    enum Style: Hashable { case hold, handsFree }
    /// Ways of dictating that have worked since the app started. Setup ticks them off.
    @Published var practiced: Set<Style> = []
    @Published var micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @Published var keysAllowed = Permissions.keys
    @Published var inputAdded = InputSource.isAdded
    /// Access to all apps: from a version before 0.2, or in a build without a certificate.
    @Published var fullAccess = Permissions.allApps
    var appsAllowed: Bool { inputAdded || fullAccess }
    var allAllowed: Bool { micAllowed && appsAllowed && (keysAllowed || fullAccess) }
    /// Still allowed from an older version, but no longer needed.
    var hasOldAccess: Bool { InputSource.isAvailable && fullAccess && !settings.extendedAccess }
    /// macOS didn't let SayPill give up its old access, so it has to be done by hand.
    @Published var removeByHand = false
    @Published var inputProblem: String?
    /// The Allow button was clicked a while ago and nothing was allowed. Perhaps macOS didn't ask.
    @Published var askedInVain = false
    @Published var fnUse = FnKey.use
    /// Fn also does something in macOS, and SayPill can't prevent that.
    var fnClashes: Bool { settings.trigger == .fn && !fullAccess && fnUse != .nothing }
    private var askedForApps = false
    public let meter = LevelMeter()
    public let settings: Settings
    let host = EngineHost()

    /// One dictation, from key press to pasted text.
    private final class Session {
        let recorder = AudioRecorder(), model: SpeechModel, language: SpokenLanguage
        var text = Task<String, Error> { "" }
        var style = Style.hold
        init(model: SpeechModel, language: SpokenLanguage) { self.model = model; self.language = language }
    }
    private var session: Session?
    private var hotkey: HotkeyMonitor?
    /// Never logs what was said.
    private let log = Logger(subsystem: "io.universaleverything.saypill", category: "dictation")
    private var ticker: Timer?
    private var permissionTimer: Timer?
    private var bag = Set<AnyCancellable>()

    public init(settings: Settings) { self.settings = settings }

    /// Connects to the keyboard and warms up the model. Not used by previews and tests.
    func activate() {
        let monitor = HotkeyMonitor(trigger: settings.trigger)
        monitor.onAction = { [weak self] in self?.handle($0) }
        hotkey = monitor
        settings.$trigger.dropFirst().sink { [weak self] in self?.cancel(); self?.hotkey?.setTrigger($0) }.store(in: &bag)
        settings.$idleMinutes.sink { [host] m in Task { await host.setIdleLimit(m == 0 ? nil : .seconds(m * 60)) } }.store(in: &bag)
        settings.$modelID.removeDuplicates().sink { [weak self] id in self?.warmUp(SpeechModel.with(id: id)) }.store(in: &bag)
        refreshPermissions()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.allAllowed || self.watching || self.hotkey?.isRunning == false { self.refreshPermissions() } }
        }
    }

    /// The settings window is open, so keep its permission list current.
    var watching = false

    func refreshPermissions() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, added = InputSource.isAdded, keys = Permissions.keys, full = Permissions.allApps
        if let hotkey, keys || full, !hotkey.isRunning || full != fullAccess { log.info("key listener started: \(hotkey.start(full: full)), full: \(full)") }
        if let hotkey, !keys, !full, hotkey.isRunning { hotkey.stop(); log.info("key listener stopped") }
        if full != fullAccess { fullAccess = full; if !full { removeByHand = false } }
        let use = FnKey.use
        if use != fnUse { fnUse = use }
        if mic != micAllowed { micAllowed = mic }
        if keys != keysAllowed { keysAllowed = keys; log.info("may listen: \(keys)") }
        if added != inputAdded { inputAdded = added; log.info("can type: \(added)") }
    }

    private func warmUp(_ model: SpeechModel) {
        guard model.isInstalled else { return }
        Task {
            // The very first load of a model compiles it for the Neural Engine, which can take 15-40 s.
            let notice = Task { try await Task.sleep(for: .seconds(1)); if phase == .idle { phase = .preparing } }
            do { try await host.prepare(model) } catch { show("Could not load \(model.name)") }
            notice.cancel()
            if phase == .preparing { phase = .idle }
        }
    }

    func barClicked() { hotkey?.click() }
    func cancelClicked() { hotkey?.reset(); cancel() }

    private func handle(_ action: HotkeyMachine.Action) {
        log.info("key action: \(String(describing: action), privacy: .public)")
        switch action {
        case .begin: begin()
        case .lock: if let session { session.style = .handsFree; phase = .recording(handsFree: true) }
        case .finish: finish()
        case .cancel: cancel()
        }
    }

    private func begin() {
        guard session == nil else { return }
        guard micAllowed else {
            hotkey?.reset()
            show("Allow the microphone in Settings")
            return
        }
        let model = settings.model
        guard model.isInstalled else { hotkey?.reset(); show(missingModelNote); return }
        InputSource.wake()
        let new = Session(model: model, language: settings.language)
        session = new
        meter.clear()
        phase = .recording(handsFree: false)
        if settings.sounds { NSSound(named: "Tink")?.play() }
        new.recorder.onLevel = { [weak self, weak new] v in
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.session === new { self.meter.push(v) } } }
        }
        new.recorder.onInterrupted = { [weak self, weak new] in
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let new, self.session === new { self.hotkey?.reset(); self.finish() } } }
        }
        Task { [host] in _ = try? await host.prepare(model) }  // loads while you are still talking
        Task {
            do { try await new.recorder.start() } catch {
                guard session === new else { return }
                hotkey?.reset(); cancel(); show(error.localizedDescription)
            }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let session = self.session else { return }
                self.hotkey?.checkPasswordEntry()
                if let piece = session.recorder.take(Segmenter.cutPoint) { self.enqueue(piece, in: session) }
            }
        }
    }

    /// Pieces are transcribed in order, each one after the previous.
    private func enqueue(_ audio: [Float], in session: Session) {
        let previous = session.text
        session.text = Task { [host, model = session.model, language = session.language] in
            let before = try await previous.value
            try Task.checkCancellation()
            return TextRules.join(before, try await host.transcribe(audio, with: model, language: language))
        }
    }

    private func finish() {
        guard let done = session else { return }
        endSession()
        phase = .working
        if settings.sounds { NSSound(named: "Pop")?.play() }
        Task {
            try? await Task.sleep(for: .milliseconds(150))  // people let go of the key on the last syllable
            await done.recorder.stop()
            if let rest = done.recorder.take({ $0.count }) { enqueue(rest, in: done) }
            do {
                let raw = try await done.text.value
                let fixed = TextRules.apply(settings.corrections, to: Numbers.apply(to: raw, keep: settings.dictionary + settings.corrections.map(\.heard), locale: .current))
                let text = await laidOut(settings.dictionary.isEmpty ? fixed : WordList.apply(settings.dictionary, to: fixed, judge: WordList.spelling(for: fixed)))
                if phase == .working { phase = .idle }
                if !text.isEmpty { practiced.insert(done.style) }
                await deliver(text)
            } catch {
                log.error("transcription failed: \(error.localizedDescription)"); show("That didn’t work. Please try again")
            }
        }
    }

    private func laidOut(_ text: String) async -> String {
        guard settings.formatting, !text.isEmpty else { return text }
        let place = Inserter.place(), started = Date()
        let formatted = await TextLayout.format(text, for: place)
        log.info("layout: \(String(describing: place), privacy: .public), \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        return Inserter.place() == place ? formatted : text  // moved elsewhere meanwhile, maybe to a terminal
    }

    private func deliver(_ text: String) async {
        guard !text.isEmpty else { if phase == .idle { show("Didn’t hear anything", seconds: 1.5) }; return }
        settings.remember(text)
        let outcome = await Inserter.insert(text)
        log.info("insert: \(String(describing: outcome), privacy: .public)")
        switch outcome {
        case .inserted: break
        case .passwordField: show("SayPill doesn’t type into password fields")
        case .notAllowed:
            copyToClipboard(text, onlyThisMac: true)
            show(.pasteYourself("SayPill can’t type yet. For now, press"), seconds: Self.pasteNoteSeconds)
            if !InputSource.isAvailable, !askedForApps { askForApps() }  // once per launch, not after every dictation
        case .nowhereToPaste:
            copyToClipboard(text, onlyThisMac: true)
            show(.pasteYourself("Couldn’t type here. Click a text field, then"), seconds: Self.pasteNoteSeconds)
        case .replaced:
            show("Not pasted. You can find it in History")
        }
    }

    private func cancel() {
        guard let old = session else { return }
        endSession()
        phase = .idle
        old.text.cancel()
        Task { await old.recorder.stop() }
    }

    private func endSession() { session = nil; ticker?.invalidate(); ticker = nil }

    func show(_ message: String, seconds: Double = 4) { show(.message(message), seconds: seconds) }

    func show(_ notice: Phase, seconds: Double) {
        guard session == nil else { return }  // never cover a running recording
        noticeEnds = Date().addingTimeInterval(seconds)
        phase = notice
        noticeCount += 1
        let mine = noticeCount
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if phase == notice, noticeCount == mine { phase = .idle }
        }
    }
    private var noticeCount = 0
    /// When the current note disappears by itself.
    private(set) var noticeEnds = Date.distantPast
    static let pasteNoteSeconds = 10.0
    func dismissNotice() { phase = .idle }

    /// During the setup, its window has the button for this.
    var missingModelNote: String {
        if downloads[settings.model.id] != nil { return "The speech model is still downloading" }
        return settings.setup == .done ? "Download \(settings.model.name) in Settings" : "The speech model is missing"
    }

    func download(_ model: SpeechModel) {
        guard downloads[model.id] == nil else { return }
        downloads[model.id] = 0
        downloadProblem = nil
        Task {
            do {
                try await ModelDownloader.download(model) { value in Task { @MainActor in if self.downloads[model.id] != nil { self.downloads[model.id] = value } } }
                downloads[model.id] = nil
                if settings.modelID == model.id { warmUp(model) }
            } catch {
                downloads[model.id] = nil
                downloadProblem = error.localizedDescription
                show(error.localizedDescription)
            }
        }
    }

    func askForMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task { _ = await AVCaptureDevice.requestAccess(for: .audio); refreshPermissions() }
        } else { openSystemSettings("com.apple.preference.security?Privacy_Microphone") }
    }
    /// Adds SayPill Input. Builds that can't use it need access to all apps.
    func askToType() {
        guard InputSource.isAvailable else { askForAppsOrOpenSettings(); return }
        Task {
            inputProblem = await InputSource.add()
            for _ in 0..<8 where !InputSource.isAdded { try? await Task.sleep(for: .milliseconds(250)) }
            refreshPermissions()
            try? await Task.sleep(for: .seconds(15))
            if !InputSource.isAdded, inputProblem == nil { askedInVain = true }
        }
    }
    func stopTyping() { InputSource.remove(); refreshPermissions() }
    func askForKeys() { askedForKeys = true; Permissions.askForKeys(); refreshPermissions() }
    func giveUpOldAccess() {
        Task {
            let removed = await Permissions.giveUp("Accessibility", "PostEvent")
            for _ in 0..<6 where Permissions.allApps { try? await Task.sleep(for: .milliseconds(250)) }
            refreshPermissions()
            log.info("old access gone: \(!self.fullAccess)")
            settings.extendedAccess = false
            guard fullAccess else { return }
            if removed { restart() } else { removeByHand = true; openSystemSettings("com.apple.preference.security?Privacy_Accessibility") }
        }
    }
    private func restart() { settings.openSettingsOnce = true; startAgain() }
    /// For apps that take no text from SayPill Input: SayPill presses ⌘V there.
    func askForExtendedAccess() { settings.extendedAccess = true; askForAppsOrOpenSettings() }
    func stopMicrophone() { giveUp("Microphone", page: "Privacy_Microphone") { self.micAllowed } }
    func stopKeys() { giveUp("ListenEvent", page: "Privacy_ListenEvent") { self.keysAllowed } }
    /// macOS removes it at once, but tells a running SayPill only at its next start, and until then the key keeps working. So SayPill starts again, and its settings open because something is missing.
    /// If macOS doesn't let SayPill remove it, its own page opens, where the user can.
    private func giveUp(_ service: String, page: String, stillAllowed: @escaping () -> Bool) {
        Task {
            let removed = await Permissions.giveUp(service)
            for _ in 0..<6 { refreshPermissions(); if !stillAllowed() { break }; try? await Task.sleep(for: .milliseconds(250)) }
            log.info("\(service, privacy: .public) removed: \(removed), noticed: \(!stillAllowed())")
            guard stillAllowed() else { return }
            if removed { restart() } else { openSystemSettings("com.apple.preference.security?\(page)") }
        }
    }
    func askForApps() { askedForApps = true; Permissions.askForAllApps() }

    /// For the Allow button. After a recent no, macOS ignores the question without a word, so open System Settings instead.
    func askForAppsOrOpenSettings() {
        askForApps()
        Task {
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(250))
                if Permissions.allApps || Permissions.questionIsOpen { return }
            }
            log.info("macOS did not ask, opening System Settings")
            openSystemSettings("com.apple.preference.security?Privacy_Accessibility")
        }
    }
}
