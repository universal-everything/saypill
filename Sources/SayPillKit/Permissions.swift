import AppKit
import ApplicationServices

/// SayPill types through SayPill Input, which needs no access to other apps. See InputSource.
/// Access to all apps is optional: it also keeps Fn and Esc from other apps, and sees which website is an email.
/// Builds without a certificate, and people who allowed it before SayPill Input existed, use it for typing too.
/// Always checked fresh, because access can change at any time.
enum Permissions {
    @MainActor static var canType: Bool { InputSource.isAdded || allApps }
    static var allApps: Bool { check(ask: false) }
    /// macOS shows its question. The answer arrives later, so this returns nothing.
    static func askForAllApps() {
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
