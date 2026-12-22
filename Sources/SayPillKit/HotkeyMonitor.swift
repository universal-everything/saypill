import AppKit
import Carbon.HIToolbox
import CoreGraphics

public enum TriggerKey: String, CaseIterable, Identifiable, Sendable {
    case fn, rightOption, rightCommand
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .fn: return "Fn (Globe)"
        case .rightOption: return "Right Option"
        case .rightCommand: return "Right Command"
        }
    }
    var keyCode: Int64 { switch self { case .fn: return 63; case .rightOption: return 61; case .rightCommand: return 54 } }
    /// Flag bit for this physical key: the right-hand ones have their own bit.
    var flagBit: UInt64 {
        switch self {
        case .fn: return CGEventFlags.maskSecondaryFn.rawValue
        case .rightOption: return 0x40
        case .rightCommand: return 0x10
        }
    }
}

/// Listens for the dictation key everywhere, on its own thread so a busy UI can never slow down typing.
/// Keeps Fn from macOS while it is the dictation key: two taps would otherwise also open Apple's dictation.
/// Needs access to all apps.
final class HotkeyMonitor {
    var onAction: (@MainActor (HotkeyMachine.Action) -> Void)?

    private let lock = NSLock()
    private var machine = HotkeyMachine()
    private var trigger: TriggerKey
    private var tap: CFMachPort?

    init(trigger: TriggerKey) { self.trigger = trigger }

    var isRunning: Bool { lock.withLock { tap != nil } }

    func start() -> Bool {
        guard !isRunning else { return true }
        // Without access to all apps, macOS lets us notice only keys like Fn and Option, and never hold them back.
        let types: [CGEventType] = InputSource.isUsed ? [.flagsChanged] : [.flagsChanged, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<HotkeyMonitor>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        // The monitor lives as long as the app, so an unretained pointer is safe.
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: InputSource.isUsed ? .listenOnly : .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { tap = port }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.name = "hotkey"; thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func setTrigger(_ key: TriggerKey) { lock.withLock { trigger = key; machine = HotkeyMachine() } }
    func click() { send(lock.withLock { machine.click() }) }
    func reset() { lock.withLock { machine.reset() } }

    /// Password fields can hide the key release from us. Called regularly while recording.
    func checkPasswordEntry() { if IsSecureEventInputEnabled() { checkStillHeld() } }

    private func checkStillHeld() {
        let flags = CGEventSource.flagsState(.hidSystemState).rawValue
        send(lock.withLock {
            guard machine.triggerIsDown, flags & trigger.flagBit == 0, flags & generalFlag == 0 else { return [] }
            return machine.trigger(down: false, at: ProcessInfo.processInfo.systemUptime)
        })
    }
    private var generalFlag: UInt64 {
        switch trigger {
        case .fn: return CGEventFlags.maskSecondaryFn.rawValue
        case .rightOption: return CGEventFlags.maskAlternate.rawValue
        case .rightCommand: return CGEventFlags.maskCommand.rawValue
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = lock.withLock({ tap }) { CGEvent.tapEnable(tap: port, enable: true) }
            checkStillHeld()
            return false
        }
        let result = process(type, code: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags.rawValue, at: ProcessInfo.processInfo.systemUptime)
        send(result.actions)
        return result.swallow
    }

    /// macOS sends this extra key along with every press of Fn. It is not typing.
    static let globe: Int64 = 179

    func process(_ type: CGEventType, code: Int64, flags: UInt64, at now: TimeInterval) -> (actions: [HotkeyMachine.Action], swallow: Bool) {
        lock.withLock {
            if code == Self.globe { return ([], trigger == .fn) }
            if type == .flagsChanged {
                guard code == trigger.keyCode else { return ([], false) }
                return (machine.trigger(down: flags & trigger.flagBit != 0, at: now), trigger == .fn)
            }
            return machine.key(UInt16(truncatingIfNeeded: code), down: type == .keyDown)
        }
    }

    private func send(_ actions: [HotkeyMachine.Action]) {
        guard !actions.isEmpty, let onAction else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { actions.forEach(onAction) } }
    }
}
