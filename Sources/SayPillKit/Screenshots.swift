import AppKit
import SwiftUI

/// Draws the pictures for the README and the website from the real views, with made-up content.
public enum Screenshots {
    @MainActor public static func make(in folder: URL, icon: URL) throws {
        let name = "saypill-screenshots", store = UserDefaults(suiteName: name)!, temp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: temp) }
        NSApplication.shared.applicationIconImage = NSImage(contentsOf: icon)
        let settings = Settings(store: store, folder: temp)
        settings.dictionary = ["SayPill", "Siobhan", "Köpenicker"]; settings.corrections = [Correction(heard: "my email", write: "tom@example.com")]

        func bar(_ phase: DictationController.Phase) -> BarView {
            let c = DictationController(settings: settings)
            for v in [0.1, 0.3, 0.7, 0.9, 0.5, 0.2, 0.4, 0.8, 1, 0.6, 0.3, 0.5, 0.2, 0.1] as [Float] { c.meter.push(v) }
            if case .pasteYourself = phase { c.show(phase, seconds: 7.5) } else { c.phase = phase }
            return BarView(controller: c)
        }
        let email = "Hi Anna,\n\nThanks for the draft. I like the new structure, and the second chapter is much clearer now.\n\nOn another topic, the office is closed on Friday. Could you move your meetings to Thursday?\n\nBest regards,\nTom"
        let message = window("New Message", size: CGSize(width: 600, height: 330)) {
            Text(email).font(.system(size: 15)).lineSpacing(3).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .textBackgroundColor))
        }
        try save(backdrop { VStack(spacing: 34) { picture(message); bar(.recording(handsFree: true)).fixedSize().scaleEffect(1.25) } }, folder.appendingPathComponent("dictation.png"))

        func state(_ phase: DictationController.Phase, _ text: String) -> some View {
            HStack(spacing: 26) {
                bar(phase).fixedSize().frame(width: 400)
                Text(text).font(.system(size: 15, weight: .medium)).foregroundStyle(Color(white: 0.15)).frame(width: 260, alignment: .leading)
            }
        }
        try save(backdrop {
            VStack(spacing: 20) {
                state(.idle, "Waiting, barely visible")
                state(.recording(handsFree: false), "Hold Fn and talk")
                state(.recording(handsFree: true), "Tap Fn twice for hands-free")
                state(.working, "Turning speech into text")
                state(.pasteYourself("Couldn’t type here. Click a text field, then"), "No text field? Nothing gets lost")
            }
        }, folder.appendingPathComponent("pill.png"))

        InputSource.isAvailable = true  // as in a signed app
        let fresh = DictationController(settings: settings)
        try save(backdrop { picture(window("Set Up SayPill", size: CGSize(width: 580, height: 640), before: { fresh.micAllowed = true; fresh.keysAllowed = false; fresh.inputAdded = false; fresh.fullAccess = false; fresh.fnUse = .nothing }) { SetupView(setup: SetupModel(controller: fresh, from: .permissions)) }) }, folder.appendingPathComponent("setup.png"))

        // What people see who come from a version with access to all apps.
        for (n, (allowed, byHand)) in [(false, false), (true, false), (true, true)].enumerated() {
            let old = DictationController(settings: settings)
            let shot = window("SayPill", size: CGSize(width: 560, height: 640), before: { old.micAllowed = true; old.keysAllowed = true; old.inputAdded = allowed; old.fullAccess = true; old.removeByHand = byHand; old.fnUse = .nothing }) { SettingsView(controller: old) }
            try save(backdrop { picture(shot) }, folder.appendingPathComponent("old-\(n + 1).png"))
        }

        let spark = DictationController(settings: settings)
        let shot = window("SayPill", size: CGSize(width: 560, height: 700), before: { spark.fullAccess = false }) { Form { ExtendedAccess(controller: spark, open: true) }.formStyle(.grouped) }
        try save(backdrop { picture(shot) }, folder.appendingPathComponent("extended.png"))

        for page in [SettingsView.Page.general, .models, .dictionary, .privacy] {
            let c = DictationController(settings: settings)
            let shot = window("SayPill", size: CGSize(width: 560, height: 610), before: { c.micAllowed = true; c.keysAllowed = true; c.inputAdded = true; c.fullAccess = false; c.fnUse = .nothing }) { SettingsView(controller: c, page: page) }
            try save(backdrop { picture(shot) }, folder.appendingPathComponent("settings-\(page.rawValue.lowercased()).png"))
        }
    }

    @MainActor private static func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5)).shadow(color: .black.opacity(0.28), radius: 24, y: -12)
    }
    @MainActor private static func backdrop<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content().padding(.vertical, 48).frame(width: 800)
            .background(LinearGradient(colors: [Color(red: 0.80, green: 0.88, blue: 1), Color(red: 0.96, green: 0.82, blue: 0.90)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// A complete window with its title bar, never shown on screen.
    @MainActor private static func window<V: View>(_ title: String, size: CGSize, before: () -> Void = {}, @ViewBuilder _ content: () -> V) -> NSImage {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.title = title; window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: content().frame(width: size.width, height: size.height))
        wait(); before(); wait()
        let frame = window.contentView!.superview!, rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
        frame.cacheDisplay(in: frame.bounds, to: rep)
        return NSImage(size: frame.bounds.size, flipped: false) { rect in
            NSColor(white: 0.96, alpha: 1).setFill(); rect.fill()
            return rep.draw(in: rect)
        }
    }
    @MainActor private static func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }

    @MainActor private static func save(_ view: some View, _ url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .light))
        host.appearance = NSAppearance(named: .aqua); host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); wait()
        let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }
}
