import AppKit
import Carbon.HIToolbox
import InputLink
import InputMethodKit
import os

// SayPill Input: puts dictated text at the cursor, the way Apple's own dictation does, without controlling other apps.
// It is an input source of the "palette" kind, like the emoji viewer: it works next to the keyboard and never replaces it.
// It takes text only from SayPill, and never sees keys.

let log = Logger(subsystem: "io.universaleverything.saypill", category: "input source")

/// macOS makes one for every text field that gets the cursor.
@objc(SayPillInputController)
final class FieldController: IMKInputController {
    /// The field that has the cursor now.
    static weak var current: FieldController?
    override func activateServer(_ sender: Any!) { super.activateServer(sender); Self.current = self }
    override func deactivateServer(_ sender: Any!) { if Self.current === self { Self.current = nil }; super.deactivateServer(sender) }
    override func recognizedEvents(_ sender: Any!) -> Int { 0 }
}

func insert(_ text: String) -> InputLink.Reply {
    guard !text.isEmpty else { keepOn(); return .init(.noField) }  // a dictation has just begun
    guard let field = FieldController.current?.client() else { return .init(.noField) }
    let before = field.selectedRange().location
    var last: Character?
    if before != NSNotFound, before > 0 { last = field.attributedSubstring(from: NSRange(location: before - 1, length: 1))?.string.last }
    let spaced = Spacing.needsSpace(after: last, before: text.first) ? " " + text : text
    field.insertText(spaced, replacementRange: NSRange(location: NSNotFound, length: 0))
    let after = field.selectedRange().location
    return .init(.inserted, app: field.bundleIdentifier(), before: before == NSNotFound ? nil : before, after: after == NSNotFound ? nil : after)
}

func source() -> TISInputSource? {
    (TISCreateInputSourceList([kTISPropertyBundleID as String: Bundle.main.bundleIdentifier ?? ""] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource])?.first
}
func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
    TISGetInputSourceProperty(source, key).map { CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque($0).takeUnretainedValue()) } ?? false
}
/// macOS or other tools can switch it off. Without this, no field would connect.
func keepOn() {
    guard let source = source(), flag(source, kTISPropertyInputSourceIsEnabled), !flag(source, kTISPropertyInputSourceIsSelected) else { return }
    log.info("switched on: \(TISSelectInputSource(source))")
}

let info = Bundle.main.infoDictionary ?? [:]
guard let id = Bundle.main.bundleIdentifier, let name = info["InputMethodConnectionName"] as? String, let main = info["SayPillID"] as? String else { exit(1) }
let server = IMKServer(name: name, bundleIdentifier: id)
do {
    try InputLink.listen(at: InputLink.path(for: id), client: main) { request in DispatchQueue.main.sync { insert(request.text) } }
} catch { log.error("cannot listen: \(String(describing: error), privacy: .public)"); exit(1) }
let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in keepOn() }
timer.tolerance = 10
keepOn()
log.info("ready")
withExtendedLifetime((server, timer)) { NSApplication.shared.run() }
