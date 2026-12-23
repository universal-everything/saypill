import AppKit
import Darwin
import FluidAudio
import SwiftUI

/// Used by the saypill-dev command only.
public enum DevTools {
    /// App plus Neural Engine memory, in MB.
    static func memory() -> Int {
        var info = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }
        return Int((info.ri_phys_footprint + info.ri_neural_footprint) / 1_048_576)
    }

    /// Transcribes a folder of clips through the same code path as the app, then checks that memory is released.
    public static func clips(_ folder: URL, model id: String) async throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" }.sorted { $0.path < $1.path }
        let host = EngineHost(), model = SpeechModel.with(id: id), converter = AudioConverter()
        print("start: \(memory()) MB")
        var t = Date()
        try await host.prepare(model)
        print(String(format: "load: %.2f s, %d MB", Date().timeIntervalSince(t), memory()))
        var all: [Float] = []
        for file in files {
            let audio = try converter.resampleAudioFile(file)
            all += audio + [Float](repeating: 0, count: 8_000)
            t = Date()
            let text = try await host.transcribe(audio, with: model, language: .auto)
            print(String(format: "%4.0f ms  ", Date().timeIntervalSince(t) * 1000) + text)
        }
        while all.count < 75 * 16_000 { all += all }
        var pieces = 0, text = ""
        t = Date()
        while let cut = Segmenter.cutPoint(in: all) {
            text = TextRules.join(text, try await host.transcribe(Array(all.prefix(cut)), with: model, language: .auto)); all.removeFirst(cut); pieces += 1
        }
        text = TextRules.join(text, try await host.transcribe(all, with: model, language: .auto))
        print(String(format: "long dictation: %d pieces, %.2f s\n  %@", pieces + 1, Date().timeIntervalSince(t), text))
        print("in use: \(memory()) MB")
        await host.setIdleLimit(.seconds(1))
        try await Task.sleep(for: .seconds(3))
        print("after idle limit: loaded=\(await host.isLoaded), \(memory()) MB")
        t = Date()
        try await host.prepare(model)
        print(String(format: "reload: %.2f s, %d MB", Date().timeIntervalSince(t), memory()))
    }

    /// One very long dictation, cut into pieces like in the app, compared with the text that was read out (name.wav and name.txt).
    public static func long(_ file: URL, model id: String) async throws {
        func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let host = EngineHost(), model = SpeechModel.with(id: id)
        var audio = try AudioConverter().resampleAudioFile(file), text = "", times: [Double] = [], peak = 0
        let seconds = Double(audio.count) / 16_000
        try await host.prepare(model)
        while true {
            let cut = Segmenter.cutPoint(in: audio), t = Date()
            text = TextRules.join(text, try await host.transcribe(cut.map { Array(audio.prefix($0)) } ?? audio, with: model, language: .auto))
            times.append(Date().timeIntervalSince(t)); peak = max(peak, memory())
            guard let cut else { break }
            audio.removeFirst(cut)
        }
        let t = Date(), out = await TextLayout.format(text, for: .text), layout = Date().timeIntervalSince(t)
        let said = words(try String(contentsOf: file.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)), got = words(text)
        let difference = got.difference(from: said), paragraphs = out.components(separatedBy: "\n\n")
        print(String(format: "%@ %@: %.1f min, %d pieces, slowest %.2f s, last %.2f s, peak %d MB", id, file.lastPathComponent, seconds / 60, times.count, times.max()!, times.last!, peak))
        print("  words said \(said.count), written \(got.count), missing or wrong \(difference.removals.count), added \(difference.insertions.count)")
        print(String(format: "  layout %.2f s, %d paragraphs, longest %d characters, words unchanged %@", layout, paragraphs.count, paragraphs.map(\.count).max()!, words(out) == got ? "yes" : "NO"))
        print("  examples", difference.prefix(24).map { if case .insert(_, let w, _) = $0 { return "+" + w } else if case .remove(_, let w, _) = $0 { return "-" + w } else { return "" } }.joined(separator: " "))
    }

    /// Reads clips and shows what the user's words (one per line) change in them. With a text file instead of a folder, it takes each line as a dictation.
    @MainActor public static func words(_ source: URL, list: URL, model id: String) async throws {
        let entries = try String(contentsOf: list, encoding: .utf8).split(separator: "\n").map(String.init)
        func show(_ name: String, _ text: String) {
            let t = Date(), out = WordList.apply(entries, to: text, judge: WordList.spelling(for: text))
            print(String(format: "%@ (%.0f ms)\n   %@\n   %@", name, Date().timeIntervalSince(t) * 1000, text, out == text ? "unchanged" : out))
        }
        if source.pathExtension == "txt" { for line in try String(contentsOf: source, encoding: .utf8).split(separator: "\n") { show("text", String(line)) }; return }
        let host = EngineHost(), model = SpeechModel.with(id: id)
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "wav" }).sorted(by: { $0.path < $1.path }) {
            show(file.lastPathComponent, try await host.transcribe(try AudioConverter().resampleAudioFile(file), with: model, language: .auto))
        }
    }

    /// Shows which numbers become digits, in a text file with one dictation per line or in spoken clips.
    public static func numbers(_ source: URL, model id: String) async throws {
        func show(_ text: String) { let t = Date(), out = Numbers.apply(to: text, locale: .current); print(String(format: "text (%.0f ms)\n   %@\n   %@", Date().timeIntervalSince(t) * 1000, text, out == text ? "unchanged" : out)) }
        if source.pathExtension == "txt" { for line in try String(contentsOf: source, encoding: .utf8).split(separator: "\n") { show(String(line)) }; return }
        let host = EngineHost(), model = SpeechModel.with(id: id)
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "wav" }).sorted(by: { $0.path < $1.path }) {
            show(try await host.transcribe(try AudioConverter().resampleAudioFile(file), with: model, language: .auto))
        }
    }

    /// Stop and Allow, like the buttons in Settings. Only inside a signed app that contains SayPill Input.
    @MainActor public static func stopAndAllow() async {
        print("allowed: \(InputSource.isAdded)")
        InputSource.remove(); print("after Stop: \(InputSource.isAdded)")
        let problem = await InputSource.add(); print("after Allow: \(InputSource.isAdded), problem: \(problem ?? "none")")
        try? await Task.sleep(for: .seconds(1))
    }

    /// Lays out each line of a file as an email and as a long dictation, with the real language model.
    public static func layout(_ file: URL) async throws {
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init) {
            for place in [Place.email, .text] {
                let t = Date(), out = await TextLayout.format(line, for: place)
                print("=== \(place), \(Int(Date().timeIntervalSince(t) * 1000)) ms\(out == line ? ", unchanged" : "\n" + out)\n")
            }
        }
    }

    /// Types through SayPill Input into whatever has the cursor. Only works inside a signed app that contains SayPill Input.
    @MainActor public static func type(_ text: String, times: [Double], log: URL) async throws {
        var lines = ["available \(InputSource.isAvailable), added \(InputSource.isAdded), all apps \(Permissions.allApps)"]
        InputSource.start()
        let start = Date()
        for time in times {
            try await Task.sleep(for: .seconds(max(0, time - 0.6 - Date().timeIntervalSince(start))))
            InputSource.wake()
            try await Task.sleep(for: .milliseconds(600))
            let t = Date(), outcome = await InputSource.insert(text)
            lines.append("\(outcome.map { String(describing: $0) } ?? "no answer") after \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        }
        try lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
    }

    /// Lends text to the real clipboard without pasting: nothing on this Mac should ask for it. Gives the clipboard back.
    @MainActor public static func clipboard() async throws {
        let loan = ClipboardLoan("SayPill clipboard test", on: .general)
        try await Task.sleep(for: .seconds(1.5))
        print("read without a paste: \(loan.wasRead), still ours: \(loan.isCurrent)")
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pbpaste"); task.standardOutput = pipe
        try task.run()
        while task.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        let got = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        print("another app got the text: \(got == "SayPill clipboard test"), noticed: \(loan.wasRead)")
        loan.giveBack()
    }

    /// Prints each clip's waveform as text, one character per 0.1 s.
    public static func waveforms(_ folder: URL) throws {
        let marks = Array(" .:-=+*#%@"), converter = AudioConverter()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "wav" }).sorted(by: { $0.path < $1.path }) {
            let audio = try converter.resampleAudioFile(file)
            var scale = LevelScale()
            let line = stride(from: 0, to: audio.count - 1600, by: 1600).map { marks[min(9, Int(scale.level(Array(audio[$0..<($0 + 1600)])) * 10))] }
            print(file.lastPathComponent.padding(toLength: 20, withPad: " ", startingAt: 0), "|" + String(line) + "|")
        }
    }

    @MainActor public static func render(to folder: URL) throws {
        let name = "saypill-render", store = UserDefaults(suiteName: name)!, temp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: temp) }
        let settings = Settings(store: store, folder: temp), controller = DictationController(settings: settings)
        settings.history = [HistoryEntry(date: Date(), text: "Sounds good, let’s do it tomorrow morning.")]
        for v in [0.1, 0.3, 0.7, 0.9, 0.5, 0.2, 0.4, 0.8, 1, 0.6, 0.3, 0.5, 0.2, 0.1] as [Float] { controller.meter.push(v) }
        let phases: [(String, DictationController.Phase)] = [("idle", .idle), ("hold", .recording(handsFree: false)), ("handsfree", .recording(handsFree: true)),
            ("working", .working), ("preparing", .preparing), ("message", .message("Password entry is active, so nothing was typed")),
            ("paste", .pasteYourself("Couldn’t type here. Click a text field, then")), ("allow", .pasteYourself("SayPill needs access. For now, press"))]
        let sheet = VStack(spacing: 14) {
            ForEach(phases, id: \.0) { item in
                let c = { () -> DictationController in let c = DictationController(settings: settings); if case .pasteYourself = item.1 { c.show(item.1, seconds: 7) } else { c.phase = item.1 }; controller.meter.levels.forEach(c.meter.push); return c }()
                BarView(controller: c)
            }
        }.padding(24).background(LinearGradient(colors: [.white, .blue.opacity(0.5)], startPoint: .leading, endPoint: .trailing))
        try save(sheet, folder.appendingPathComponent("bar.png"))
        let idle = HStack(spacing: 0) {
            ForEach([Color.white, Color(white: 0.5), Color(white: 0.12), .black, .blue], id: \.self) { BarView(controller: DictationController(settings: settings)).padding(14).background($0) }
        }
        try save(idle, folder.appendingPathComponent("idle.png"))
        InputSource.isAvailable = true
        controller.micAllowed = true; controller.keysAllowed = false; controller.inputAdded = false; controller.fullAccess = false
        let updates = Updates(info: ["SUFeedURL": "", "SUPublicEDKey": ""], start: false)
        for page in SettingsView.Page.allCases { try save(SettingsView(controller: controller, updates: updates, page: page), folder.appendingPathComponent("settings-\(page.rawValue).png")) }
        for step in SetupModel.Step.allCases {
            let setup = SetupModel(controller: controller, from: step)
            if step == .microphone { setup.heard = true; for v in [0.1, 0.4, 0.8, 0.5, 0.2, 0.6, 0.9, 0.4, 0.2] as [Float] { setup.meter.push(v) } }
            if step == .practice { controller.practiced = [.hold] }
            try save(SetupView(setup: setup), folder.appendingPathComponent("setup-\(step.rawValue + 1).png"))
        }
        controller.askedForKeys = true; controller.downloadProblem = "The Internet connection appears to be offline."
        for step in [SetupModel.Step.permissions, .model, .practice] { try save(SetupView(setup: SetupModel(controller: controller, from: step)), folder.appendingPathComponent("setup-\(step.rawValue + 1)-problem.png")) }
        try save(icon, folder.appendingPathComponent("icon.png"))
    }

    @MainActor private static func save(_ view: some View, _ url: URL) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.backgroundColor = .clear; window.isOpaque = false
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }

    @MainActor private static var icon: some View {
        let heights: [CGFloat] = [70, 150, 250, 180, 310, 210, 120, 60]
        return ZStack {
            RoundedRectangle(cornerRadius: 92, style: .continuous).fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                .frame(width: 412, height: 412)
            HStack(spacing: 16) { ForEach(heights.indices, id: \.self) { i in Capsule().fill(.white).frame(width: 22, height: heights[i] * 0.8) } }
        }.frame(width: 512, height: 512)
    }
}
