import AppKit
import Testing
@testable import SayPillKit

/// Drives the real floating panel and looks at the pixels it shows.
@Suite(.serialized) @MainActor struct BarTests {
    private func whitePixels(_ bar: BarPanel) async throws -> Int {
        try await Task.sleep(for: .milliseconds(350))
        let view = bar.panel.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        var count = 0
        for x in 0..<image.pixelsWide { for y in 0..<image.pixelsHigh {
            if let c = image.colorAt(x: x, y: y), c.alphaComponent > 0.9, c.brightnessComponent > 0.9 { count += 1 }
        } }
        return count
    }
    @Test func waveformAppearsAndMovesWithTheVoice() async throws {
        let name = "saypill-bar-test", store = UserDefaults(suiteName: name)!, folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let controller = DictationController(settings: Settings(store: store, folder: folder))
        let bar = BarPanel(controller: controller, openSettings: {})
        defer { bar.panel.orderOut(nil) }
        _ = try await whitePixels(bar)
        controller.phase = .recording(handsFree: false)
        let quiet = try await whitePixels(bar)
        #expect(quiet > 50, "the waveform should show as soon as recording starts")
        for _ in 0..<14 { controller.meter.push(0.8) }
        let loud = try await whitePixels(bar)
        #expect(loud > quiet * 3, "quiet \(quiet), loud \(loud)")
        controller.phase = .idle
        #expect(try await whitePixels(bar) < 50, "back to the small pill")
    }
    /// Width of the dark pill and how far its middle is from the middle of the window, in points.
    private func pill(_ bar: BarPanel) -> (width: Double, offset: Double, window: Double) {
        let view = bar.panel.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        let scale = Double(image.pixelsWide) / view.bounds.width, y = image.pixelsHigh - Int(17 * scale)
        let dark = (0..<image.pixelsWide).filter { (image.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.12 }
        guard let first = dark.first, let last = dark.last else { return (0, 0, view.bounds.width) }
        return (Double(last - first + 1) / scale, (Double(first + last + 1) / 2 / scale) - view.bounds.width / 2, view.bounds.width)
    }
    @Test(arguments: [false, true]) func growsAndShrinksInPlace(reduceMotion: Bool) async throws {
        let name = "saypill-grow-test", store = UserDefaults(suiteName: name)!, folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let controller = DictationController(settings: Settings(store: store, folder: folder))
        let bar = BarPanel(controller: controller, openSettings: {})
        defer { bar.panel.orderOut(nil) }
        bar.reduceMotion = { reduceMotion }
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(pill(bar).width - 42) < 3 && pill(bar).window == 72)
        for (phase, target) in [(DictationController.Phase.recording(handsFree: false), 124.0), (.recording(handsFree: true), 184), (.idle, 42)] {
            let start = pill(bar).width
            controller.phase = phase
            var widths: [Double] = []
            for _ in 0..<45 {
                try await Task.sleep(for: .milliseconds(8))
                let now = pill(bar)
                widths.append(now.width)
                #expect(abs(now.offset) < 1.5, "stays centred, was off by \(now.offset)")
            }
            let between = Set(widths.filter { $0 > min(start, target) + 4 && $0 < max(start, target) - 4 })
            #expect(reduceMotion ? between.isEmpty : between.count >= 3, "\(start) to \(target): \(widths)")
            #expect(abs(widths.last! - target) < 3, "ends at \(widths.last!)")
        }
        #expect(pill(bar).window == 72, "the idle window covers no more than the small pill")
    }
    @Test func hidesWhenNotInUseButStillShowsDictation() async throws {
        let name = "saypill-hide-test", store = UserDefaults(suiteName: name)!, folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let settings = Settings(store: store, folder: folder), controller = DictationController(settings: settings)
        let bar = BarPanel(controller: controller, openSettings: {})
        defer { bar.panel.orderOut(nil) }
        func visible() async throws -> Bool { try await Task.sleep(for: .milliseconds(400)); return bar.panel.isVisible }
        #expect(try await visible())
        settings.showBar = false; #expect(try await !visible())
        controller.phase = .recording(handsFree: false); #expect(try await visible())
        controller.phase = .idle; #expect(try await !visible())
        controller.show("Hello", seconds: 5); #expect(try await visible())
        controller.dismissNotice(); #expect(try await !visible())
        settings.showBar = true; #expect(try await visible())
    }
    /// Real mouse events on the X of the ⌘V note: quick and slow clicks, in the middle and near the edge, also with a small slip.
    @Test func closeButtonAlwaysWorks() async throws {
        let name = "saypill-close-test", store = UserDefaults(suiteName: name)!, folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let controller = DictationController(settings: Settings(store: store, folder: folder))
        let bar = BarPanel(controller: controller, openSettings: {})
        defer { bar.panel.orderOut(nil) }
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            bar.panel.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.panel.windowNumber,
                                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
        }
        // The button is 26 points wide and ends 9 points from the right edge of the window.
        var failed: [String] = []
        for wait in [300, 1500] { for hold in [10, 90, 300] { for (dx, dy, slip) in [(0.0, 0.0, 0.0), (10, 10, 0), (0, 0, 2), (15, 0, 0)] {
            controller.show(.pasteYourself("No text field. Select one and press"), seconds: 10)
            try await Task.sleep(for: .milliseconds(wait))
            let p = CGPoint(x: bar.panel.frame.width - 22 + dx, y: 22 + dy)
            send(.leftMouseDown, p); try await Task.sleep(for: .milliseconds(hold))
            if slip > 0 { send(.leftMouseDragged, CGPoint(x: p.x - slip, y: p.y)) }
            send(.leftMouseUp, CGPoint(x: p.x - slip, y: p.y)); try await Task.sleep(for: .milliseconds(60))
            if controller.phase != .idle { failed.append("after \(wait) ms, held \(hold) ms, offset \(dx)/\(dy), slip \(slip)") }
            controller.phase = .idle; try await Task.sleep(for: .milliseconds(320))
        } } }
        #expect(failed.isEmpty, "\(failed.count) of 24 clicks ignored: \(failed.joined(separator: "; "))")
    }
    /// Runs in real time.
    @Test func pasteNoteDisappearsAfterTenSeconds() async throws {
        let name = "saypill-note-test", store = UserDefaults(suiteName: name)!, folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let controller = DictationController(settings: Settings(store: store, folder: folder))
        let bar = BarPanel(controller: controller, openSettings: {})
        defer { bar.panel.orderOut(nil) }
        #expect(DictationController.pasteNoteSeconds == 10)
        controller.show(.pasteYourself("No text field. Select one and press"), seconds: DictationController.pasteNoteSeconds)
        let early = try await whitePixels(bar)
        try await Task.sleep(for: .seconds(8.15))
        let late = try await whitePixels(bar)
        #expect(late > 50, "still there after 9 seconds")
        #expect(late < early - 40, "the ring runs down: \(early) to \(late)")
        try await Task.sleep(for: .seconds(1.6))
        #expect(controller.phase == .idle)
        #expect(try await whitePixels(bar) < 50, "gone after 10 seconds")
    }
}

