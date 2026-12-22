import AppKit
import ApplicationServices

/// SayPill asks once for access to all apps: to notice the dictation key and to paste wherever the cursor is.
/// Always checked fresh, because access can change at any time.
enum Permissions {
    @MainActor static var allApps: Bool { InputSource.isUsed ? InputSource.isAdded : check(ask: false) }
    static let name = InputSource.isUsed ? "Type into your apps" : "Access to all apps"
    static let why = InputSource.isUsed ? "To put your text where the cursor is, like Apple’s dictation." : "To notice the dictation key and paste into any app."
    static let settingsPane = InputSource.isUsed ? "com.apple.Keyboard-Settings.extension" : "com.apple.preference.security?Privacy_Accessibility"
    /// macOS shows its question. The answer arrives later, so this returns nothing.
    @MainActor static func askForAllApps() {
        if InputSource.isUsed { InputSource.add(); return }
        // Shows nothing by itself, but puts SayPill under "Recently Requested" in System Settings (seen by developers on macOS 27.3).
        if #available(macOS 27.3, *) { _ = CGRequestPostEventAccess() }
        _ = check(ask: true)
    }

    /// The process that shows macOS's question, and whether it has a window open right now.
    static var questionIsOpen: Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { $0[kCGWindowOwnerName as String] as? String == "universalAccessAuthWarn" }
    }

    private static func check(ask: Bool) -> Bool {
        var options: [String: Any] = ["AXTrustedCheckOptionPrompt": ask]
        if #available(macOS 27.3, *) { options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = kAXTrustedCheckTargetAllApplications as String }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
