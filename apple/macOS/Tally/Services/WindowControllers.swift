import AppKit
import Sparkle
import SwiftUI
import TallyCore
import TallyUI

/// Tally is in the Dock only while one of its windows is open.
@MainActor
enum DockPresence {
    static let willShowWindow = Notification.Name("TallyWillShowWindow")

    static func show(_ window: NSWindow) {
        NotificationCenter.default.post(name: willShowWindow, object: nil)
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func windowClosed() {
        if !MainWindowController.shared.isVisible, !SetupWindowController.shared.isVisible, !SettingsWindowController.shared.isVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// Timbre-style standalone MainWindow controller:
/// shows the app in the Dock & App Switcher while open, and hides back to `.accessory` when closed.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    private var window: NSWindow?
    private let navigation = MainNavigation()

    var isVisible: Bool { window != nil }

    /// Opens New Entry on the selected day.
    func showNewEntry() {
        show(.time)
        navigation.isAddingEntry = true
    }

    func show(_ tab: MainTab? = nil) {
        if let tab { navigation.tab = tab }
        if let existing = window {
            DockPresence.show(existing)
            return
        }

        let root = MainWindowView(navigation: navigation)
            .environment(AppStore.shared)
        let hosting = NSHostingView(rootView: root)
        hosting.sceneBridgingOptions = .all

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Tally"
        win.toolbarStyle = .unified
        win.titlebarAppearsTransparent = true
        win.backgroundColor = NSColor(Color.tallyBackground)
        win.minSize = NSSize(width: 860, height: 540)
        win.setFrameAutosaveName("TallyMain")
        win.contentView = hosting
        if !win.setFrameUsingName("TallyMain") { win.center() }
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        DockPresence.show(win)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        DockPresence.windowClosed()
    }
}

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    static let shared = SetupWindowController()
    private var window: NSWindow?
    private var model: SetupModel?

    var isVisible: Bool { window != nil }

    func show(purpose: SetupModel.Purpose = .newWorkspace, invite: InviteLink? = nil) {
        if let existing = window {
            if let invite { model?.open(invite) }
            DockPresence.show(existing)
            return
        }

        let model = SetupModel(store: .shared, purpose: purpose, invite: invite) { [weak self] in
            MainWindowController.shared.show()
            self?.window?.close()
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 484),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Set Up Tally"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentView = NSHostingView(rootView: SetupView(model: model))
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.model = model
        self.window = win
        DockPresence.show(win)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        model = nil
        DockPresence.windowClosed()
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private var updater: SPUUpdater?

    var isVisible: Bool { window != nil }

    func configure(updater: SPUUpdater) {
        self.updater = updater
    }

    func show() {
        if let existing = window {
            DockPresence.show(existing)
            return
        }
        let content = NSHostingController(rootView: SettingsView(updater: updater).environment(AppStore.shared))
        content.sceneBridgingOptions = .toolbars
        let win = NSWindow(contentViewController: content)
        win.title = String(localized: "Settings")
        win.titleVisibility = .hidden
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.toolbarStyle = .unified
        win.titlebarAppearsTransparent = true
        win.backgroundColor = NSColor(Color.tallyBackground)
        win.setContentSize(SettingsView.size)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        window = win
        DockPresence.show(win)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        DockPresence.windowClosed()
    }
}

@MainActor
final class IdleAlertWindowController: NSObject {
    static let shared = IdleAlertWindowController()
    private var panel: NSPanel?

    func show(monitor: IdleMonitor) {
        if let existing = panel {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let view = IdlePromptView(monitor: monitor)
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.contentView = NSHostingView(rootView: view)
        p.center()
        p.isReleasedWhenClosed = false
        self.panel = p
        p.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.close()
        panel = nil
    }
}
