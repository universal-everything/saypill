import AppKit
import ApplicationServices
import Carbon.HIToolbox
import InputLink
import os

/// Puts text at the cursor of whatever app is in front, by pasting, then gives the clipboard back.
@MainActor
enum Inserter {
    private static let log = Logger(subsystem: "io.universaleverything.saypill", category: "insert")
    enum Outcome: Equatable { case inserted, passwordField, notAllowed, nowhereToPaste, replaced }

    static func insert(_ text: String) async -> Outcome {
        guard !IsSecureEventInputEnabled() else { return .passwordField }
        guard let app = NSWorkspace.shared.frontmostApplication else { return .nowhereToPaste }
        if app.processIdentifier == getpid() {  // SayPill's own practice box needs no pasting
            guard let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.isEditable else { return .nowhereToPaste }
            type(text, into: field)
            return .inserted
        }
        if InputSource.isAdded {
            let outcome = await InputSource.insert(text)
            if outcome == .inserted || !Permissions.allApps { return outcome ?? .nowhereToPaste }
        }
        guard Permissions.allApps else { return .notAllowed }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.25)
        let focus = element(target, kAXFocusedUIElementAttribute)
        guard focus.map(isPassword) != true else { return .passwordField }
        let what = focus.map(kind)
        log.info("SayPill Input couldn't type, trying Command V. Focus: \(focus.flatMap { attribute($0, kAXRoleAttribute) as? String } ?? "unknown", privacy: .public)")
        if what == .notText { return .nowhereToPaste }
        let spaced = focus.map({ needsSpace($0, before: text) }) == true ? " " + text : text
        let loan = ClipboardLoan(spaced, on: .general)
        guard pressCommandV() else { loan.giveBack(); return .nowhereToPaste }
        for _ in 0..<24 where !loan.wasRead { try? await Task.sleep(for: .milliseconds(50)) }
        // Nobody asked for the text within 1.2 s: there was no place to paste it.
        guard loan.wasRead else { return loan.isCurrent ? .nowhereToPaste : .replaced }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { loan.giveBack() }
        return .inserted
    }

    /// What kind of place the cursor is in right now.
    static func place() -> Place {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return .plain }
        guard app.processIdentifier != getpid() else { return .text }
        guard Permissions.allApps else { return .classify(bundleID: id, role: nil, windowTitle: nil) }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.25)
        let role = element(target, kAXFocusedUIElementAttribute).flatMap { attribute($0, kAXRoleAttribute) as? String }
        return .classify(bundleID: id, role: role, windowTitle: element(target, kAXFocusedWindowAttribute).flatMap { attribute($0, kAXTitleAttribute) as? String })
    }

    static func type(_ text: String, into field: NSTextView) {
        let start = field.selectedRange().location
        let last = start > 0 ? (field.string as NSString).substring(with: (field.string as NSString).rangeOfComposedCharacterSequence(at: start - 1)).last : nil
        field.insertText(Spacing.needsSpace(after: last, before: text.first) ? " " + text : text, replacementRange: field.selectedRange())
    }

    private static func kind(_ element: AXUIElement) -> Focus {
        var settable = DarwinBoolean(false)
        let known = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success
        return .classify(role: attribute(element, kAXRoleAttribute) as? String, acceptsText: known && settable.boolValue)
    }

    private static func pressCommandV() -> Bool {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down) else { return false }
            event.flags = .maskCommand
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }

    private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let found = value as! AXUIElement
        AXUIElementSetMessagingTimeout(found, 0.25)
        return found
    }
    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func isPassword(_ element: AXUIElement) -> Bool {
        attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    }
    /// Looks only at the one character before the cursor, so two dictations in a row don't stick together.
    private static func needsSpace(_ element: AXUIElement, before text: String) -> Bool {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location > 0 else { return false }
        var previous = CFRange(location: range.location - 1, length: 1)
        var result: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &previous),
              AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &result) == .success,
              let last = (result as? String)?.last else { return false }
        return Spacing.needsSpace(after: last, before: text.first)
    }
}

/// Borrows the clipboard and restores it, unless something else was copied in the meantime.
@MainActor
final class ClipboardLoan {
    private let board: NSPasteboard
    private let saved: [NSPasteboardItem]
    private let handover: Handover
    private let ours: Int

    init(_ text: String, on board: NSPasteboard) {
        self.board = board
        handover = Handover(text)
        saved = (board.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types { if let data = old.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.prepareForNewContents(with: .currentHostOnly)  // not to your iPhone or other Macs
        let item = NSPasteboardItem()
        item.setDataProvider(handover, forTypes: [.string])
        // Asks clipboard managers not to keep it.
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        ours = board.changeCount
    }

    /// An app asked for the text, so a paste really happened.
    var wasRead: Bool { handover.happened }
    /// False once something else was copied.
    var isCurrent: Bool { board.changeCount == ours }

    func giveBack() {
        guard isCurrent else { return }
        board.clearContents()
        if !saved.isEmpty { board.writeObjects(saved) }
    }
}

/// Hands the text over only when an app asks for it, on whatever thread macOS picks.
private final class Handover: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let text: String, lock = NSLock()
    private var done = false
    var happened: Bool { lock.withLock { done } }
    init(_ text: String) { self.text = text }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        item.setString(text, forType: .string)
        lock.withLock { done = true }
    }
}

/// Whether the focused element takes text.
enum Focus: Equatable {
    case text, notText, unknown

    /// Only clear cases count as "not text". Web pages and some apps describe themselves poorly, so those stay unknown.
    static func classify(role: String?, acceptsText: Bool) -> Focus {
        if acceptsText { return .text }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: return .text
        case kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXSliderRole,
             kAXImageRole, kAXListRole, kAXOutlineRole, kAXToolbarRole, "AXLink": return .notText
        default: return .unknown
        }
    }
}