@Suite struct LevelScaleTests {
    /// Levels measured in real recordings: room noise -63 to -53 dB, normal speech around -43, loud syllables -36 to -31.
    @Test func quietIsFlatAndSpeechIsNot() {
        var scale = LevelScale()
        for db in [-57, -55, -60, -54, -58, -56, -53, -59] as [Float] { #expect(scale.level(decibels: db) < 0.1) }
        let normal = scale.level(decibels: -43), loud = scale.level(decibels: -34)
        #expect(normal > 0.1 && normal < 0.5, "normal \(normal)")
        #expect(loud > normal + 0.2 && loud < 1, "loud \(loud)")
    }
    @Test func softSpeechStillShows() {
        var scale = LevelScale()
        for db in [-57, -59, -56] as [Float] { _ = scale.level(decibels: db) }
        #expect(scale.level(decibels: -46) > 0.1)
    }
    /// A call can turn the microphone far down for other apps.
    @Test func aQuietMicrophoneFillsTheBarToo() {
        var scale = LevelScale(), highest: Float = 0
        for i in 0..<150 { let v = scale.level(decibels: i % 6 == 0 ? -72 : -58); if i > 100 { highest = max(highest, v) } }
        #expect(highest > 0.6, "highest \(highest)")
        for db in [-73, -72, -74, -71] as [Float] { #expect(scale.level(decibels: db) < 0.1, "pauses stay flat") }
    }
    @Test func adaptsToANoisyRoom() {
        var scale = LevelScale()
        for _ in 0..<50 { _ = scale.level(decibels: -44) }
        #expect(scale.level(decibels: -43) < 0.1)
        #expect(scale.level(decibels: -28) > 0.1)
    }
    @Test func staysVisibleWhileTalkingForLong() {
        var scale = LevelScale(), last: Float = 0
        for i in 0..<600 { last = max(scale.level(decibels: i % 12 == 0 ? -54 : -40), i > 590 ? last : 0) }  // a minute with short pauses
        #expect(last > 0.1)
    }
}

@Suite struct CountdownTests {
    @Test func runsDownFromTenToOne() {
        let start = Date(), ends = start.addingTimeInterval(10)
        func at(_ t: Double) -> (seconds: Int, share: Double) { Countdown<Never>.left(until: ends, at: start.addingTimeInterval(t), total: 10) }
        #expect(at(0).seconds == 10 && at(0).share == 1)
        #expect(at(0.5).seconds == 10 && at(1.01).seconds == 9 && at(9.5).seconds == 1)
        #expect(abs(at(5).share - 0.5) < 0.001)
        #expect(at(12).seconds == 1 && at(12).share == 0)     // while it fades out
    }
}
