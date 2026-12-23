import AppKit
import AVFoundation
import os
import SwiftUI

/// First start: permissions, speech model, microphone, practice.
@MainActor
public final class SetupModel: ObservableObject {
    public enum Step: Int, CaseIterable { case permissions, model, microphone, practice }

    @Published public internal(set) var step: Step
    /// The microphone picked up a voice.
    @Published var heard = false
    @Published var micProblem: String?
    let meter = LevelMeter()
    let controller: DictationController
    var onFinish: () -> Void
    private var loudMoments = 0
    private let log = Logger(subsystem: "io.universaleverything.saypill", category: "setup")
    private var recorder: AudioRecorder?

    public init(controller: DictationController, from step: Step? = nil, onFinish: @escaping () -> Void = {}) {
        self.controller = controller; self.onFinish = onFinish
        self.step = step ?? Self.firstOpen(allowed: controller.allAllowed, installed: controller.settings.model.isInstalled)
    }

    /// Someone who quit halfway continues where something is missing.
    static func firstOpen(allowed: Bool, installed: Bool) -> Step { !allowed ? .permissions : !installed ? .model : .microphone }

    /// The model may still be downloading while the microphone is tested.
    static func canContinue(_ step: Step, allowed: Bool, installed: Bool, downloading: Bool) -> Bool {
        switch step {
        case .permissions: return allowed
        case .model: return installed || downloading
        case .microphone, .practice: return true
        }
    }
    var canContinue: Bool {
        let model = controller.settings.model
        return Self.canContinue(step, allowed: controller.allAllowed, installed: model.isInstalled, downloading: controller.downloads[model.id] != nil)
    }

    func next() {
        guard canContinue else { return }
        if let next = Step(rawValue: step.rawValue + 1) { step = next } else { onFinish() }
    }
    func back() { if let previous = Step(rawValue: step.rawValue - 1) { step = previous } }

    /// Single clicks and bumps don't count as a voice.
    func hear(_ level: Float) {
        meter.push(level)
        if level > 0.12 { loudMoments += 1 }
        if loudMoments >= 6, !heard { heard = true }
    }

    func startListening() {
        guard recorder == nil, controller.micAllowed else { return }
        let new = AudioRecorder()
        recorder = new
        micProblem = nil
        log.info("microphone test on")
        new.onLevel = { [weak self, weak new] level in
            _ = new?.take { $0.count }  // only the loudness is needed, so the sound is dropped at once
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let new, self.recorder === new { self.hear(level) } } }
        }
        Task {
            do { try await new.start() } catch { if recorder === new { recorder = nil; micProblem = error.localizedDescription } }
            if recorder !== new { await new.stop() }  // stopped while it was still starting
        }
    }
    func stopListening() {
        guard let old = recorder else { return }
        recorder = nil
        log.info("microphone test off")
        meter.clear()
        Task { await old.stop() }
    }
    var isListening: Bool { recorder != nil }
}

