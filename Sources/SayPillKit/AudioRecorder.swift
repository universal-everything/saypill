import AVFoundation
import CoreAudio
import os

enum RecorderError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "No microphone found" }
}

/// Records the microphone chosen in macOS as 16 kHz mono, in memory only. One instance per dictation.
/// It talks to the microphone directly. AVAudioEngine first joins it with the speakers, which takes about a second with AirPods.
/// Bluetooth headphones need up to two more seconds, so the Mac's own microphone records until they are ready.
/// State is only touched on `queue`, apart from `samples`, which `lock` protects.
final class AudioRecorder: @unchecked Sendable {
    var onLevel: ((Float) -> Void)?
    /// The microphone was unplugged or switched.
    var onInterrupted: (() -> Void)?

    private let queue = DispatchQueue(label: "audio", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    /// The chosen microphone, and the Mac's own one while the chosen one isn't ready.
    private var input: MicrophoneInput?, bridge: MicrophoneInput?
    private var handover = MicrophoneSwitch(), running = false, attempt = 0
    private var converter: AVAudioConverter?
    private var scale = LevelScale(), loudest: Float = -120, format = ""
    private static let log = Logger(subsystem: "io.universaleverything.saypill", category: "microphone")
    private var changes: [String] = []  // which microphone from when, in ms, for the log
    private var recent: [Float] = [], steps = 0  // not yet in the waveform, and what already is
    private var asked = Date(), waited: Int?
    private static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            asked = Date()
            queue.async { done.resume(with: Result { try self.startNow() }) }
        }
    }

    func stop() async {
        await withCheckedContinuation { done in queue.async { self.stopNow(); done.resume() } }
    }

    /// Removes and returns audio up to the cut the closure picks (nil leaves everything in place).
    func take(_ cut: ([Float]) -> Int?) -> [Float]? {
        lock.withLock {
            guard let n = cut(samples) else { return nil }
            let head = Array(samples.prefix(n))
            samples.removeFirst(head.count)
            return head
        }
    }

    private func startNow() throws {
        attempt += 1
        handover = MicrophoneSwitch()
        guard let chosen = MicrophoneInput.current, MicrophoneInput.isSlow(chosen), let own = MicrophoneInput.builtIn,
              let first = try? MicrophoneInput(own, onSound: { [weak self] in self?.receive($0, fromBridge: true) }, onChange: {}) else {
            input = try open(); running = true
            return
        }
        bridge = first; running = true
        // Opening the headphones takes half a second, and the sound that already arrives must not wait for it.
        let mine = attempt
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let new = try? open()
            queue.async { [self] in
                guard running, attempt == mine else { new?.stop(); return }  // stopped or switched meanwhile
                input = new  // without it, the Mac's own microphone just goes on
                if let new, !new.isCurrent { recover() }
            }
        }
    }
    private func open() throws -> MicrophoneInput {
        try MicrophoneInput(onSound: { [weak self] in self?.receive($0, fromBridge: false) }, onChange: { [weak self] in self?.queue.async { self?.recover() } })
    }

    private func endBridge() {
        guard let bridge else { return }
        bridge.stop()
        self.bridge = nil
        if !handover.usesChosen { flush() }
    }
    /// The last few samples held by the resampler.
    private func flush() {
        if let converter { append(convert(nil, with: converter)) }
        converter = nil
    }

    /// The user chose another microphone, or it was unplugged. What was said so far is kept.
    private func recover(tries: Int = 5) {
        guard running, let input, !input.isCurrent else { return }
        input.stop(); endBridge()
        do { try startNow() } catch {
            // After unplugging, macOS needs a moment to choose the next microphone.
            guard tries > 0 else { onInterrupted?(); return }
            queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.recover(tries: tries - 1) }
        }
    }

    private func stopNow() {
        guard running else { return }
        running = false
        input?.stop(); endBridge()
        input = nil
        // Only how loud it was and how long it took, never the sound.
        Self.log.info("\(self.format, privacy: .public), noise \(Int(self.scale.noise)) dB, loudest \(Int(self.loudest)) dB, first sound after \(self.waited ?? -1) ms\(self.changes.isEmpty ? "" : ", " + self.changes.joined(separator: ", "), privacy: .public)")
        flush()
    }

    private func receive(_ buffer: AVAudioPCMBuffer, fromBridge: Bool) {
        guard let mono = Self.mono(buffer) else { return }  // a copy: the system reuses its buffer
        let format = "\(buffer.format.channelCount) channels, \(Int(buffer.format.sampleRate)) Hz"
        queue.async { self.process(mono, format, fromBridge) }
    }

    private func process(_ mono: AVAudioPCMBuffer, _ format: String, _ fromBridge: Bool) {
        guard running, !fromBridge || bridge != nil else { return }
        if bridge != nil {
            let decibels = LevelScale.decibels(Self.samples(mono)), seconds = Double(mono.frameLength) / mono.format.sampleRate, before = handover.usesChosen
            if fromBridge { handover.own(decibels: decibels, seconds: seconds) } else { handover.chosen(decibels: decibels, seconds: seconds) }
            if handover.usesChosen != before { changeSource() }
            if handover.isDone { endBridge() }
            guard handover.usesChosen != fromBridge else { return }
        }
        self.format = format
        if converter?.inputFormat != mono.format { converter = AVAudioConverter(from: mono.format, to: Self.target) }
        guard let converter else { return }
        let new = convert(mono, with: converter)
        guard !new.isEmpty else { return }
        append(new)
        if waited == nil, LevelScale.decibels(new) > -90 { waited = Int(Date().timeIntervalSince(asked) * 1000) }
        recent += new
        guard recent.count >= LevelScale.step else { return }  // the system delivers much shorter pieces
        let decibels = LevelScale.decibels(recent), seconds = Double(recent.count) / 16_000
        recent = []
        loudest = max(loudest, decibels)
        // macOS mutes the Mac's microphone for a moment after switching it on. That isn't how quiet the room is.
        let before = scale, level = scale.level(decibels: decibels)
        steps += 1
        if steps <= 4 { scale = before }
        onLevel?(level)
        if fromBridge, handover.moves(level: level, seconds: seconds) { changeSource() }
    }
    private func changeSource() {
        flush()
        recent = []
        scale = LevelScale()  // the other microphone has its own background noise
        changes.append((handover.usesChosen ? "chosen " : "own ") + "\(Int(Date().timeIntervalSince(asked) * 1000))")
    }
    private static func samples(_ mono: AVAudioPCMBuffer) -> [Float] { Array(UnsafeBufferPointer(start: mono.floatChannelData![0], count: Int(mono.frameLength))) }

    private func append(_ new: [Float]) { lock.withLock { samples.append(contentsOf: new) } }

    /// Averages the channels that carry the voice. Microphone arrays report three or more, and during a call some can be almost silent and would only make the voice quieter.
    static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard frames > 0, let input = buffer.floatChannelData,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return nil }
        out.frameLength = buffer.frameLength
        let target = out.floatChannelData![0], interleaved = buffer.format.isInterleaved
        func sample(_ c: Int, _ i: Int) -> Float { interleaved ? input[0][i * channels + c] : input[c][i] }
        let power = (0..<channels).map { c in (0..<frames).reduce(Float(0)) { $0 + sample(c, $1) * sample(c, $1) } }, most = power.max() ?? 0
        let used = (0..<channels).filter { power[$0] >= most * 0.06 }  // at most 12 dB below the loudest
        for i in 0..<frames { target[i] = used.reduce(Float(0)) { $0 + sample($1, i) } / Float(used.count) }
        return out
    }

    private func convert(_ input: AVAudioPCMBuffer?, with converter: AVAudioConverter) -> [Float] {
        let ratio = 16_000 / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input?.frameLength ?? 4096) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.target, frameCapacity: capacity) else { return [] }
        var pending = input
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if let next = pending { pending = nil; status.pointee = .haveData; return next }
            status.pointee = input == nil ? .endOfStream : .noDataNow
            return nil
        }
        guard error == nil, let data = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }
}

