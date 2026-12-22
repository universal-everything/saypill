import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let controller = DictationController(settings: Settings())
    private lazy var updates = Updates(isBusy: { [controller] in controller.phase != .idle })
    private var bar: BarPanel?
    private var status: NSStatusItem?
    private var window: NSWindow?
    private let place = SettingsPlace()
    private var setupWindow: NSWindow?
    private var setup: SetupModel?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let me = NSRunningApplication.current
        if let id = me.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != me }) {
            NSApp.terminate(nil); return
        }
        NSApp.mainMenu = Self.editMenu()
        bar = BarPanel(controller: controller, openSettings: { [weak self] in self?.openSettings() })
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "SayPill")
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        status = item
        InputSource.start()
        controller.activate()
        _ = updates  // starts the daily check
        let settings = controller.settings
        settings.setup = Self.stateAtLaunch(settings.setup, ready: controller.allAllowed && settings.model.isInstalled, hasOldAccess: controller.hasOldAccess, kept: settings.keptOldAccess, hasSwitched: controller.hasSwitched)
        switch settings.setup {
        case .new, .started: openSetup()
        case .switching: openSwitch()
        case .done: if !controller.allAllowed || !settings.model.isInstalled { openSettings() }
        }
    }

    static func stateAtLaunch(_ state: Settings.SetupState, ready: Bool, hasOldAccess: Bool, kept: Bool, hasSwitched: Bool) -> Settings.SetupState {
        switch state {
        case .started: return .started
        case .switching: return hasSwitched ? .done : .switching
        case .new where !ready: return .new
        case .new, .done: return hasOldAccess && !kept ? .switching : .done  // .new: used SayPill before there was a setup
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        switch controller.settings.setup {
        case .switching: openSwitch()
        case .done where setupWindow == nil: openSettings()
        default: openSetup()
        }
        return false
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let copyLast = NSMenuItem(title: "Copy Last Dictation", action: #selector(copyLastDictation), keyEquivalent: "")
        if controller.settings.history.isEmpty { copyLast.action = nil }
        let items = [copyLast, NSMenuItem(title: "History…", action: #selector(openHistory), keyEquivalent: ""), NSMenuItem(title: "Dictionary…", action: #selector(openDictionary), keyEquivalent: ""), .separator(), NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","), .separator()]
        for item in items { if !item.isSeparatorItem { item.target = self }; menu.addItem(item) }
        if let title = updates.menuTitle {  // an update that is waiting goes to the top
            let update = NSMenuItem(title: title, action: #selector(Updates.check), keyEquivalent: "")
            update.target = updates
            if updates.waiting != nil { menu.insertItem(update, at: 0); menu.insertItem(.separator(), at: 1) } else { menu.insertItem(update, at: menu.numberOfItems - 1) }
        }
        menu.addItem(withTitle: "Quit SayPill", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Version \(version)", action: nil, keyEquivalent: "")  // no action: grey, only to read
        }
    }

    @objc private func copyLastDictation() { if let last = controller.settings.history.first { copyToClipboard(last.text) } }

    @objc private func openDictionary() { place.page = .dictionary; openSettings() }
    @objc private func openHistory() { place.page = .history; openSettings() }

    @objc private func openSettings() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(controller: controller, updates: updates, place: place, showSetup: { [weak self] in self?.openSetup(from: .permissions) }, showSwitch: { [weak self] in self?.openSwitch() })))
            new.title = "SayPill"; new.styleMask = [.titled, .closable, .miniaturizable]; new.isReleasedWhenClosed = false
            new.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]  // open where the user is, also over full-screen apps
            new.center()
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func openSwitch() { controller.settings.setup = .switching; openSetup(from: .permissions, switching: true) }

    private func openSetup(from step: SetupModel.Step? = nil, switching: Bool = false) {
        if setupWindow == nil {
            if controller.settings.setup == .new { controller.settings.setup = .started }
            let model = SetupModel(controller: controller, from: step, switching: switching) { [weak self] in
                self?.controller.settings.setup = .done
                self?.setupWindow?.close()
            }
            let new = NSWindow(contentViewController: NSHostingController(rootView: SetupView(setup: model)))
            new.title = switching ? "SayPill" : "Set Up SayPill"; new.styleMask = [.titled, .closable, .miniaturizable]; new.isReleasedWhenClosed = false
            new.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            new.delegate = self
            new.center()
            setupWindow = new; setup = model
        }
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    /// Closing the setup must also switch off the microphone test.
    public func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === setupWindow else { return }
        setup?.stopListening()
        // Not now: SayPill keeps working with the old access. If that is already gone, it asks again at the next start.
        if controller.settings.setup == .switching, controller.fullAccess { controller.settings.setup = .done; controller.settings.keptOldAccess = true }
        setup = nil; setupWindow = nil
    }

    /// Menu bar apps have no menus, but text fields need these for Cmd+V and friends.
    private static func editMenu() -> NSMenu {
        let main = NSMenu(), appItem = NSMenuItem(), editItem = NSMenuItem(), app = NSMenu(), edit = NSMenu(title: "Edit")
        app.addItem(withTitle: "Quit SayPill", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        appItem.submenu = app; editItem.submenu = edit
        main.addItem(appItem); main.addItem(editItem)
        return main
    }
}