public struct SetupView: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var controller: DictationController
    @ObservedObject var settings: Settings
    @State private var practiceText = ""
    @State private var showPrivacy = false
    @FocusState private var typing: Bool

    public init(setup: SetupModel) { self.setup = setup; controller = setup.controller; settings = setup.controller.settings }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 8)
            Group {
                switch setup.step {
                case .permissions: permissions
                case .model: model
                case .microphone: microphone
                case .practice: practice
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            HStack {
                if setup.step != .permissions { Button("Back", action: setup.back) }
                Spacer()
                HStack(spacing: 7) {
                    ForEach(SetupModel.Step.allCases, id: \.self) { Circle().fill($0 == setup.step ? Color.accentColor : .secondary.opacity(0.3)).frame(width: 7, height: 7) }
                }.accessibilityElement(children: .ignore).accessibilityLabel("Step \(setup.step.rawValue + 1) of \(SetupModel.Step.allCases.count)")
                Spacer()
                Button(nextLabel, action: setup.next).buttonStyle(.borderedProminent).disabled(!setup.canContinue)
            }.padding(.horizontal, 24).padding(.vertical, 14)
        }.frame(width: 580, height: InputSource.isAvailable ? 640 : 700)
        .onAppear { controller.watching = true; controller.refreshPermissions() }
        .onDisappear { controller.watching = false }
    }

    private var title: String {
        switch setup.step {
        case .permissions: return "Welcome to SayPill"
        case .model: return "Download the speech model"
        case .microphone: return "Say something"
        case .practice: return "Try it"
        }
    }
    private var subtitle: String {
        switch setup.step {
        case .permissions: return "Talk, and SayPill types it into the app you’re using. Everything happens on this Mac. Your voice and your text never leave it."
        case .model: return "SayPill needs it to turn your voice into text. You only download it once. After that, SayPill works without the internet."
        case .microphone: return "The bars should move when you talk and stay flat when you’re quiet."
        case .practice: return "Click into the box and dictate something. It works the same way in all your other apps."
        }
    }
    private var nextLabel: String {
        switch setup.step {
        case .microphone: return setup.heard ? "Continue" : "Skip"
        case .practice: return "Done"
        default: return "Continue"
        }
    }

    private var permissions: some View {
        Form {
            if MoveToApplications.isNeeded { Section { MoveToApplications() } }
            Section {
                PermissionRow(name: "Microphone", why: "Lets SayPill hear you while you dictate. Your voice is never saved.", ok: controller.micAllowed, ask: controller.askForMicrophone)
                TypingPermission(controller: controller)
            } footer: { if !InputSource.isAvailable { note(Self.accessHelp) } }
            if controller.fnClashes { Section { FnHint(controller: controller) } }
            Section { Button("How SayPill Protects Your Privacy…") { showPrivacy = true } }
        }.formStyle(.grouped)
        .sheet(isPresented: $showPrivacy) {
            VStack(spacing: 0) {
                PrivacyView()
                Button("Done") { showPrivacy = false }.keyboardShortcut(.defaultAction).padding(14)
            }.frame(width: 500, height: 520)
        }
    }
    static var accessHelp: String {
        let use = "SayPill uses this access only to notice the dictation key, see where your cursor is, and paste your text there."
        if InputSource.isSigned { return use + " It can work with less access, but a bug in macOS 27.0 prevents that. Once you’ve updated macOS, you can switch in SayPill’s settings." }
        if #available(macOS 27.3, *) { return "The warning looks alarming because macOS lists everything an app with this access could do. " + use }
        return use
    }

    private var model: some View {
        Form {
            Section {
                LabeledContent {
                    if let progress = controller.downloads[settings.model.id] {
                        ProgressView(value: progress).frame(width: 130)
                        Text("\(Int(progress * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                    } else if settings.model.isInstalled {
                        Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if controller.downloadProblem == nil {
                        Button("Download \(settings.model.megabytes) MB") { controller.download(settings.model) }
                    }
                } label: { Text(settings.model.name); Text(settings.model.note) }
                if controller.downloadProblem != nil { MissingModel(controller: controller) }
            } footer: { note(controller.downloads[settings.model.id] != nil ? "You can continue while it downloads." : "You can choose a different speech model later in Settings.") }
            Section {
                LanguagePicker(settings: settings)
            } footer: { note("Choose Automatic if you speak more than one language. If you only speak one, choose it here. SayPill then understands short sentences better.") }
        }.formStyle(.grouped)
    }

    private var microphone: some View {
        VStack(spacing: 22) {
            Waveform(meter: setup.meter).scaleEffect(2).frame(width: 300, height: 84).background(Capsule().fill(.black.opacity(0.92)))
            Group {
                if let problem = setup.micProblem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                else if setup.heard { Label("SayPill hears you", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                else { Text("Listening…").foregroundStyle(.secondary) }
            }.font(.title3)
            VStack(spacing: 8) {
                Text("Microphone: \(AVCaptureDevice.default(for: .audio)?.localizedName ?? "none found")").foregroundStyle(.secondary)
                Button("Choose Another in Sound Settings…") { openSystemSettings("com.apple.Sound-Settings.extension") }
            }
        }.padding(.top, 48)
        .onAppear(perform: setup.startListening).onDisappear(perform: setup.stopListening)
        // A dictation needs the microphone for itself.
        .onChange(of: controller.phase) { _, phase in if phase == .idle { setup.startListening() } else { setup.stopListening() } }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let progress = controller.downloads[settings.model.id] {
                HStack { Text("The speech model is still downloading"); ProgressView(value: progress).frame(width: 130) }.foregroundStyle(.secondary)
            } else if !settings.model.isInstalled {
                MissingModel(controller: controller)
            }
            task(.hold, "Hold \(settings.trigger.label), talk, then let go")
            task(.handsFree, "Tap \(settings.trigger.label) twice, talk, then tap once to stop")
            TextEditor(text: $practiceText).font(.title3).scrollContentBackground(.hidden).padding(8).focused($typing)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.3)))
                .frame(height: 120).accessibilityLabel("Practice text")
            if controller.fnClashes { FnHint(controller: controller) }
            Toggle("Open SayPill when I log in", isOn: Binding(get: { settings.openAtLogin }, set: { settings.openAtLogin = $0 }))
        }.padding(.horizontal, 32).padding(.top, 14).onAppear { typing = true }
    }
    private func task(_ style: DictationController.Style, _ text: String) -> some View {
        let done = controller.practiced.contains(style)
        return Label { Text(text) } icon: { Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary) }
            .font(.title3).accessibilityValue(done ? "Done" : "Not done yet")
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The speech model isn't there, usually because the download failed. The button starts it right here, on any page.
struct MissingModel: View {
    @ObservedObject var controller: DictationController
    var body: some View {
        HStack(spacing: 12) {
            Label { Text(controller.downloadProblem.map { "The download didn’t work. \($0)" } ?? "The speech model is missing.").fixedSize(horizontal: false, vertical: true) }
                icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            Spacer(minLength: 0)
            Button(controller.downloadProblem == nil ? "Download" : "Try Again") { controller.download(controller.settings.model) }
        }
    }
}