/// Decides between the Mac's own microphone and the chosen one while both run.
/// Bluetooth headphones can send a bit of sound, then silence for more than a second, and only then really start.
/// That happens when a dictation begins about two seconds after the last one, just as macOS closes their connection.
struct MicrophoneSwitch {
    private(set) var usesChosen = false
    /// How long the chosen one has sent sound without a break, and how long it has been silent.
    private var steady = 0.0, silent = 0.0
    private var heardOwn = false, waited = 0.0, ownSinceChosen = 0.0
    static let enough = 0.3, gap = 0.1, longest = 1.5, safe = 3.0

    mutating func chosen(decibels: Float, seconds: Double) {
        ownSinceChosen = 0
        if decibels > -90 { silent = 0; steady += seconds } else { noSound(seconds) }
        // The Mac's own microphone gives nothing, for example because the Mac is closed. Then there is no reason to wait.
        if steady > 0, !heardOwn { usesChosen = true }
    }
    mutating func own(decibels: Float, seconds: Double) {
        if decibels > -90 { heardOwn = true }
        ownSinceChosen += seconds
        if ownSinceChosen > Self.gap { noSound(seconds) }  // the chosen one doesn't even send silence
    }
    private mutating func noSound(_ seconds: Double) {
        silent += seconds
        guard silent >= Self.gap else { return }
        steady = 0; waited = 0
        if heardOwn { usesChosen = false }
    }
    /// Moves to the chosen one at the next short pause, so no word is cut. Its sound arrives a little later, so nothing gets lost in between.
    mutating func moves(level: Float, seconds: Double) -> Bool {
        guard !usesChosen, steady >= Self.enough else { return false }
        waited += seconds
        usesChosen = level == 0 || waited >= Self.longest
        return usesChosen
    }
    /// The chosen one is reliable now, so the Mac's own microphone can stop.
    var isDone: Bool { usesChosen && steady >= Self.safe }
}

/// Turns loudness into 0...1 for the waveform. It learns the background noise, so a quiet moment looks quiet in any room.
struct LevelScale {
    private(set) var noise: Float = -50
    /// Voice has to rise this far above the noise to show, and fills the bar `range` dB above that.
    static let margin: Float = 6, range: Float = 24
    /// It gets the loudness of a tenth of a second at a time.
    static let step = 1600
    /// Shrinks while someone speaks softly or a call turns the microphone down, so that their voice fills the bar too.
    private var reach: Float = 18

    static func decibels(_ samples: [Float]) -> Float { 20 * log10(max(sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1))), 1e-6)) }
    mutating func level(_ samples: [Float]) -> Float { level(decibels: Self.decibels(samples)) }

    mutating func level(decibels: Float) -> Float {
        guard decibels > -90 else { return 0 }  // the microphone is still starting
        // Pauses pull the estimate down quickly; talking only lifts it slowly.
        noise = decibels < noise ? noise + (decibels - noise) * 0.7 : min(noise + 0.02, decibels)
        noise = min(max(noise, -75), -38)
        let voice = decibels - noise - Self.margin
        if voice > 0 { reach = min(max(voice * 1.1, reach - 0.2, 9), Self.range) }
        return pow(max(0, min(1, voice / reach)), 1.2)
    }
}
