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
/// With Input Monitoring it only listens: to keys like Fn all the time, and to the others only while you dictate, for Esc, Space and shortcuts like Fn + arrow.
/// With access to all apps, it also keeps Fn from macOS: two taps would otherwise open Apple's dictation if that is switched on.
final class HotkeyMonitor {
    var onAction: (@MainActor (HotkeyMachine.Action) -> Void)?

    private let lock = NSLock()
    private var machine = HotkeyMachine()
    private var trigger: TriggerKey
    private var tap: CFMachPort?
    /// All other keys. Switched off unless something is being dictated.
    private var others: CFMachPort?
    private var loop: CFRunLoop?
    private var full = false

    init(trigger: TriggerKey) { self.trigger = trigger }

    /// macOS switches the listener off when the permission goes away.
    var isRunning: Bool { lock.withLock { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false } }

    /// `full`: there is access to all apps. Call it again when that changes.
    func start(full: Bool) -> Bool {
        if isRunning, full == self.full { return true }
        stop()
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<HotkeyMonitor>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        // The monitor lives as long as the app, so an unretained pointer is safe.
        func listen(to types: [CGEventType]) -> CFMachPort? {
            CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: full ? .defaultTap : .listenOnly,
                              eventsOfInterest: types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port = listen(to: full ? [.flagsChanged, .keyDown, .keyUp] : [.flagsChanged]) else { return false }
        let others = full ? nil : listen(to: [.keyDown, .keyUp])
        if let others { CGEvent.tapEnable(tap: others, enable: false) }
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else { CFMachPortInvalidate(port); if let others { CFMachPortInvalidate(others) }; return false }
        lock.withLock { tap = port; self.others = others; self.full = full }
        let thread = Thread { [weak self] in
            let loop = CFRunLoopGetCurrent()
            self?.lock.withLock { self?.loop = loop }
            for port in [port, others].compactMap({ $0 }) { CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes) }
            CFRunLoopRun()
        }
        thread.name = "hotkey"; thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func stop() {
        let (ports, running) = lock.withLock { defer { tap = nil; others = nil; loop = nil; machine.reset() }; return ([tap, others], loop) }
        for case let port? in ports { CFMachPortInvalidate(port) }
        if let running { CFRunLoopStop(running) }
    }

    private func updateOthers() {
        lock.withLock {
            guard let others else { return }
            let wanted = listensToOthers
            if CGEvent.tapIsEnabled(tap: others) != wanted { CGEvent.tapEnable(tap: others, enable: wanted) }
        }
    }
    var listensToOthers: Bool { machine.state != .idle }

    func setTrigger(_ key: TriggerKey) { lock.withLock { trigger = key; machine = HotkeyMachine() }; updateOthers() }
    func click() { send(lock.withLock { machine.click() }) }
    func reset() { lock.withLock { machine.reset() }; updateOthers() }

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
            updateOthers()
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
        guard !actions.isEmpty else { return }
        updateOthers()
        guard let onAction else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { actions.forEach(onAction) } }
    }
}