/// What to click after "Allow…", in the words macOS uses. Shown until access is there.
struct AccessSteps: View {
    @ObservedObject var controller: DictationController
    struct Step { let text: LocalizedStringKey; var picture: AccessPicture.Window? }
    static var steps: [Step] {
        if #available(macOS 27.3, *) {
            return [Step(text: "Click **Allow…** above. If the System Settings list opens, click **+** below the list and choose **SayPill**.", picture: .addApp),
                    Step(text: "Click **Override System Protections** on the left, not the coloured button.", picture: .choose),
                    Step(text: "Click **OK** on every row, scrolling down to see them all. Then click **Allow System & App Protection Override** at the bottom left and confirm.", picture: .warning)]
        }
        return [Step(text: "Click **Allow…** above."), Step(text: "In System Settings, switch on SayPill under **\(place)**.")]
    }
    /// What macOS calls the page. It got a new name twice.
    static var place: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }
    var body: some View { if !controller.fullAccess { AccessStepList() } }
}

struct AccessStepList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(AccessSteps.steps.indices, id: \.self) { i in
                let step = AccessSteps.steps[i]
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).frame(width: 14)
                    Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if let picture = step.picture { AccessPicture(window: picture) }
                }.accessibilityElement(children: .combine)
            }
        }.padding(.vertical, 5)
    }
}

/// The permission to type: SayPill Input where possible, access to all apps in builds without a certificate.
struct TypingPermission: View {
    @ObservedObject var controller: DictationController
    /// In the settings, everything can also be turned off again.
    var canStop = false
    var body: some View {
        if InputSource.isAvailable {
            PermissionRow(name: "Dictation key", why: "Lets SayPill notice when you press \(controller.settings.trigger.label).", how: "Click Allow. In the list that opens, turn on the switch next to SayPill. If your Mac offers to quit and reopen SayPill, accept it.", ok: controller.keysAllowed, ask: controller.askForKeys, stop: canStop ? { controller.stopKeys() } : nil)
            if controller.askedForKeys, !controller.keysAllowed { MissingInList() }  // most Macs add SayPill by themselves
            PermissionRow(name: "Typing into your apps", why: "Lets SayPill put your words where your cursor is.", how: "Click Allow, then click Allow again when your Mac asks. It warns that the developer could see what you type. It shows this warning for every app of this kind. SayPill never saves or sends what you type.", ok: controller.inputAdded, ask: controller.askToType, stop: canStop ? { controller.stopTyping() } : nil)
            if let problem = controller.inputProblem, !controller.inputAdded { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            else if controller.askedInVain, !controller.inputAdded { Label("Did your Mac not ask? Some versions of macOS have a bug here. Update macOS in System Settings, under General, then click Allow again.", systemImage: "questionmark.circle").foregroundStyle(.orange) }
        } else {
            PermissionRow(name: "Access to all apps", why: "To notice the dictation key and paste into any app.", ok: controller.fullAccess, ask: controller.askForAppsOrOpenSettings, stop: canStop ? { controller.giveUpOldAccess() } : nil)
            AccessSteps(controller: controller)
        }
    }
}

/// Some versions of macOS refuse Input Monitoring without a word and leave the app out of the list, seen on a new Mac with 27.2.1. No request adds it there, only the person can.
struct MissingInList: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("**SayPill isn’t in the list?** Click **+** below the list, then choose **SayPill** in your Applications folder.")
                .font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            AccessPicture(window: .addKey)
        }.accessibilityElement(children: .combine)
    }
}

