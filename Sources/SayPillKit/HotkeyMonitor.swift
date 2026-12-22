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
/// Without access to other apps, macOS reports only keys like Fn, Option and Command, which is enough to dictate.
/// With access to all apps, it also keeps Fn from macOS: two taps would otherwise open Apple's dictation if that is switched on.
final class HotkeyMonitor {
    var onAction: (@MainActor (HotkeyMachine.Action) -> Void)?

    private let lock = NSLock()
    private var machine = HotkeyMachine()
    private var trigger: TriggerKey
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private var full = false
    private var watch: DispatchSourceTimer?
    private var down: Set<UInt16>?

    init(trigger: TriggerKey) { self.trigger = trigger }

    var isRunning: Bool { lock.withLock { tap != nil } }

    /// `full`: there is access to all apps. Call it again when that changes.
    func start(full: Bool) -> Bool {
        if isRunning, full == self.full { return true }
        stop()
        let types: [CGEventType] = full ? [.flagsChanged, .keyDown, .keyUp] : [.flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<HotkeyMonitor>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        // The monitor lives as long as the app, so an unretained pointer is safe.
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: full ? .defaultTap : .listenOnly,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { tap = port; self.full = full }
        let thread = Thread { [weak self] in
            let loop = CFRunLoopGetCurrent()
            self?.lock.withLock { self?.loop = loop }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.name = "hotkey"; thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func stop() {
        let (port, running) = lock.withLock { defer { tap = nil; loop = nil; machine.reset() }; return (tap, loop) }
        if let port { CFMachPortInvalidate(port) }
        if let running { CFRunLoopStop(running) }
    }

    /// Without full access nobody tells us about Esc, Space or shortcuts like Fn + arrow, so while dictating we ask 30 times a second whether another key is down.
    private func watchOtherKeys() {
        lock.withLock {
            guard !full, tap != nil, machine.state != .idle else { watch?.cancel(); watch = nil; down = nil; return }
            guard watch == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(5))
            timer.setEventHandler { [weak self] in
                self?.lookAtOtherKeys(Set(Self.otherKeys.filter { CGEventSource.keyState(.combinedSessionState, key: $0) }))
                self?.watchOtherKeys()  // ends once nothing is being dictated
            }
            watch = timer
            timer.resume()
        }
    }
    /// All but Shift, Command, Option, Control, Caps Lock and Fn.
    private static let otherKeys: [UInt16] = (0..<128).filter { !(54...63).contains($0) }

    /// Nothing is kept except which keys were down a moment ago.
    func lookAtOtherKeys(_ now: Set<UInt16>) {
        send(lock.withLock {
            defer { down = now }
            guard let before = down else { return [] }  // still down from typing
            return before.subtracting(now).flatMap { machine.key($0, down: false).actions } + now.subtracting(before).flatMap { machine.key($0, down: true).actions }
        })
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
        guard !actions.isEmpty else { return }
        watchOtherKeys()
        guard let onAction else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { actions.forEach(onAction) } }
    }
}
