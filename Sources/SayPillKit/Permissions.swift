import AppKit
import ApplicationServices
import IOKit.hid

/// SayPill types through SayPill Input, which needs no access to other apps (see InputSource), and notices the dictation key with Input Monitoring.
/// Access to all apps would cover both, but it lets an app control the whole Mac. Only builds without a certificate still ask for it.
/// Versions before 0.2 asked everyone, so SayPill helps those people to take it away again.
/// Always checked fresh, because access can change at any time.
enum Permissions {
    /// Input Monitoring. Without it, macOS doesn't even report Fn.
    static var keys: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    /// macOS asks only once. After that, its page in System Settings is the only way.
    @MainActor static func askForKeys() {
        let firstTime = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeUnknown
        _ = CGRequestListenEventAccess()  // also puts SayPill in the list there
        if !firstTime { openSystemSettings("com.apple.preference.security?Privacy_ListenEvent") }
    }

    /// Takes away one of SayPill's own permissions, by the names macOS uses. The Allow button can ask for it again.
    /// Returns whether macOS did it. A running app can keep a permission until it starts again.
    @discardableResult static func giveUp(_ services: String...) async -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return await Task.detached {
            var done = true
            for service in services {
                let tool = Process()
                tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil"); tool.arguments = ["reset", service, id]
                tool.standardOutput = FileHandle.nullDevice; tool.standardError = FileHandle.nullDevice
                if (try? tool.run()) != nil { tool.waitUntilExit(); done = done && tool.terminationStatus == 0 } else { done = false }
            }
            return done
        }.value
    }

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
