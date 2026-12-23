import SwiftUI

/// Which settings page is open, so the menu can go straight to one.
@MainActor final class SettingsPlace: ObservableObject {
    @Published var page: SettingsView.Page
    init(_ page: SettingsView.Page = .general) { self.page = page }
}

public struct SettingsView: View {
    public enum Page: String, CaseIterable { case general = "General", dictionary = "Dictionary", history = "History", models = "Models", privacy = "Privacy", about = "About" }
    @ObservedObject var controller: DictationController
    @ObservedObject var settings: Settings
    @ObservedObject var updates: Updates
    @State private var newWord = ""
    var showSetup: () -> Void
    @ObservedObject var place: SettingsPlace

    init(controller: DictationController, updates: Updates? = nil, page: Page = .general, place: SettingsPlace? = nil, showSetup: @escaping () -> Void = {}) {
        self.updates = updates ?? Updates(info: nil)
        self.controller = controller; settings = controller.settings; self.place = place ?? SettingsPlace(page); self.showSetup = showSetup
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $place.page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding([.horizontal, .top], 20).padding(.bottom, 4)
            switch place.page {
            case .general: general
            case .models: models
            case .dictionary: dictionary
            case .history: history
            case .privacy: PrivacyView()
            case .about: AboutView()
            }
            Divider()
            // Closing the window doesn't quit SayPill, and not everyone looks for its icon in the menu bar.
            HStack {
                Text("SayPill keeps running when you close this window.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Quit SayPill") { NSApp.terminate(nil) }
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }.frame(width: 560, height: 610)
        .onAppear { controller.watching = true; controller.refreshPermissions() }
        .onDisappear { controller.watching = false }
    }

    private var general: some View {
        Form {
            Section {
                LabeledContent { Button("Privacy…") { place.page = .privacy } } label: {
                    Label("Runs entirely on this Mac", systemImage: "lock.fill")
                    Text("Your voice and your text never leave it.")
                }
            }
            Section("Permissions") {
                if MoveToApplications.isNeeded { MoveToApplications() }
                PermissionRow(name: "Microphone", why: "Lets SayPill hear you while you dictate. Your voice is never saved.", ok: controller.micAllowed, ask: controller.askForMicrophone, stop: controller.stopMicrophone)
                TypingPermission(controller: controller, canStop: true)
                if controller.fnClashes { FnHint(controller: controller) }
                if InputSource.isAvailable { ExtendedAccess(controller: controller) }
            }
            Section("Dictation") {
                Picker("Dictation key", selection: $settings.trigger) { ForEach(TriggerKey.allCases) { Text($0.label).tag($0) } }
                LabeledContent("Hold the key", value: "Records until you let go")
                LabeledContent("Tap the key twice", value: "Records until you tap it again")
                LabeledContent("Press Esc", value: "Cancels the recording")
                LanguagePicker(settings: settings)
                Toggle(isOn: $settings.formatting) {
                    Text("Add paragraphs for me")
                    Text("SayPill splits longer dictations into short paragraphs in every app. It also puts greetings and sign-offs on their own lines. Your words stay the same. You can also say “new paragraph” or “new line” yourself.")
                }
            }
            Section("App") {
                Toggle(isOn: $settings.showBar) {
                    Text("Always show the pill")
                    Text("If you turn this off, you only see the pill while you dictate or when SayPill has a message for you.")
                }
                Toggle("Play sounds", isOn: $settings.sounds)
                Toggle("Open SayPill when I log in", isOn: Binding(get: { settings.openAtLogin }, set: { settings.openAtLogin = $0 }))
                if updates.isAvailable {
                    Toggle(isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 })) {
                        Text("Check for updates once a day")
                        Text("SayPill tells you when there’s a new version. You decide when to install it.")
                    }
                    Button(updates.menuTitle ?? "", action: updates.check)
                }
                Button("Show Setup Again…", action: showSetup)
            }
        }.formStyle(.grouped)
    }

    private var models: some View {
        Form {
            Section("Speech model") {
                ForEach(SpeechModel.all) { model in
                    LabeledContent {
                        if let progress = controller.downloads[model.id] {
                            ProgressView(value: progress).frame(width: 110)
                        } else if !model.isInstalled {
                            Button("Download \(model.megabytes) MB") { controller.download(model) }
                        } else if settings.modelID == model.id {
                            Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Use") { settings.modelID = model.id }
                        }
                    } label: { Text(model.name); Text(model.note); Text(model.credit).font(.caption) }
                }
            }
            Section {
                Picker("Free up memory after", selection: $settings.idleMinutes) {
                    Text("1 minute").tag(1); Text("5 minutes").tag(5); Text("15 minutes").tag(15); Text("Never").tag(0)
                }
            } footer: {
                Text("SayPill uses about 600 MB of memory while it’s ready to listen. If you don’t dictate for a while, it frees that memory. It gets ready again as soon as you start talking.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }

    private var dictionary: some View {
        Form {
            Section {
                HStack {
                    TextField("New word", text: $newWord, prompt: Text("For example a name or a company")).labelsHidden().onSubmit(addWord)
                    Button("Add", action: addWord).disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(settings.dictionary, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button { settings.dictionary.removeAll { $0 == word } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("Remove \(word)")
                    }
                }
            } header: { Text("Your words") } footer: {
                Text("Add words that SayPill often gets wrong, spelled the way you want them. When SayPill hears something that sounds similar, it writes your word.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                ForEach($settings.corrections) { $item in
                    HStack {
                        TextField("You say", text: $item.heard, prompt: Text("You say")).labelsHidden()
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        TextField("SayPill writes", text: $item.write, prompt: Text("SayPill writes")).labelsHidden()
                        Button { settings.corrections.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove")
                    }
                }
                Button("Add Shortcut") { settings.corrections.append(Correction(heard: "", write: "")) }
            } header: { Text("Shortcuts") } footer: {
                Text("Say something short, and SayPill writes something longer. For example, “my email” can become your email address.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }
    private func addWord() {
        let word = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        settings.dictionary = [word] + settings.dictionary.filter { $0.caseInsensitiveCompare(word) != .orderedSame }
        newWord = ""
    }

    private var history: some View {
        Form {
            Section {
                Toggle("Keep the last 200 dictations on this Mac", isOn: $settings.keepHistory)
                if !settings.history.isEmpty { Button("Delete All", role: .destructive) { settings.history = [] } }
            } footer: {
                Text("Here you can copy earlier dictations again. They’re saved only on this Mac and are not part of your Time Machine backups. After 200, each new dictation replaces the oldest one. If you turn this off, all saved dictations are deleted.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                if settings.history.isEmpty { Text("Your dictations will appear here.").foregroundStyle(.secondary) }
                ForEach(settings.history) { entry in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.text).textSelection(.enabled)
                            Text(entry.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Copy") { copyToClipboard(entry.text) }.controlSize(.small)
                    }
                }
            }
        }.formStyle(.grouped)
    }
}

@MainActor func copyToClipboard(_ text: String, onlyThisMac: Bool = false) {
    NSPasteboard.general.prepareForNewContents(with: onlyThisMac ? .currentHostOnly : [])
    NSPasteboard.general.setString(text, forType: .string)
}
