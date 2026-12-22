import Foundation

/// What macOS itself does with Fn. Only with access to all apps can SayPill keep the key from macOS.
enum FnKey {
    enum Use: Equatable { case nothing, press, dictation }

    static var use: Use {
        for domain in ["com.apple.HIToolbox", "com.apple.symbolichotkeys"] { CFPreferencesAppSynchronize(domain as CFString) }
        let press = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int
        let shortcuts = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
        return use(press: press, dictation: (shortcuts?["164"] as? [String: Any])?["enabled"] as? Bool)
    }
    /// Missing values mean that nobody changed what Apple set.
    static func use(press: Int?, dictation: Bool?) -> Use { press != 0 ? .press : dictation != false ? .dictation : .nothing }
}
