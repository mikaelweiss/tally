import AppKit
import Sparkle
import SwiftUI

/// Timbre-style standalone MainWindow controller:
/// shows the app in the Dock & App Switcher while open, and hides back to `.accessory` when closed.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    private var window: NSWindow?
    private var updater: SPUUpdater?

    func configure(updater: SPUUpdater) {
        self.updater = updater
    }

    func show(initialTab: MainTab = .time) {
        if let existing = window {
            NSApp.setActivationPolicy(.regular)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = MainWindowView(initialTab: initialTab, updater: updater)
            .environment(AppStore.shared)
        let hosting = NSHostingView(rootView: root)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Tally"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.minSize = NSSize(width: 820, height: 520)
        win.contentView = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if OnboardingWindowController.shared.isVisible == false {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if let existing = window {
            NSApp.setActivationPolicy(.regular)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = OnboardingView(onComplete: { [weak self] in
            self?.close()
            MainWindowController.shared.show(initialTab: .time)
        })
        .environment(AppStore.shared)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Set Up Tally"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentView = NSHostingView(rootView: root)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
        window = nil
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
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
