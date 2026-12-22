import SwiftUI

/// Which settings page is open, so the menu can go straight to one.
@MainActor final class SettingsPlace: ObservableObject {
    @Published var page: SettingsView.Page
    init(_ page: SettingsView.Page = .general) { self.page = page }
}

public struct SettingsView: View {
    public enum Page: String, CaseIterable { case general = "General", models = "Models", corrections = "Corrections", history = "History", privacy = "Privacy", about = "About" }
    @ObservedObject var controller: DictationController
    @ObservedObject var settings: Settings
    @ObservedObject var updates: Updates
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
            case .corrections: corrections
            case .history: history
            case .privacy: PrivacyView()
            case .about: AboutView()
            }
        }.frame(width: 560, height: 560)
        .onAppear { controller.watching = true; controller.refreshPermissions() }
        .onDisappear { controller.watching = false }
    }

    private var general: some View {
        Form {
            Section {
                LabeledContent { Button("Privacy…") { place.page = .privacy } } label: {
                    Label("Runs entirely on this Mac", systemImage: "lock.fill")
                    Text("Your voice and text are never sent anywhere.")
                }
            }
            Section("Permissions") {
                PermissionRow(name: "Microphone", why: "To hear you. Sound is never saved.", ok: controller.micAllowed, ask: controller.askForMicrophone)
                TypingPermission(controller: controller)
                if controller.fnClashes { FnHint(controller: controller) }
            }
            Section("Dictation") {
                Picker("Dictation key", selection: $settings.trigger) { ForEach(TriggerKey.allCases) { Text($0.label).tag($0) } }
                LabeledContent("Hold the key", value: "Talk, then let go")
                LabeledContent("Tap twice, or key + Space", value: "Keeps recording until you tap again")
                LabeledContent("Esc", value: "Discard")
                LanguagePicker(settings: settings)
                Toggle(isOn: $settings.formatting) {
                    Text("Format the text")
                    Text("Emails get their greeting, paragraphs and sign-off on separate lines, and long dictations get paragraphs. Your words stay the same. Say “new paragraph” or “new line” to add one yourself.")
                }
            }
            Section("App") {
                Toggle(isOn: $settings.showBar) {
                    Text("Show the pill when not in use")
                    Text("When this is off, the pill only appears while you dictate or when there’s a message.")
                }
                Toggle("Play sounds", isOn: $settings.sounds)
                Toggle("Open at login", isOn: Binding(get: { settings.openAtLogin }, set: { settings.openAtLogin = $0 }))
                if updates.isAvailable {
                    Toggle(isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 })) {
                        Text("Look for updates once a day")
                        Text("Only asks whether there’s a new version. You decide when to install it.")
                    }
                    Button(updates.menuTitle ?? "", action: updates.check)
                }
                Button("Show Setup Again…", action: showSetup)
            }
            if InputSource.isAvailable {
                Section {
                    DisclosureGroup("More access (optional)") {
                        PermissionRow(name: "Access to all apps", why: "Keeps Fn and Esc from other apps, and recognises email in your browser.", ok: controller.fullAccess, ask: controller.askForAppsOrOpenSettings)
                        if !controller.fullAccess { Text(SetupView.accessHelp).font(.callout).foregroundStyle(.secondary) }
                        AccessSteps(controller: controller)
                        if InputSource.isAdded { LabeledContent("SayPill Input, the input source that types for SayPill") { Button("Remove", action: controller.stopTyping) } }
                    }
                }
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
                Picker("Free the memory after", selection: $settings.idleMinutes) {
                    Text("1 minute").tag(1); Text("5 minutes").tag(5); Text("15 minutes").tag(15); Text("Never").tag(0)
                }
            } footer: {
                Text("A loaded model uses about 600 MB. After a break it loads again while you start talking.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }

    private var corrections: some View {
        Form {
            Section {
                ForEach($settings.corrections) { $item in
                    HStack {
                        TextField("Heard", text: $item.heard, prompt: Text("Heard")).labelsHidden()
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        TextField("Write", text: $item.write, prompt: Text("Write instead")).labelsHidden()
                        Button { settings.corrections.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove")
                    }
                }
                Button("Add correction") { settings.corrections.append(Correction(heard: "", write: "")) }
            } header: { Text("When the model hears this, write that") } footer: {
                Text("Whole words only. Also handy as shortcuts: “my email” can become your address.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
    }

    private var history: some View {
        Form {
            Section {
                Toggle("Keep the last 200 dictations on this Mac", isOn: $settings.keepHistory)
                if !settings.history.isEmpty { Button("Clear history", role: .destructive) { settings.history = [] } }
            } footer: {
                Text("History lets you copy a dictation again. It’s stored only on this Mac and is left out of Time Machine backups. New dictations replace the oldest, and turning this off deletes all of them.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                if settings.history.isEmpty { Text("Nothing here yet").foregroundStyle(.secondary) }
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
