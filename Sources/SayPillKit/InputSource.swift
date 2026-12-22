import AppKit
import Carbon.HIToolbox
import InputMethodKit
import os

/// Puts text at the cursor as an input source, the way Apple's own dictation does, instead of controlling other apps.
/// It is of the "palette" kind, like the emoji viewer: it works next to the keyboard and never replaces it.
/// Only used by builds whose Info.plist describes an input source. macOS finds those in ~/Library/Input Methods.
@MainActor
enum InputSource {
    nonisolated static let isUsed = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") != nil
    nonisolated static let log = Logger(subsystem: "io.universaleverything.saypill", category: "input source")
    private static var server: IMKServer?
    /// The text field that has the cursor. Its app connects to us by itself.
    fileprivate static weak var current: SayPillInputController?

    static func start() {
        guard isUsed, server == nil, let name = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String else { return }
        server = IMKServer(name: name, bundleIdentifier: Bundle.main.bundleIdentifier)
        log.info("server: \(server != nil), added: \(isAdded)")
        // Right after it was added, macOS can ignore the first try, and other tools can switch it off.
        keepOn = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { if isAdded { select() } } }
        keepOn?.fire()
        // Test only:  --insert-at 5,9  puts a fixed sentence at the cursor after that many seconds.
        let words = CommandLine.arguments
        if let i = words.firstIndex(of: "--insert-at"), words.indices.contains(i + 1) {
            for second in words[i + 1].split(separator: ",").compactMap({ Double($0) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + second) { MainActor.assumeIsolated { log.info("self-test: \(String(describing: insert("Grüße, it works.")), privacy: .public)") } }
            }
        }
    }
    private static var keepOn: Timer?

    private static var source: TISInputSource? {
        let filter = [kTISPropertyBundleID as String: Bundle.main.bundleIdentifier ?? ""] as CFDictionary
        return (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
    }
    private static func flag(_ key: CFString) -> Bool {
        guard let source, let value = TISGetInputSourceProperty(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
    }
    static var isAdded: Bool { flag(kTISPropertyInputSourceIsEnabled) }

    /// Adds SayPill to the input sources. macOS may ask first.
    static func add() {
        let registered = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
        guard let source else { log.error("not found after registering: \(registered)"); return }
        let enabled = TISEnableInputSource(source)
        log.info("register \(registered), enable \(enabled), added: \(isAdded)")
        select()
    }
    private static func select() {
        guard let source, !flag(kTISPropertyInputSourceIsSelected) else { return }
        let result = TISSelectInputSource(source)
        log.info("select \(result), selected: \(flag(kTISPropertyInputSourceIsSelected))")
    }

    static func insert(_ text: String) -> Inserter.Outcome {
        guard isAdded else { return .notAllowed }
        select()
        guard let field = current?.client() else { log.info("no field"); return .nowhereToPaste }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, owner = field.bundleIdentifier()
        let before = field.selectedRange()
        var last: Character?
        if before.location != NSNotFound, before.location > 0 {
            last = field.attributedSubstring(from: NSRange(location: before.location - 1, length: 1))?.string.last
        }
        field.insertText(TextRules.needsSpace(after: last, before: text.first) ? " " + text : text, replacementRange: NSRange(location: NSNotFound, length: 0))
        // Only positions, never what was said.
        log.info("into \(owner ?? "?", privacy: .public), front \(front ?? "?", privacy: .public), cursor \(before.location) -> \(field.selectedRange().location)")
        return .inserted
    }
}

/// macOS makes one for every text field that gets the cursor. It never looks at keys.
@objc(SayPillInputController)
final class SayPillInputController: IMKInputController {
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        MainActor.assumeIsolated { InputSource.current = self }
        InputSource.log.info("field in \(self.client()?.bundleIdentifier() ?? "?", privacy: .public)")
    }
    override func deactivateServer(_ sender: Any!) {
        MainActor.assumeIsolated { if InputSource.current === self { InputSource.current = nil } }
        super.deactivateServer(sender)
    }
    override func recognizedEvents(_ sender: Any!) -> Int { 0 }
}
