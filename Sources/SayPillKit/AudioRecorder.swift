import AVFoundation
import os

enum RecorderError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "No microphone found" }
}

/// Records the default microphone as 16 kHz mono, in memory only. One instance per dictation.
/// State is only touched on `queue`, apart from `samples`, which `lock` protects.
final class AudioRecorder: @unchecked Sendable {
    var onLevel: ((Float) -> Void)?
    /// The microphone was unplugged or switched.
    var onInterrupted: (() -> Void)?

    private let queue = DispatchQueue(label: "audio", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var scale = LevelScale(), loudest: Float = -120, format = ""
    private static let log = Logger(subsystem: "io.universaleverything.saypill", category: "microphone")
    private var observer: NSObjectProtocol?
    private static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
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
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.receive(buffer) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { self?.recover() }
        }
        engine.prepare()
        do { try engine.start() } catch { engine.inputNode.removeTap(onBus: 0); throw error }
        self.engine = engine
    }

    /// macOS also reports harmless changes. Only a stopped engine needs a new start; what was said so far is kept.
    private func recover() {
        guard let engine, !engine.isRunning else { return }
        stopNow()
        do { try startNow() } catch { onInterrupted?() }
    }

    private func stopNow() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        // Only how loud it was, never the sound.
        if engine != nil { Self.log.info("\(self.format, privacy: .public), noise \(Int(self.scale.noise)) dB, loudest \(Int(self.loudest)) dB") }
        engine = nil
        if let converter { append(convert(nil, with: converter)) }  // last few samples held by the resampler
        converter = nil
    }

    private func receive(_ buffer: AVAudioPCMBuffer) {
        guard let mono = Self.mono(buffer) else { return }  // a copy: the system reuses its buffer
        let format = "\(buffer.format.channelCount) channels, \(Int(buffer.format.sampleRate)) Hz"
        queue.async { self.format = format; self.process(mono) }
    }

    private func process(_ mono: AVAudioPCMBuffer) {
        guard engine != nil else { return }
        if converter?.inputFormat != mono.format { converter = AVAudioConverter(from: mono.format, to: Self.target) }
        guard let converter else { return }
        let new = convert(mono, with: converter)
        guard !new.isEmpty else { return }
        append(new)
        let decibels = LevelScale.decibels(new)
        loudest = max(loudest, decibels)
        onLevel?(scale.level(decibels: decibels))
    }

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

/// Turns loudness into 0...1 for the waveform. It learns the background noise, so a quiet moment looks quiet in any room.
struct LevelScale {
    private(set) var noise: Float = -50
    /// Voice has to rise this far above the noise to show, and fills the bar `range` dB above that.
    static let margin: Float = 6, range: Float = 24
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
