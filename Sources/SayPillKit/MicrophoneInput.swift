import AVFoundation
import CoreAudio

/// A microphone, straight from the system. It runs from creation until `stop`.
final class MicrophoneInput: @unchecked Sendable {
    private let device: AudioObjectID
    private let onSound: (AVAudioPCMBuffer) -> Void
    private let sound = DispatchQueue(label: "microphone", qos: .userInteractive), changes = DispatchQueue(label: "microphone changes")
    private var proc: AudioDeviceIOProcID?
    private var rate: Double  // only touched on `sound`
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    /// `onSound` gets a copy it may keep. `onChange` says that macOS uses another microphone now or that this one stopped.
    init(_ device: AudioObjectID? = MicrophoneInput.current, onSound: @escaping (AVAudioPCMBuffer) -> Void, onChange: @escaping () -> Void) throws {
        guard let device, let rate = Self.rate(of: device), Self.hasInput(device) else { throw RecorderError.noMicrophone }
        self.device = device; self.rate = rate; self.onSound = onSound
        // The system waits for this block, so it only copies.
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, sound) { [weak self] _, input, _, _, _ in
            guard let self, let copy = Self.copy(input, rate: self.rate) else { return }
            self.onSound(copy)
        })
        listen(to: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, onChange)
        listen(to: device, kAudioDevicePropertyDeviceIsAlive, onChange)
        listen(to: device, kAudioDevicePropertyNominalSampleRate) { [weak self] in  // Bluetooth can change it once a call begins
            self?.sound.async { if let self, let new = Self.rate(of: device) { self.rate = new } }
        }
        do { try Self.check(AudioDeviceStart(device, proc)) } catch { stop(); throw error }
    }

    /// Still the microphone macOS uses.
    var isCurrent: Bool { proc != nil && Self.current == device && Self.get(device, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1 }

    func stop() {
        for (object, address, block) in listeners { var address = address; AudioObjectRemovePropertyListenerBlock(object, &address, changes, block) }
        listeners = []
        guard let proc else { return }
        self.proc = nil
        AudioDeviceStop(device, proc)
        AudioDeviceDestroyIOProcID(device, proc)
    }
    deinit { stop() }

    private func listen(to object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ action: @escaping () -> Void) {
        var address = Self.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in action() }
        if AudioObjectAddPropertyListenerBlock(object, &address, changes, block) == noErr { listeners.append((object, address, block)) }
    }

    // MARK: Asking the system

    /// Bluetooth headphones send silence for up to two seconds while they switch from listening to talking.
    static func isSlow(_ device: AudioObjectID) -> Bool { [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(of: device)) }
    private static func transport(of device: AudioObjectID) -> UInt32? { get(device, kAudioDevicePropertyTransportType, UInt32(0)) }
    /// The Mac's own microphone.
    static var builtIn: AudioObjectID? {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return nil }
        return all.first { transport(of: $0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }
    }
    static var current: AudioObjectID? {
        let id = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : id
    }
    private static func rate(of device: AudioObjectID) -> Double? { get(device, kAudioDevicePropertyNominalSampleRate, 0.0).flatMap { $0 > 0 ? $0 : nil } }
    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: T) -> T? {
        var address = address(selector), value = empty, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func check(_ status: OSStatus) throws { if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) } }

    /// The system hands over 32-bit floats, in one or more buffers with one or more channels each. The copy has every channel on its own.
    static func copy(_ list: UnsafePointer<AudioBufferList>, rate: Double) -> AVAudioPCMBuffer? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).filter { $0.mData != nil && $0.mNumberChannels > 0 }
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        let frames = buffers.map { Int($0.mDataByteSize) / MemoryLayout<Float>.size / Int($0.mNumberChannels) }.min() ?? 0
        guard frames > 0, let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)) else { return nil }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)), let target = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        var channel = 0
        for buffer in buffers {
            let data = buffer.mData!.assumingMemoryBound(to: Float.self), count = Int(buffer.mNumberChannels)
            for c in 0..<count { for i in 0..<frames { target[channel + c][i] = data[i * count + c] } }
            channel += count
        }
        return out
    }
}
