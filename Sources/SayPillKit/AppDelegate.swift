import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let controller = DictationController(settings: Settings())
    lazy var updates = Updates(isBusy: { [controller] in controller.phase != .idle })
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
        let ready = controller.allAllowed && settings.model.isInstalled
        settings.setup = Self.stateAtLaunch(settings.setup, ready: ready)
        settings.openAtLoginOnce(isNew: settings.setup != .done)
        if settings.setup != .done { openSetup() }
        else if !ready || settings.openSettingsOnce || controller.hasOldAccess && !settings.sawOldAccess { openSettings() }  // the old access only once
        settings.openSettingsOnce = false
        if controller.hasOldAccess { settings.sawOldAccess = true }
    }

    /// New but ready: used SayPill before there was a setup.
    static func stateAtLaunch(_ state: Settings.SetupState, ready: Bool) -> Settings.SetupState { state == .new && ready ? .done : state }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if controller.settings.setup == .done, setupWindow == nil { openSettings() } else { openSetup() }
        return false
    }

    /// The user may have changed it in System Settings.
    public func applicationDidBecomeActive(_ notification: Notification) { controller.settings.checkLogin() }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let copyLast = NSMenuItem(title: "Copy Last Dictation", action: #selector(copyLastDictation), keyEquivalent: "")
        if controller.settings.history.isEmpty { copyLast.action = nil }
        let items = [copyLast, NSMenuItem(title: "History…", action: #selector(openHistory), keyEquivalent: ""), NSMenuItem(title: "Dictionary…", action: #selector(openDictionary), keyEquivalent: ""), .separator(), NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","), .separator()]
        for item in items { if !item.isSeparatorItem { item.target = self }; menu.addItem(item) }
        menu.addItem(withTitle: "Quit SayPill", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Version \(version)", action: nil, keyEquivalent: "")  // no action: grey, only to read
        }
        if let title = updates.menuTitle {  // at the bottom, below the version; an update that is waiting goes to the top
            let update = NSMenuItem(title: title, action: #selector(Updates.check), keyEquivalent: "")
            update.target = updates
            if updates.waiting != nil { menu.insertItem(update, at: 0); menu.insertItem(.separator(), at: 1) } else { menu.addItem(update) }
        }
    }

    @objc private func copyLastDictation() { if let last = controller.settings.history.first { copyToClipboard(last.text) } }

    @objc private func openDictionary() { place.page = .dictionary; openSettings() }
    @objc private func openHistory() { place.page = .history; openSettings() }

    @objc private func openSettings() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(controller: controller, updates: updates, place: place, showSetup: { [weak self] in self?.openSetup(from: .permissions) })))
            new.title = "SayPill"; new.styleMask = [.titled, .closable, .miniaturizable]; new.isReleasedWhenClosed = false
            new.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]  // open where the user is, also over full-screen apps
            new.center()
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func openSetup(from step: SetupModel.Step? = nil) {
        if setupWindow == nil {
            if controller.settings.setup == .new { controller.settings.setup = .started }
            let model = SetupModel(controller: controller, from: step) { [weak self] in
                self?.controller.settings.setup = .done
                self?.setupWindow?.close()
            }
            let new = NSWindow(contentViewController: NSHostingController(rootView: SetupView(setup: model)))
            new.title = "Set Up SayPill"; new.styleMask = [.titled, .closable, .miniaturizable]; new.isReleasedWhenClosed = false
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
