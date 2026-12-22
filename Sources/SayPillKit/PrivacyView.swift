import SwiftUI

enum Links {
    static let sourceCode = URL(string: "https://github.com/universal-everything/saypill")!
    static let publisher = URL(string: "https://universaleverything.io")!
    static let license = URL(string: "https://polyformproject.org/licenses/shield/1.0.0")!
}

/// Every statement here has to stay true in the code.
struct PrivacyView: View {
    var body: some View {
        Form {
            Section {
                fact("lock.fill", "Everything runs on this Mac", "Your voice becomes text on this Mac. SayPill has no account, no server, no tracking and no ads.")
                fact("waveform", "Sound is never saved", "It stays in memory while you dictate and is then dropped.")
                fact("network", "Online only for downloads", "SayPill connects to huggingface.co when you download a speech model, and asks saypill.universaleverything.io once a day whether there’s an update, which it gets from GitHub. Your voice and text are never part of that. You can turn off the daily check under General.")
            }
            Section("What SayPill looks at") {
                fact("keyboard", "Keys", "To notice the dictation key, and while you dictate, whether you press another key, such as Esc. What you type is never stored.")
                fact("text.cursor", "The place you dictate into", "Which app it is and the character before the cursor. If SayPill still has access to all apps from an older version, also what kind of field it is and the window title in browsers, to recognise email. None of it is stored.")
                fact("text.alignleft", "Formatting", "For long dictations on macOS 26 or later, Apple’s language model on this Mac may help find the paragraphs.")
            }
            Section("What SayPill stores") {
                fact("clock", "History", "Your last 200 dictations, only on this Mac and left out of Time Machine backups. You can turn this off or clear it under History.")
                fact("gearshape", "Settings and corrections", "Also only on this Mac.")
            }
            Section { Link(destination: Links.sourceCode) { Label("Check it yourself: read the source code", systemImage: "chevron.left.forwardslash.chevron.right") } }
        }.formStyle(.grouped)
    }
    private func fact(_ icon: String, _ title: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: { Image(systemName: icon).foregroundStyle(.secondary) }
    }
}