/// Opened from the download window or the Downloads folder, macOS runs SayPill from a temporary read-only place, and permissions given there don't last.
struct MoveToApplications: View {
    static let isNeeded = isTemporary(Bundle.main.bundleURL.path, readOnly: (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false)
    static func isTemporary(_ path: String, readOnly: Bool) -> Bool { readOnly || path.contains("/AppTranslocation/") }
    var body: some View {
        Label { Text("**Please move SayPill first.** Quit SayPill, drag it into your Applications folder and open it from there. Otherwise your Mac may forget what you allow here.") }
            icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
    }
}

/// Access to all apps, which only apps like Spark need. People who come from a version before 0.2 still have it, and can remove it with one click.
struct ExtendedAccess: View {
    @ObservedObject var controller: DictationController
    @ObservedObject var settings: Settings
    @State var open = false
    init(controller: DictationController, open: Bool = false) { self.controller = controller; settings = controller.settings; _open = State(initialValue: open) }
    var body: some View {
        LabeledContent {
            if controller.hasOldAccess { Button("Remove", action: controller.giveUpOldAccess) }
            else if controller.fullAccess {
                HStack(spacing: 10) {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Turn Off", action: controller.giveUpOldAccess).accessibilityLabel("Turn off extended access")
                }
            } else { Button(open ? "Hide" : "Set Up…") { open.toggle() } }
        } label: {
            if controller.hasOldAccess {
                Text("Extended access from an earlier version")
                Text(controller.inputAdded && controller.keysAllowed ? "SayPill now works without it. Only a few apps, like Spark, still need it. If you don’t use them, you can remove it." : "SayPill still uses it until you’ve allowed everything above.")
            } else {
                Text("Extended access (optional)")
                Text("A few apps, like Spark, don’t let SayPill type. With extended access, SayPill presses ⌘V for you there. You don’t need it for other apps.")
            }
        }
        if open, !controller.fullAccess {
            VStack(alignment: .leading, spacing: 10) {
                Text("What this means").font(.callout.weight(.semibold))
                Text("This permission is much bigger than the others. It allows an app to control your whole Mac, so your Mac shows a strong warning. It has no smaller permission just for pressing ⌘V. SayPill uses it only to paste your text, to notice the dictation key, and to see what kind of field your cursor is in. In browsers, it also checks the window title to recognize emails. None of this is saved or sent.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Text("Without it, nothing gets lost: SayPill copies your text, and you press ⌘V yourself.").font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack { Text("How to allow it").font(.callout.weight(.semibold)); Spacer(); Button("Allow…", action: controller.askForExtendedAccess) }.padding(.top, 4)
                AccessStepList()
            }.padding(.vertical, 4)
        }
        if controller.removeByHand {
            Label { Text("Please remove it by hand. In System Settings, open **Privacy & Security**, then **\(AccessSteps.place)**. Select **SayPill** and click **−** below the list.").fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "hand.point.right").foregroundStyle(.orange) }
        }
    }
}

/// Shown only while Fn also does something in macOS.
struct FnHint: View {
    @ObservedObject var controller: DictationController
    private var text: LocalizedStringKey {
        controller.fnUse == .press ? "Your Mac also does something when you press Fn. To stop that, open Keyboard Settings and set **Press 🌐 key to** to **Do Nothing**."
            : "Tapping Fn twice can also start Apple’s own dictation. To stop that, open Keyboard Settings, find **Dictation** and set **Shortcut** to **Off**."
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "globe").foregroundStyle(.orange) }.frame(maxWidth: .infinity, alignment: .leading)
            Button("Keyboard Settings…") { openSystemSettings("com.apple.Keyboard-Settings.extension") }
        }
    }
}

struct PermissionRow: View {
    let name: String, why: String
    /// What to do, shown only until it is allowed.
    var how: String?
    let ok: Bool, ask: () -> Void
    var stop: (() -> Void)?
    var body: some View {
        LabeledContent {
            if ok {
                HStack(spacing: 10) {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if let stop { Button("Turn Off", action: stop).accessibilityLabel("Turn off \(name)") }
                }
            } else { Button("Allow…", action: ask) }
        } label: {
            Text(name)
            Text(why)
            if !ok, let how { Text(how).font(.callout).foregroundStyle(.primary) }
        }
    }
}

struct LanguagePicker: View {
    @ObservedObject var settings: Settings
    var body: some View {
        Picker("Language", selection: $settings.language) {
            Text(SpokenLanguage.auto.label).tag(SpokenLanguage.auto)
            Divider()
            ForEach(settings.model.languages) { Text($0.label).tag($0) }
        }
    }
}

@MainActor func openSystemSettings(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!) }
